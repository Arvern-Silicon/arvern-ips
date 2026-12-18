//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    tb_ahb_x_split
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : tb_ahb_x_split.v
// Module Description : Unit testbench for ahb_x_split. A random AHB-Lite
//                      manager (holds a waited transfer, may start one from
//                      IDLE during a wait, may cancel after the first ERROR
//                      cycle) drives the split; behind it a model of the
//                      fused fabric's m_x port (its HREADY is its own
//                      HREADYOUT) and a model of the extra subordinate, both
//                      with random wait states and two-cycle ERRORs.
//
//  Checked every cycle:
//   - each transfer reaches the side sel_i chose, once, in order, with its
//     address and control unchanged; the subordinate takes it in the cycle
//     the manager issues it, the fabric in that cycle or (buffered) the next
//   - each data phase completes with its owner's data / response, never
//     early or late
//   - the fabric bus holds a waited transfer (AHB-Lite address stability)
//   - one inserted wait state per buffered transfer, none otherwise
//   - no state change while hclk_en_o is low
//  Phases: zero / random wait states, slow subordinate, slow fabric, errors
//  with and without cancel, long same-side runs, reset with a buffered
//  transfer presented. Each corner case must be hit at least once.
//----------------------------------------------------------------------------
`timescale 1ns/100ps

module tb_ahb_x_split;

`ifdef ASYNC_RST_EN
localparam ARST     = `ASYNC_RST_EN;
`else
localparam ARST     = 1;
`endif

`ifdef SEED
parameter  SEED_VAL = `SEED;
`else
parameter  SEED_VAL = 32'h5EED_0A55;
`endif

localparam HAUSER_W = 2;
localparam EW       = 32 + HAUSER_W + 3 + 1 + 4 + 3 + 2 + 1;
localparam QD       = 4;
localparam NTR      = 4000;                      // manager transfers per phase


//=============================================================================
// 1)  CLOCK, RESET, DUT
//=============================================================================

reg                 hclk    = 1'b0;
reg                 hresetn = 1'b0;
integer             error   = 0;

always #5 hclk = ~hclk;

reg          [31:0] m_haddr     = 32'h0;
reg  [HAUSER_W-1:0] m_hauser    = {HAUSER_W{1'b0}};
reg           [2:0] m_hburst    = 3'h0;
reg                 m_hmastlock = 1'b0;
reg           [3:0] m_hprot     = 4'h0;
reg           [2:0] m_hsize     = 3'h0;
reg           [1:0] m_htrans    = 2'b00;
reg                 m_hwrite    = 1'b0;
wire                sel         = (m_haddr[31:28] == 4'h4);
wire         [31:0] m_hrdata;
wire                m_hready;
wire                m_hresp;

wire         [31:0] f_haddr;
wire [HAUSER_W-1:0] f_hauser;
wire          [2:0] f_hburst;
wire                f_hmastlock;
wire          [3:0] f_hprot;
wire          [2:0] f_hsize;
wire          [1:0] f_htrans;
wire                f_hwrite;
wire         [31:0] f_hrdata;
wire                f_hready;
wire                f_hresp;

wire                s_hsel;
wire                s_hready;
wire         [31:0] s_hrdata;
wire                s_hreadyout;
wire                s_hresp;

wire                hclk_en;

ahb_x_split #(.HAUSER_W(HAUSER_W), .ASYNC_RST_EN(ARST)) dut (
    .hclk_i        (hclk),
    .hresetn_i     (hresetn),
    .hclk_en_o     (hclk_en),
    .sel_i         (sel),
    .m_haddr_i     (m_haddr),
    .m_hauser_i    (m_hauser),
    .m_hburst_i    (m_hburst),
    .m_hmastlock_i (m_hmastlock),
    .m_hprot_i     (m_hprot),
    .m_hsize_i     (m_hsize),
    .m_htrans_i    (m_htrans),
    .m_hwrite_i    (m_hwrite),
    .m_hrdata_o    (m_hrdata),
    .m_hready_o    (m_hready),
    .m_hresp_o     (m_hresp),
    .f_haddr_o     (f_haddr),
    .f_hauser_o    (f_hauser),
    .f_hburst_o    (f_hburst),
    .f_hmastlock_o (f_hmastlock),
    .f_hprot_o     (f_hprot),
    .f_hsize_o     (f_hsize),
    .f_htrans_o    (f_htrans),
    .f_hwrite_o    (f_hwrite),
    .f_hrdata_i    (f_hrdata),
    .f_hready_i    (f_hready),
    .f_hresp_i     (f_hresp),
    .s_hsel_o      (s_hsel),
    .s_hready_o    (s_hready),
    .s_hrdata_i    (s_hrdata),
    .s_hreadyout_i (s_hreadyout),
    .s_hresp_i     (s_hresp)
);


//=============================================================================
// 2)  KNOBS, HELPERS
//=============================================================================

integer p_idle   = 10;                           // % of address phases left IDLE / BUSY
integer p_busy   = 20;                           // % of those that are BUSY
integer p_switch = 50;                           // % of transfers that change side
integer p_seq    = 20;                           // % of transfers that continue as SEQ
integer p_write  = 5;
integer p_cancel = 50;                           // % of ERRORs whose next transfer is cancelled
integer p_waitgo = 50;                           // % of waited IDLEs that start a transfer
integer s_ws_max = 0;
integer f_ws_max = 0;
integer s_errpct = 0;
integer f_errpct = 0;
reg     traffic  = 1'b0;

integer seed_var;
integer seed_dummy;
reg  [15:0] cyc = 16'h0;

always @(posedge hclk) cyc <= cyc + 16'h1;

function integer rnd;
    input integer n;
    begin
        rnd = (n <= 0) ? 0 : ($urandom % n);
    end
endfunction

function [31:0] data_of;
    input [31:0] a;
    input        side;                           // 1 subordinate, 0 fabric
    begin
        data_of = side ? {a[15:0], ~a[31:16]} : (a ^ 32'h5A5A_A5A5);
    end
endfunction

function [31:0] gen_addr;
    input        side;
    reg   [31:0] a;
    begin
        a = $urandom;
        if (side)                    a[31:28] = 4'h4;
        else if (a[31:28] == 4'h4)   a[31:28] = 4'hC;
        gen_addr = a;
    end
endfunction

wire [EW-1:0] m_pack = {m_haddr, m_hauser, m_hburst, m_hmastlock, m_hprot, m_hsize, m_htrans, m_hwrite};
wire [EW-1:0] f_pack = {f_haddr, f_hauser, f_hburst, f_hmastlock, f_hprot, f_hsize, f_htrans, f_hwrite};


//=============================================================================
// 3)  SUBORDINATE AND FABRIC MODELS
//=============================================================================
// Data phase: s_wait wait states, then OKAY with data_of(addr), or a
// two-cycle ERROR ({hreadyout, hresp} = 01 then 11).

reg         s_act = 1'b0, s_err = 1'b0, s_e2 = 1'b0;
reg   [3:0] s_wait = 4'h0;
reg  [31:0] s_addr = 32'h0;
wire        s_done = s_act & (s_wait == 4'h0) & (~s_err | s_e2);
wire        s_acc  = s_hsel & s_hready & m_htrans[1];

assign s_hreadyout = ~s_act | s_done;
assign s_hresp     =  s_act & (s_wait == 4'h0) & s_err;
assign s_hrdata    = (s_act & (s_wait == 4'h0) & ~s_err) ? data_of(s_addr, 1'b1) : {16'hBAD5, cyc};

always @(posedge hclk)
    if (!hresetn) begin
        s_act <= 1'b0; s_err <= 1'b0; s_e2 <= 1'b0; s_wait <= 4'h0;
    end else begin
        if (s_act) begin
            if (s_wait != 4'h0)       s_wait <= s_wait - 4'h1;
            else if (s_err & ~s_e2)   s_e2   <= 1'b1;
            else                      s_act  <= 1'b0;
        end
        if (s_acc) begin
            if (s_act & ~s_done) begin
                $display("ERROR [%0t]: subordinate took an address phase during its own waited data phase", $time);
                error = error + 1;
            end
            s_act  <= 1'b1;
            s_wait <= rnd(s_ws_max + 1);
            s_err  <= (rnd(100) < s_errpct);
            s_e2   <= 1'b0;
            s_addr <= m_haddr;
        end
    end

// The fused fabric's executable port: hsel tied high, its HREADY input is
// its own HREADYOUT (ahb_interconnect_fused), writes answered ERROR
reg         f_act = 1'b0, f_err = 1'b0, f_e2 = 1'b0;
reg   [3:0] f_wait = 4'h0;
reg  [31:0] f_addr = 32'h0;
wire        f_done = f_act & (f_wait == 4'h0) & (~f_err | f_e2);
wire        f_acc  = f_hready & f_htrans[1];

assign f_hready = ~f_act | f_done;
assign f_hresp  =  f_act & (f_wait == 4'h0) & f_err;
assign f_hrdata = (f_act & (f_wait == 4'h0) & ~f_err) ? data_of(f_addr, 1'b0) : {16'hBADF, cyc};

always @(posedge hclk)
    if (!hresetn) begin
        f_act <= 1'b0; f_err <= 1'b0; f_e2 <= 1'b0; f_wait <= 4'h0;
    end else begin
        if (f_act) begin
            if (f_wait != 4'h0)       f_wait <= f_wait - 4'h1;
            else if (f_err & ~f_e2)   f_e2   <= 1'b1;
            else                      f_act  <= 1'b0;
        end
        if (f_acc) begin
            f_act  <= 1'b1;
            f_wait <= rnd(f_ws_max + 1);
            f_err  <= f_hwrite | (rnd(100) < f_errpct);
            f_e2   <= 1'b0;
            f_addr <= f_haddr;
        end
    end


//=============================================================================
// 4)  MANAGER
//=============================================================================

reg     last_ready = 1'b1;                       // HREADY at the last edge
reg     err1       = 1'b0;                       // the last cycle was an ERROR's first
reg     cur_s      = 1'b0;
integer n_tr       = 0;                          // transfers issued (accepted) in this phase

integer cnt_cancel = 0, cnt_waitgo = 0, cnt_seq = 0, cnt_busy = 0;

always @(posedge hclk) begin
    last_ready <= m_hready;
    err1       <= m_hresp & ~m_hready;
end

task new_aph;
    begin
        if (!traffic || (rnd(100) < p_idle)) begin
            m_htrans = (traffic && (rnd(100) < p_busy)) ? 2'b01 : 2'b00;
            m_haddr  = gen_addr(rnd(2));
            if (m_htrans == 2'b01) cnt_busy = cnt_busy + 1;
        end else begin
            if (rnd(100) < p_switch) cur_s = ~cur_s;
            if ((rnd(100) < p_seq) && (((m_haddr + 32'h4) >> 28 == 4'h4) == cur_s) && (sel == cur_s)) begin
                m_haddr  = m_haddr + 32'h4;
                m_htrans = 2'b11;
                cnt_seq  = cnt_seq + 1;
            end else begin
                m_haddr  = gen_addr(cur_s);
                m_htrans = 2'b10;
            end
            m_hauser    = $urandom;
            m_hburst    = $urandom;
            m_hmastlock = (rnd(100) < 5);
            m_hprot     = $urandom;
            m_hsize     = $urandom;                // passed through: any value
            m_hwrite    = (rnd(100) < p_write);
        end
    end
endtask

always @(negedge hclk)
    if (!hresetn) begin
        m_htrans = 2'b00;
    end else if (m_htrans[1] & ~last_ready) begin
        if (err1 && (rnd(100) < p_cancel)) begin
            m_htrans   = 2'b00;
            cnt_cancel = cnt_cancel + 1;
        end
    end else if (~last_ready) begin
        if (traffic && (rnd(100) < p_waitgo)) begin
            new_aph;
            if (m_htrans[1]) cnt_waitgo = cnt_waitgo + 1;
        end
    end else begin
        new_aph;
    end


//=============================================================================
// 5)  SCOREBOARD
//=============================================================================

reg  [EW-1:0] qs [0:QD-1];
reg  [EW-1:0] qf [0:QD-1];
integer       qs_n = 0, qf_n = 0, ii;
reg           dph_v = 1'b0, dph_side = 1'b0;
reg    [31:0] dph_addr = 32'h0;
reg           own_act, own_done, own_err, own_e2;
reg     [3:0] own_wait;
reg    [31:0] own_addr;
reg           s_compl, buffered, f_push;

integer cnt_xws = 0, exp_xws = 0;
integer cnt_err_s = 0, cnt_err_f = 0, cnt_err_s_buf = 0, cnt_err_f_to_s = 0;
integer cnt_tr_s = 0, cnt_tr_f = 0;

always @(posedge hclk)
    if (!hresetn) begin
        exp_xws = exp_xws - qf_n;                // a buffered transfer the reset discarded
        qs_n  = 0;
        qf_n  = 0;
        dph_v = 1'b0;
    end else begin
        s_compl  = 1'b0;
        buffered = 1'b0;
        f_push   = 1'b0;

        // Data phase in progress
        if (dph_v) begin
            own_act  = dph_side ? s_act  : f_act;
            own_done = dph_side ? s_done : f_done;
            own_err  = dph_side ? s_err  : f_err;
            own_e2   = dph_side ? s_e2   : f_e2;
            own_wait = dph_side ? s_wait : f_wait;
            own_addr = dph_side ? s_addr : f_addr;
            if (m_hready) begin
                if (!own_done) begin
                    $display("ERROR [%0t]: data phase of 0x%08x (%0s) completed before its owner", $time,
                             dph_addr, dph_side ? "sub" : "fabric");
                    error = error + 1;
                end else if (own_addr !== dph_addr) begin
                    $display("ERROR [%0t]: data phase of 0x%08x answered by the owner's 0x%08x", $time, dph_addr, own_addr);
                    error = error + 1;
                end else if (own_err) begin
                    if (m_hresp !== 1'b1) begin
                        $display("ERROR [%0t]: ERROR of 0x%08x lost", $time, dph_addr);
                        error = error + 1;
                    end
                    if (dph_side) cnt_err_s = cnt_err_s + 1;
                    else          cnt_err_f = cnt_err_f + 1;
                end else begin
                    if (m_hresp !== 1'b0) begin
                        $display("ERROR [%0t]: OKAY of 0x%08x seen as ERROR", $time, dph_addr);
                        error = error + 1;
                    end
                    if (m_hrdata !== data_of(dph_addr, dph_side)) begin
                        $display("ERROR [%0t]: read 0x%08x (%0s): got 0x%08x expected 0x%08x", $time, dph_addr,
                                 dph_side ? "sub" : "fabric", m_hrdata, data_of(dph_addr, dph_side));
                        error = error + 1;
                    end
                end
                s_compl = dph_side;
                if (!dph_side && own_err && m_htrans[1] && sel) cnt_err_f_to_s = cnt_err_f_to_s + 1;
                dph_v   = 1'b0;
            end else begin
                if (own_done) begin
                    $display("ERROR [%0t]: owner of 0x%08x completed, manager still waits", $time, dph_addr);
                    error = error + 1;
                end
                if (m_hresp !== (own_act & (own_wait == 4'h0) & own_err & ~own_e2)) begin
                    $display("ERROR [%0t]: HRESP %b in a wait of 0x%08x", $time, m_hresp, dph_addr);
                    error = error + 1;
                end
                if (!own_act) cnt_xws = cnt_xws + 1;
            end
        end else if ((m_hready !== 1'b1) || (m_hresp !== 1'b0)) begin
            $display("ERROR [%0t]: no data phase in progress, HREADY %b HRESP %b", $time, m_hready, m_hresp);
            error = error + 1;
        end

        // Manager issues a transfer
        if (m_hready & m_htrans[1]) begin
            if (sel) begin
                qs[qs_n] = m_pack; qs_n = qs_n + 1;
                cnt_tr_s = cnt_tr_s + 1;
            end else begin
                qf[qf_n] = m_pack; qf_n = qf_n + 1;
                f_push   = 1'b1;
                cnt_tr_f = cnt_tr_f + 1;
                if (s_compl) begin
                    buffered = 1'b1;
                    exp_xws  = exp_xws + 1;
                    if (s_err) cnt_err_s_buf = cnt_err_s_buf + 1;
                end
            end
            dph_v    = 1'b1;
            dph_side = sel;
            dph_addr = m_haddr;
            n_tr     = n_tr + 1;
        end

        // The sides take their address phases
        if (s_acc) begin
            if (qs_n == 0) begin
                $display("ERROR [%0t]: subordinate took a transfer nobody issued (0x%08x)", $time, m_haddr);
                error = error + 1;
            end else begin
                if (m_pack !== qs[0]) begin
                    $display("ERROR [%0t]: subordinate address phase %h expected %h", $time, m_pack, qs[0]);
                    error = error + 1;
                end
                for (ii = 1; ii < QD; ii = ii + 1) qs[ii-1] = qs[ii];
                qs_n = qs_n - 1;
            end
        end
        if (f_acc) begin
            if (qf_n == 0) begin
                $display("ERROR [%0t]: fabric took a transfer nobody issued (0x%08x)", $time, f_haddr);
                error = error + 1;
            end else begin
                if (f_pack !== qf[0]) begin
                    $display("ERROR [%0t]: fabric address phase %h expected %h", $time, f_pack, qf[0]);
                    error = error + 1;
                end
                for (ii = 1; ii < QD; ii = ii + 1) qf[ii-1] = qf[ii];
                qf_n = qf_n - 1;
            end
        end

        // Latency: the subordinate at once, the fabric at once or (buffered) next cycle
        if (qs_n != 0) begin
            $display("ERROR [%0t]: subordinate did not take its transfer in the issue cycle", $time);
            error = error + 1;
            qs_n  = 0;
        end
        if ((qf_n > 1) || ((qf_n == 1) && !(f_push && buffered))) begin
            $display("ERROR [%0t]: fabric transfer not presented in time (%0d pending)", $time, qf_n);
            error = error + 1;
            qf_n  = 0;
        end
    end


//=============================================================================
// 6)  BUS CHECKS
//=============================================================================

// AHB-Lite address stability: a transfer presented in a waited, non-ERROR
// cycle is presented unchanged in the next one (manager bus: the bench;
// fabric bus: the DUT)
reg  [EW-1:0] pm, pf;
reg           pm_t, pm_hr, pm_resp, pf_t, pf_hr, pf_resp, armed = 1'b0;

always @(posedge hclk)
    if (!hresetn) begin
        armed <= 1'b0;
    end else begin
        if (armed & pm_t & ~pm_hr & ~pm_resp & (m_pack !== pm)) begin
            $display("ERROR [%0t]: bench manager changed a waited address phase", $time);
            error = error + 1;
        end
        if (armed & pf_t & ~pf_hr & ~pf_resp & (f_pack !== pf)) begin
            $display("ERROR [%0t]: fabric bus changed a waited address phase: %h -> %h", $time, pf, f_pack);
            error = error + 1;
        end
        pm <= m_pack; pm_t <= m_htrans[1]; pm_hr <= m_hready; pm_resp <= m_hresp;
        pf <= f_pack; pf_t <= f_htrans[1]; pf_hr <= f_hready; pf_resp <= f_hresp;
        armed <= 1'b1;
    end

// hclk_en_o low: the next edge changes no state
reg              en_chk = 1'b0;
reg  [EW+1:0]    en_snap;

always @(posedge hclk) begin
    en_chk  <= hresetn & ~hclk_en;
    en_snap <= {dut.pend, dut.dph_s, dut.b_aph};
end

always @(negedge hclk)
    if (en_chk & hresetn & ({dut.pend, dut.dph_s, dut.b_aph} !== en_snap)) begin
        $display("ERROR [%0t]: state changed on an edge with hclk_en_o low", $time);
        error = error + 1;
    end


//=============================================================================
// 7)  PHASES
//=============================================================================

integer cnt_rst_pend = 0, guard;

task run_phase;
    input [8*24:1] name;
    input integer  idle, sw, sws, fws, serr, ferr;
    begin
        p_idle = idle; p_switch = sw; s_ws_max = sws; f_ws_max = fws; s_errpct = serr; f_errpct = ferr;
        n_tr   = 0;
        traffic = 1'b1;
        while (n_tr < NTR) @(posedge hclk);
        traffic = 1'b0;
        repeat (40) @(posedge hclk);
        $display("  phase %0s: %0d errors so far", name, error);
    end
endtask

initial begin
    $display("");
    $display(" =======================================================");
    $display("| ahb_x_split unit test (ASYNC_RST_EN=%0d, seed 0x%08x) |", ARST, SEED_VAL);
    $display(" =======================================================");
    seed_var   = SEED_VAL;
    seed_dummy = $urandom(seed_var);

    repeat (3) @(negedge hclk);
    hresetn = 1'b1;
    repeat (3) @(negedge hclk);

    //         name                      idle sw  sws fws serr ferr
    run_phase("zero wait states       ",  10, 50,  0,  0,  0,  0);
    run_phase("random wait states     ",  10, 40,  3,  3,  0,  0);
    run_phase("slow subordinate       ",   5, 70,  7,  0,  0,  0);
    run_phase("slow fabric            ",   5, 70,  0,  7,  0,  0);
    run_phase("errors                 ",  10, 50,  2,  2, 15, 15);
    run_phase("errors, zero waits     ",   5, 60,  0,  0, 20, 20);
    run_phase("long same-side runs    ",  30,  5,  3,  3,  2,  2);

    // Reset while a buffered transfer is presented
    p_idle = 5; p_switch = 80; s_ws_max = 1; f_ws_max = 1; s_errpct = 0; f_errpct = 0;
    traffic = 1'b1;
    guard   = 0;
    while ((cnt_rst_pend < 8) && (guard < 20000)) begin
        @(negedge hclk);
        guard = guard + 1;
        if (dut.pend) begin
            hresetn      = 1'b0;
            cnt_rst_pend = cnt_rst_pend + 1;
            repeat (3) @(negedge hclk);
            hresetn      = 1'b1;
            if (dut.pend | dut.dph_s) begin
                $display("ERROR [%0t]: state not cleared by reset", $time);
                error = error + 1;
            end
        end
    end
    traffic = 1'b0;
    repeat (40) @(posedge hclk);

    if (qs_n != 0 || qf_n != 0 || dph_v) begin
        $display("ERROR: transfers left at the end (sub %0d, fabric %0d, data phase %b)", qs_n, qf_n, dph_v);
        error = error + 1;
    end
    if (cnt_xws != exp_xws) begin
        $display("ERROR: %0d inserted wait states for %0d buffered transfers", cnt_xws, exp_xws);
        error = error + 1;
    end

    $display("");
    $display("  transfers: subordinate %0d, fabric %0d (buffered %0d, inserted wait states %0d)",
             cnt_tr_s, cnt_tr_f, exp_xws, cnt_xws);
    $display("  errors: subordinate %0d (then fabric buffered %0d), fabric %0d (then subordinate %0d), cancelled %0d",
             cnt_err_s, cnt_err_s_buf, cnt_err_f, cnt_err_f_to_s, cnt_cancel);
    $display("  started from a waited IDLE %0d, SEQ %0d, BUSY %0d, resets with a buffered transfer %0d",
             cnt_waitgo, cnt_seq, cnt_busy, cnt_rst_pend);
    if (exp_xws == 0 || cnt_err_s == 0 || cnt_err_f == 0 || cnt_err_s_buf == 0 || cnt_err_f_to_s == 0 ||
        cnt_cancel == 0 || cnt_waitgo == 0 || cnt_seq == 0 || cnt_busy == 0 || cnt_rst_pend < 8) begin
        $display("ERROR: a corner case was never hit");
        error = error + 1;
    end

    $display("");
    $display(" =======================================================");
    if (error == 0) $display("|               SIMULATION PASSED                       |");
    else            $display("|               SIMULATION FAILED  (%0d errors)          |", error);
    $display(" =======================================================");
    $display("");
    $finish;
end

initial begin
    #20000000;
    $display("ERROR: TIMEOUT");
    $display("|               SIMULATION FAILED  (timeout)            |");
    $finish;
end

`ifndef NODUMP
initial begin
    $dumpfile("tb_ahb_x_split.vcd");
    $dumpvars(0, tb_ahb_x_split);
end
`endif

`ifdef ARV_COV_RESET_ZERO
// Coverage counts start once reset is released: the Verilator coverage flow starts
// every flop at 1 so the asynchronous resets see an edge, and the reset driving them
// to 0 would otherwise count as a toggle of every bit.
initial begin
    wait (hresetn === 1'b0);
    @(posedge hresetn);
    $c("Verilated::threadContextp()->coveragep()->zero();");
end
`endif

endmodule // tb_ahb_x_split
