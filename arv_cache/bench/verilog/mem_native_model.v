//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    mem_native_model
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : mem_native_model.v
// Module Description : Behavioural memory with the request/burst port
//                      protocol of arv_sdram_controller, for the arv_cache
//                      bench only.
//                        + NP ports, one request granted per cycle (round
//                          robin from a random start), acceptance order =
//                          memory order: a read takes its words from the
//                          array when it is accepted, a write word updates
//                          it when it is taken, and no request is granted
//                          while write words are owed
//                        + req_ready_o is the grant: combinational from
//                          req_valid_i (a requester whose valid depends on
//                          ready makes a loop here, as with the controller)
//                        + a write is granted only with its first word
//                          offered in the same cycle
//                        + random grant probability (acc_pct), random
//                          later-word acceptance (wacc_pct), random latency
//                          from acceptance to the first read word
//                          (lat_min..lat_max) and random gaps between read
//                          words (gap_pct); no back-pressure on reads
//                        + read error injection per word: err_once (fires
//                          on the next read of the word, then clears) and
//                          err_stuck (every read); an error word carries
//                          rerr_o = 1 and X data
//                        + truncate hint per port: the oldest read not
//                          ended returns its next word with rlast_o, the
//                          rest of it is dropped
//                      Knobs and error flags are regs the bench sets by
//                      hierarchical reference. Every state change is a
//                      non-blocking assignment, so the combinational grant
//                      only moves after the requesters have sampled it.
//----------------------------------------------------------------------------
`timescale 1ns/1ps

module mem_native_model #(
    parameter integer NP     = 2,           // ports
    parameter integer QW     = 30,          // request word-address width
    parameter integer MEM_AW = 14,          // words stored = 1 << MEM_AW (low address bits)
    parameter integer SEED0  = 11
) (
    input  wire              clk_i,
    input  wire              rst_n_i,       // power-on reset (as the controller's)
    input  wire     [NP-1:0] req_valid_i,
    output wire     [NP-1:0] req_ready_o,
    input  wire  [NP*QW-1:0] req_addr_i,
    input  wire   [NP*5-1:0] req_len_i,
    input  wire     [NP-1:0] req_write_i,
    input  wire     [NP-1:0] req_wrap_i,
    input  wire     [NP-1:0] wvalid_i,
    output wire     [NP-1:0] wready_o,
    input  wire  [NP*32-1:0] wdata_i,
    input  wire   [NP*4-1:0] wstrb_i,
    output reg      [NP-1:0] rvalid_o,
    output reg   [NP*32-1:0] rdata_o,
    output reg      [NP-1:0] rlast_o,
    output reg      [NP-1:0] rerr_o,
    input  wire     [NP-1:0] rtrunc_i       // truncate hint: the oldest read not ended ends at its next word
);

localparam integer NWORDS = 1 << MEM_AW;
localparam integer QD     = 256;            // read words queued per port

reg        [31:0] mem       [0:NWORDS-1];
reg               err_once  [0:NWORDS-1];
reg               err_stuck [0:NWORDS-1];

// knobs (percentages 0..100, cycles)
integer           acc_pct;
integer           wacc_pct;
integer           lat_min;
integer           lat_max;
integer           gap_pct;

integer           errors;                   // protocol errors seen by the model
integer           n_err_fired;              // error words returned
integer           n_trunc;                  // reads ended early by the truncate hint
integer           seed;
integer           cyc;
integer           i;

// returned-word queues, per port
reg        [31:0] q_d   [0:NP*QD-1];
reg               q_l   [0:NP*QD-1];
reg               q_e   [0:NP*QD-1];
integer           q_t   [0:NP*QD-1];        // earliest cycle the word may be returned
integer           q_wp  [0:NP-1];
integer           q_rp  [0:NP-1];

// state seen by the combinational grant (non-blocking updates only)
reg      [NP-1:0] gate_q;
reg               wgate_q;
integer           rr_q;
integer           wr_left_q;
integer           wr_port_q;
reg  [MEM_AW-1:0] wr_addr_q;
reg         [4:0] wr_len_q;
reg               wr_wrap_q;

initial begin
    acc_pct = 70; wacc_pct = 80; lat_min = 1; lat_max = 12; gap_pct = 20;
    errors = 0; n_err_fired = 0; n_trunc = 0; seed = SEED0; cyc = 0;
    for (i = 0; i < NWORDS; i = i + 1) begin err_once[i] = 1'b0; err_stuck[i] = 1'b0; end
    for (i = 0; i < NP; i = i + 1) begin q_wp[i] = 0; q_rp[i] = 0; end
    gate_q = {NP{1'b0}}; wgate_q = 1'b0; rr_q = 0; wr_left_q = 0; wr_port_q = 0;
    wr_addr_q = {MEM_AW{1'b0}}; wr_len_q = 5'd0; wr_wrap_q = 1'b0;
    rvalid_o = {NP{1'b0}}; rdata_o = {NP*32{1'b0}}; rlast_o = {NP{1'b0}}; rerr_o = {NP{1'b0}};
end

// next word of a request (the controller's rule: a wrapping request stays in
// the aligned block of its length)
function [MEM_AW-1:0] nxt;
    input [MEM_AW-1:0] a;
    input              wrap;
    input        [4:0] len;
    reg          [3:0] m;
    reg   [MEM_AW-1:0] inc;
    begin
        m   = len - 5'd1;
        inc = a + 1'b1;
        nxt = wrap ? {a[MEM_AW-1:4], (a[3:0] & ~m) | (inc[3:0] & m)} : inc;
    end
endfunction

//----------------------------------------------------------------------------
// Grant (combinational)
//----------------------------------------------------------------------------
reg      [NP-1:0] grant;
reg      [NP-1:0] wrdy;
integer           gk, gi;
always @* begin
    grant = {NP{1'b0}};
    if ((rst_n_i === 1'b1) && (wr_left_q == 0)) begin
        for (gk = 0; gk < NP; gk = gk + 1) begin
            gi = (rr_q + gk) % NP;
            if ((grant == {NP{1'b0}}) && (req_valid_i[gi] === 1'b1) && gate_q[gi] &&
                ((req_write_i[gi] !== 1'b1) || (wvalid_i[gi] === 1'b1)))
                grant[gi] = 1'b1;
        end
    end
    for (gk = 0; gk < NP; gk = gk + 1)
        wrdy[gk] = (grant[gk] & (req_write_i[gk] === 1'b1)) |
                   ((wr_left_q > 0) && (wr_port_q == gk) && wgate_q);
end
assign req_ready_o = grant;
assign wready_o    = wrdy;

//----------------------------------------------------------------------------
// Requests, write words, read words
//----------------------------------------------------------------------------
reg      [NP-1:0] g_s, w_s;
integer           p, k, n, lat, wl;
reg  [MEM_AW-1:0] a, wa;
reg         [4:0] wln;
reg               wwr;
reg        [31:0] r, wd, beat;
reg         [3:0] ws;
reg      [NP-1:0] rv_n, rl_n, re_n;
reg   [NP*32-1:0] rd_n;

always @(posedge clk_i) begin
    if (rst_n_i !== 1'b1) begin
        for (p = 0; p < NP; p = p + 1) begin q_wp[p] = 0; q_rp[p] = 0; end
        wr_left_q <= 0;
        rvalid_o  <= {NP{1'b0}};
        rlast_o   <= {NP{1'b0}};
        rerr_o    <= {NP{1'b0}};
        gate_q    <= {NP{1'b0}};
    end else begin
        cyc = cyc + 1;
        g_s = grant;                        // values of this cycle, before any update
        w_s = wrdy;
        wl  = wr_left_q;
        wa  = wr_addr_q;
        wln = wr_len_q;
        wwr = wr_wrap_q;

        // write request: its first word is taken in the same cycle
        for (p = 0; p < NP; p = p + 1)
            if (g_s[p] && (req_write_i[p] === 1'b1)) begin
                wl  = (req_len_i[p*5 +: 5] == 5'd0) ? 16 : req_len_i[p*5 +: 5];
                wa  = req_addr_i[p*QW +: MEM_AW];
                wln = req_len_i[p*5 +: 5];
                wwr = req_wrap_i[p];
                wr_port_q <= p;
            end
        for (p = 0; p < NP; p = p + 1)
            if ((wvalid_i[p] === 1'b1) && w_s[p]) begin
                if (wl == 0) begin
                    errors = errors + 1;
                    $display("NATIVE MODEL ERROR @%0t: write word on port %0d with none owed", $realtime, p);
                end else begin
                    wd = wdata_i[p*32 +: 32];
                    ws = wstrb_i[p*4 +: 4];
                    beat = mem[wa];
                    for (k = 0; k < 4; k = k + 1) if (ws[k]) beat[k*8 +: 8] = wd[k*8 +: 8];
                    mem[wa] = beat;
                    wa = nxt(wa, wwr, wln);
                    wl = wl - 1;
                end
            end
        wr_left_q <= wl;
        wr_addr_q <= wa;
        wr_len_q  <= wln;
        wr_wrap_q <= wwr;

        // read request: its words are taken from the array now (acceptance order)
        for (p = 0; p < NP; p = p + 1)
            if (g_s[p] && (req_write_i[p] !== 1'b1)) begin
                n = (req_len_i[p*5 +: 5] == 5'd0) ? 16 : req_len_i[p*5 +: 5];
                a = req_addr_i[p*QW +: MEM_AW];
                r = $random(seed);
                lat = lat_min + ((lat_max > lat_min) ? (r[15:0] % (lat_max - lat_min + 1)) : 0);
                if (q_wp[p] - q_rp[p] + n > QD) begin
                    errors = errors + 1;
                    $display("NATIVE MODEL ERROR @%0t: read queue overflow on port %0d", $realtime, p);
                end
                for (k = 0; k < n; k = k + 1) begin
                    q_d[p*QD + (q_wp[p] % QD)] = mem[a];
                    q_l[p*QD + (q_wp[p] % QD)] = (k == n - 1);
                    q_e[p*QD + (q_wp[p] % QD)] = err_once[a] | err_stuck[a];
                    q_t[p*QD + (q_wp[p] % QD)] = cyc + lat;
                    err_once[a] = 1'b0;
                    q_wp[p] = q_wp[p] + 1;
                    a = nxt(a, req_wrap_i[p], req_len_i[p*5 +: 5]);
                end
            end

        // read words: in order per port, with random gaps, no back-pressure
        rv_n = {NP{1'b0}}; rl_n = {NP{1'b0}}; re_n = {NP{1'b0}}; rd_n = rdata_o;
        for (p = 0; p < NP; p = p + 1) begin
            r = $random(seed);
            if ((q_rp[p] != q_wp[p]) && (cyc >= q_t[p*QD + (q_rp[p] % QD)]) && ((r[15:0] % 100) >= gap_pct)) begin
                k = p*QD + (q_rp[p] % QD);
                rv_n[p] = 1'b1;
                rl_n[p] = q_l[k] | (rtrunc_i[p] === 1'b1);
                re_n[p] = q_e[k];
                rd_n[p*32 +: 32] = q_e[k] ? 32'hxxxx_xxxx : q_d[k];
                if (q_e[k]) n_err_fired = n_err_fired + 1;
                if ((rtrunc_i[p] === 1'b1) && !q_l[k]) begin   // the read's other words are dropped
                    n_trunc = n_trunc + 1;
                    while (!q_l[p*QD + (q_rp[p] % QD)]) q_rp[p] = q_rp[p] + 1;
                end
                q_rp[p] = q_rp[p] + 1;
            end
        end
        rvalid_o <= rv_n;
        rlast_o  <= rl_n;
        rerr_o   <= re_n;
        rdata_o  <= rd_n;

        // next cycle's grant conditions
        for (p = 0; p < NP; p = p + 1) begin
            r = $random(seed);
            gate_q[p] <= ((r[15:0] % 100) < acc_pct);
        end
        r = $random(seed);
        wgate_q <= ((r[15:0] % 100) < wacc_pct);
        rr_q    <= r[23:16] % NP;
    end
end

endmodule
