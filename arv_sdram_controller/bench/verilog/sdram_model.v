//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    sdram_model
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : sdram_model.v
// Module Description : Behavioural x16 SDR SDRAM (one chip, four banks) with
//                      a protocol and timing checker, for the bench only.
//                        + commands NOP, ACTIVE, READ, WRITE, PRECHARGE
//                          (one / all), AUTO REFRESH, MODE REGISTER and
//                          EXTENDED MODE REGISTER (mobile SDR, BA = 2'b10)
//                        + burst length 1/2/4/8 sequential from the mode
//                          register, CAS latency 2/3; a column command that
//                          cuts a burst is an error (the controller never
//                          does it)
//                        + read data driven tAC after the clock edge, held
//                          tOH after the next one, low-Z at tLZ, high-Z at
//                          tHZ; X between tOH and tAC
//                        + checks, in clock cycles: tRCD, tRAS, tRC, tRP,
//                          tRRD, tWR, tRFC, tMRD, read-to-precharge, the
//                          initialisation order and wait, the refresh
//                          interval, and in time: input setup/hold of the
//                          command, address, DQM and write data pins, and
//                          DQ contention with the controller (ctl_oe_i)
//                      Pins are judged once CKE has been low (the controller's
//                      power-on reset): before it, a synchronous-reset build
//                      drives whatever its flops start with. CKE low again
//                      restarts the initialisation checks (the array keeps
//                      its contents).
//                      The array holds 1 << MEM_AW halfwords indexed by
//                      {bank, row, column}, the upper row bits folded.
//----------------------------------------------------------------------------
`timescale 1ns/1ps

module sdram_model #(
    parameter       ROW_W     = 13,
    parameter       COL_W     = 10,
    parameter       MEM_AW    = 20,         // halfwords stored = 1 << MEM_AW
    parameter       T_RCD     = 3,
    parameter       T_RP      = 3,
    parameter       T_RC      = 7,
    parameter       T_RAS     = 5,
    parameter       T_RRD     = 2,
    parameter       T_WR      = 2,
    parameter       T_RFC     = 9,
    parameter       T_MRD     = 2,
    parameter       INIT_MIN  = 100,        // cycles of NOP required after the first clock with CKE high
    parameter       REFI_MAX  = 900,        // longest allowed gap between AUTO REFRESH commands
    parameter       INIT_REF  = 8,          // AUTO REFRESH required between the initial PRECHARGE ALL and MODE REGISTER
    parameter       T_RAS_MAX = 10000,      // longest a row may stay open (tRAS max)
    parameter real  TAC       = 6.0,        // access time from clock, CL = 3 (ns)
    parameter real  TOH       = 2.5,        // output hold (ns)
    parameter real  TLZ       = 1.0,        // output low-Z from clock (ns)
    parameter real  THZ       = 5.5,        // output high-Z from clock (ns)
    parameter real  TIS       = 1.5,        // input setup (ns)
    parameter real  TIH       = 0.8         // input hold (ns)
) (
    input  wire             clk_i,
    input  wire             cke_i,
    input  wire             cs_n_i,
    input  wire             ras_n_i,
    input  wire             cas_n_i,
    input  wire             we_n_i,
    input  wire       [1:0] ba_i,
    input  wire [ROW_W-1:0] a_i,
    input  wire       [1:0] dqm_i,
    inout  wire      [15:0] dq_io,
    input  wire             ctl_oe_i        // the controller drives DQ (at the device pins)
);

reg  [15:0] mem [0:(1<<MEM_AW)-1];

integer     errors;
integer     cyc;
integer     n_act, n_rd, n_wr, n_pre, n_ref;

// device state
reg         init_mrs, init_emrs;
integer     init_ref;
integer     first_cyc;
reg         seen_pall;
reg         seen_cmd;                       // a command since the power-up pause began
reg         seen_cmd_dqm;                   // ... the pause's DQM error reported
reg   [2:0] mr_bl;                          // burst length code
reg   [2:0] mr_cl;
reg  [12:0] emr;

reg         open   [0:3];
reg  [ROW_W-1:0] row [0:3];
integer     t_act  [0:3];
integer     t_pre  [0:3];
integer     t_wrl  [0:3];                   // cycle of the last write beat
integer     t_rd   [0:3];
integer     t_act_any, t_ref, t_mrs, t_col;

// burst in progress
integer     b_left;                         // beats left in the current burst
reg         b_wr;
reg   [1:0] b_bank;
reg [COL_W-1:0] b_col;
integer     b_len;

// read output pipeline: beat due at cycle k
reg  [15:0] rpipe_d [0:7];
reg         rpipe_v [0:7];

reg  [15:0] dq_r;
reg         drv;
assign dq_io = dq_r;

integer     i;

initial begin
    errors = 0; cyc = 0; first_cyc = -1;
    n_act = 0; n_rd = 0; n_wr = 0; n_pre = 0; n_ref = 0;
    init_mrs = 0; init_emrs = 0; init_ref = 0; seen_pall = 0; seen_cmd = 0; seen_cmd_dqm = 0;
    mr_bl = 3'd0; mr_cl = 3'd3; emr = 13'd0;
    t_act_any = -1000; t_ref = -1000; t_mrs = -1000; t_col = -1000;
    b_left = 0; b_wr = 0; b_bank = 0; b_col = 0; b_len = 1;
    dq_r = 16'hzzzz; drv = 1'b0;
    for (i = 0; i < 4; i = i + 1) begin
        open[i] = 1'b0; row[i] = 0;
        t_act[i] = -1000; t_pre[i] = -1000; t_wrl[i] = -1000; t_rd[i] = -1000;
    end
    for (i = 0; i < 8; i = i + 1) begin
        rpipe_v[i] = 1'b0; rpipe_d[i] = 16'h0;
    end
end

task err;
    input [8*96-1:0] msg;
    begin
        errors = errors + 1;
        if (errors <= 20)
            $display("SDRAM MODEL ERROR @%0t (cycle %0d): %0s", $realtime, cyc, msg);
    end
endtask

function integer idx;
    input [1:0]       bank;
    input [ROW_W-1:0] r;
    input [COL_W-1:0] c;
    reg   [2+ROW_W+COL_W-1:0] full;
    begin
        full = {bank, r, c};
        idx  = {full[2+ROW_W+COL_W-1 -: 2], full[COL_W +: (MEM_AW-2-COL_W)], full[COL_W-1:0]};
    end
endfunction

function integer bl_beats;
    input [2:0] code;
    begin
        case (code)
            3'd0: bl_beats = 1;
            3'd1: bl_beats = 2;
            3'd2: bl_beats = 4;
            3'd3: bl_beats = 8;
            default: bl_beats = 1;
        endcase
    end
endfunction

//------------------------------------------------------------------
// Input setup / hold
//------------------------------------------------------------------
realtime    t_in_chg;                       // last change of a sampled input
realtime    t_edge;
initial begin t_in_chg = -100.0; t_edge = -100.0; end

reg         prev_cmd;
initial prev_cmd = 1'b0;
always @(cs_n_i or ras_n_i or cas_n_i or we_n_i or ba_i or a_i or dqm_i) begin
    t_in_chg = $realtime;
    if (cke_i && prev_cmd && ($realtime - t_edge < TIH))
        err("input hold time violated (command / address / DQM)");
end

always @(dq_io) begin
    if (ctl_oe_i && b_wr && (b_left > 0) && ($realtime - t_edge < TIH))
        err("write data hold time violated");
end

realtime    t_dq_chg;
initial t_dq_chg = -100.0;
always @(dq_io) if (ctl_oe_i) t_dq_chg = $realtime;

//------------------------------------------------------------------
// Contention
//------------------------------------------------------------------
always @(drv or ctl_oe_i) begin
    if (drv && ctl_oe_i)
        err("DQ contention: device and controller drive together");
end

//------------------------------------------------------------------
// Clock edge
//------------------------------------------------------------------
wire        cmd_nop = cs_n_i | (ras_n_i & cas_n_i & we_n_i);
wire  [2:0] cmd     = {ras_n_i, cas_n_i, we_n_i};
reg   [1:0] bk;
reg   [COL_W-1:0] col;
reg  [15:0] beat;
integer     bi;
reg         drive_now;
reg         drive_prev;
initial drive_prev = 1'b0;

reg         seen_cke_low;
initial seen_cke_low = 1'b0;
always @(cke_i) if (cke_i === 1'b0) begin
    // the controller is (again) in its power-on reset: the checker expects a
    // new initialisation; the array keeps its contents
    seen_cke_low = 1'b1;
    first_cyc = -1; init_mrs = 1'b0; init_emrs = 1'b0; init_ref = 0; seen_pall = 1'b0; seen_cmd = 1'b0; seen_cmd_dqm = 1'b0;
    b_left = 0; t_ref = -1000;
    for (i = 0; i < 4; i = i + 1) open[i] = 1'b0;
end

always @(posedge clk_i) begin
    t_edge = $realtime;
    if (cke_i && seen_cke_low) begin
        if (first_cyc < 0) first_cyc = cyc;
        if (!seen_cmd && cmd_nop && ((cyc - first_cyc) < INIT_MIN) && (dqm_i !== 2'b11)) begin   // (the initial pause)
            if (!seen_cmd_dqm) err("DQM not held high during the power-up pause");
            seen_cmd_dqm = 1'b1;
        end
        if (!cmd_nop) seen_cmd = 1'b1;
        for (bi = 0; bi < 4; bi = bi + 1)
            if (open[bi] && (cyc - t_act[bi] == T_RAS_MAX + 1)) err("row open longer than tRAS(max)");

        if (!cmd_nop && ($realtime - t_in_chg < TIS))
            err("input setup time violated (command / address)");

        //---------------- write beat of a burst in progress
        if (b_left > 0 && b_wr) begin
            if (!ctl_oe_i) err("write beat without controller data");
            if ($realtime - t_dq_chg < TIS) err("write data setup time violated");
        end

        prev_cmd = !cmd_nop || (b_left > 0 && b_wr);
        //---------------- command decode
        if (!cmd_nop) begin
            bk = ba_i;
            if (first_cyc >= 0 && (cyc - first_cyc) < INIT_MIN)
                err("command during the power-up wait");
            if (cyc - t_ref < T_RFC) err("command inside tRFC");
            if (cyc - t_mrs < T_MRD) err("command inside tMRD");

            case (cmd)
            3'b011: begin // ACTIVE
                n_act = n_act + 1;
                if (!init_mrs) err("ACTIVE before the mode register is set");
                if (open[bk]) err("ACTIVE to an open bank");
                if (cyc - t_pre[bk] < T_RP) err("tRP violated (ACTIVE)");
                if (cyc - t_act[bk] < T_RC) err("tRC violated");
                if (cyc - t_act_any < T_RRD) err("tRRD violated");
                open[bk] = 1'b1; row[bk] = a_i; t_act[bk] = cyc; t_act_any = cyc;
            end
            3'b101, 3'b100: begin // READ / WRITE
                col = a_i[COL_W-1:0];
                if (cmd == 3'b101) n_rd = n_rd + 1; else n_wr = n_wr + 1;
                if (!open[bk]) err("READ/WRITE to a closed bank");
                if (cyc - t_act[bk] < T_RCD) err("tRCD violated");
                if (a_i[10]) err("auto-precharge is not expected");
                if (b_left > 0) err("column command cuts a burst");
                if (cmd == 3'b100 && (rpipe_v[1] || rpipe_v[2] || rpipe_v[3])) err("WRITE while read data is pending");
                b_left = bl_beats(mr_bl); b_len = b_left; b_wr = (cmd == 3'b100);
                b_bank = bk; b_col = col; t_col = cyc;
                if (cmd == 3'b101) t_rd[bk] = cyc;
            end
            3'b010: begin // PRECHARGE
                n_pre = n_pre + 1;
                for (bi = 0; bi < 4; bi = bi + 1) begin
                    if ((a_i[10] || bi == bk) && open[bi]) begin
                        if (cyc - t_act[bi] < T_RAS) err("tRAS violated");
                        if (cyc - t_wrl[bi] < T_WR) err("tWR violated");
                        if (cyc - t_rd[bi] < bl_beats(mr_bl)) err("PRECHARGE inside a read burst");
                    end
                    if (a_i[10] || bi == bk) begin
                        open[bi] = 1'b0; t_pre[bi] = cyc;
                    end
                end
                if (a_i[10]) begin seen_pall = 1'b1; init_ref = 0; end
            end
            3'b001: begin // AUTO REFRESH
                n_ref = n_ref + 1;
                for (bi = 0; bi < 4; bi = bi + 1) begin
                    if (open[bi]) err("AUTO REFRESH with a bank open");
                    if (cyc - t_pre[bi] < T_RP) err("tRP violated (AUTO REFRESH)");
                    if (cyc - t_act[bi] < T_RC) err("tRC violated (AUTO REFRESH)");
                end
                if (!seen_pall) err("AUTO REFRESH before the initial PRECHARGE ALL");
                if (init_mrs && (cyc - t_ref > REFI_MAX)) err("refresh interval exceeded");
                init_ref = init_ref + 1;
                t_ref = cyc;
            end
            3'b000: begin // MODE REGISTER
                for (bi = 0; bi < 4; bi = bi + 1)
                    if (open[bi]) err("MODE REGISTER with a bank open");
                if (bk == 2'b00) begin
                    if (init_ref < INIT_REF) err("MODE REGISTER before INIT_REF AUTO REFRESH since the PRECHARGE ALL");
                    mr_bl = a_i[2:0]; mr_cl = a_i[6:4];
                    if (a_i[3]) err("interleaved burst is not expected");
                    if (a_i[9]) err("single-location write is not expected");
                    if (mr_cl != 3'd2 && mr_cl != 3'd3) err("CAS latency not 2 or 3");
                    init_mrs = 1'b1;
                end else if (bk == 2'b10) begin
                    emr = a_i; init_emrs = 1'b1;
                end else
                    err("MODE REGISTER to a reserved bank address");
                t_mrs = cyc;
            end
            default: err("unsupported command");
            endcase
        end

        //---------------- burst beats (the column command's own cycle is beat 0)
        for (bi = 0; bi < 7; bi = bi + 1) begin
            rpipe_v[bi] = rpipe_v[bi+1]; rpipe_d[bi] = rpipe_d[bi+1];
        end
        rpipe_v[7] = 1'b0;

        if (b_left > 0) begin
            i = idx(b_bank, row[b_bank], (b_col & ~(b_len - 1)) | ((b_col + (b_len - b_left)) & (b_len - 1)));
            if (b_wr) begin
                beat = mem[i];
                if (!dqm_i[0]) beat[7:0]  = dq_io[7:0];
                if (!dqm_i[1]) beat[15:8] = dq_io[15:8];
                mem[i] = beat;
                t_wrl[b_bank] = cyc;
            end else begin
                rpipe_v[mr_cl - 1] = 1'b1;
                rpipe_d[mr_cl - 1] = mem[i];
            end
            b_left = b_left - 1;
        end

        //---------------- read output: the beat at stage 0 is driven during the next cycle
        drive_now = rpipe_v[0];
        if (drive_now) begin
            if (!drive_prev) begin
                drv <= #(TLZ) 1'b1;
                dq_r <= #(TLZ) 16'hxxxx;
            end else
                dq_r <= #(TOH) 16'hxxxx;
            dq_r <= #(TAC) rpipe_d[0];
        end else if (drive_prev) begin
            dq_r <= #(TOH) 16'hxxxx;
            dq_r <= #(THZ) 16'hzzzz;
            drv  <= #(THZ) 1'b0;
        end
        drive_prev = drive_now;
    end
    if (init_mrs && (cyc - t_ref > REFI_MAX) && (cyc - t_ref == REFI_MAX + 1))
        err("refresh starvation: no AUTO REFRESH within REFI_MAX cycles");
    cyc = cyc + 1;
end

endmodule
