//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_sdram_controller
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_sdram_controller.v
// Module Description : SDR SDRAM controller, x16 data bus, 1 or 2 chips.
//                        + NR_PORTS request/burst ports (1..4) in the system
//                          clock domain: a request (word address, 1..16
//                          words, incrementing or wrapping), an in-order
//                          write data stream, an in-order read data stream
//                          whose consumer is always ready
//                        + round-robin arbitration; a write request is
//                          accepted together with its first word; requests
//                          are served in acceptance order across all ports,
//                          so a request sees the data of every write
//                          accepted before it
//                        + memory clock clk_mem_i = CLK_RATIO x hclk_i
//                          (1..4), synchronous, rising edges aligned; the
//                          domains meet in arv_sdram_fifo, in the
//                          configuration and status between arv_sdram_regs
//                          and the engine, and at the truncation hint
//                          rtrunc_i (a requester flop to a memory-clock flop)
//                        + command engine, refresh and initialisation in
//                          arv_sdram_engine
//                      Both clocks run whenever the controller is powered
//                      (refresh); both resets are the power-on reset, one
//                      copy per domain, so a system or hart reset leaves the
//                      device initialised, refreshed and its contents intact.
//----------------------------------------------------------------------------
`default_nettype none

module  arv_sdram_controller #(
    parameter                 NR_PORTS     = 2,       // request ports (1..4)
    parameter                 CLK_RATIO    = 3,       // clk_mem_i / hclk_i (1..4)
    parameter                 NR_CS        = 1,       // SDRAM chips (1 or 2)
    parameter                 ROW_W        = 13,      // row address bits (11..14)
    parameter                 COL_W        = 10,      // column address bits (2..10)
    parameter                 T_CL         = 3,       // CAS latency, memory cycles (2 or 3)
    parameter                 T_RCD        = 3,       // ACTIVE to READ/WRITE
    parameter                 T_RP         = 3,       // PRECHARGE to ACTIVE
    parameter                 T_RC         = 7,       // ACTIVE to ACTIVE, same bank
    parameter                 T_RAS        = 5,       // ACTIVE to PRECHARGE
    parameter                 T_RRD        = 2,       // ACTIVE to ACTIVE, other bank
    parameter                 T_WR         = 2,       // write recovery
    parameter                 T_RFC        = 9,       // AUTO REFRESH period
    parameter                 T_MRD        = 2,       // MODE REGISTER SET to command
    parameter                 T_RDWR       = 6,       // READ to WRITE command (DQ turnaround)
    parameter                 T_REFI       = 793,     // AUTO REFRESH interval
    parameter                 INIT_WAIT    = 20313,   // power-up NOP cycles
    parameter                 RD_LAT       = 4,       // READ command to beat-0 capture, memory cycles
    parameter                 EMRS_EN      = 1,       // set the extended mode register (mobile SDR)
    parameter                 INIT_REF_N   = 8,       // AUTO REFRESH commands of the initialisation (2-31: at least the part's minimum)
    parameter                 RANK_SEQ     = 0,       // NR_CS = 2: all-chip commands to each chip in turn (decoded chip selects)
    parameter                 AUTO_INIT    = 1,       // 1: initialise at power-on with the reset values; 0: wait for CTRL.EN
    parameter     [ROW_W-1:0] EMRS_VAL     = {ROW_W{1'b0}}, // extended mode register value
    parameter                 RD_FIFO_AW   = 3,       // read data FIFO depth = 1 << RD_FIFO_AW words (2..4)
    parameter                 ASYNC_RST_EN = 1,       // Reset style: 1=async active-low reset, 0=synchronous reset
    // derived, do not override
    parameter                 AW           = ((NR_CS > 1) ? 1 : 0) + 2 + ROW_W + COL_W - 1  // word address width
) (

// CLOCKS & RESETS
    input  wire                     hclk_i,             // system clock (ungated)
    input  wire                     hrst_n_i,           // power-on reset, system clock domain
    input  wire                     clk_mem_i,          // memory clock, CLK_RATIO x hclk_i, aligned
    input  wire                     mrst_n_i,           // power-on reset, memory clock domain
    output wire                     init_done_o,        // device initialised (memory clock domain)

// REQUEST PORTS (port p in bits [p*w +: w])
    input  wire      [NR_PORTS-1:0] req_valid_i,        // request
    output wire      [NR_PORTS-1:0] req_ready_o,        // request accepted
    input  wire   [NR_PORTS*AW-1:0] req_addr_i,         // word address
    input  wire    [NR_PORTS*5-1:0] req_len_i,          // words, 1..16
    input  wire      [NR_PORTS-1:0] req_write_i,        // write
    input  wire      [NR_PORTS-1:0] req_wrap_i,         // wrapping burst (length 2, 4, 8 or 16)
    input  wire      [NR_PORTS-1:0] wvalid_i,           // write word
    output wire      [NR_PORTS-1:0] wready_o,           // write word accepted
    input  wire   [NR_PORTS*32-1:0] wdata_i,            // write data
    input  wire    [NR_PORTS*4-1:0] wstrb_i,            // byte strobes
    output wire      [NR_PORTS-1:0] rvalid_o,           // read word (the consumer is always ready)
    output wire   [NR_PORTS*32-1:0] rdata_o,            // read data
    output wire      [NR_PORTS-1:0] rlast_o,            // last word of the burst
    output wire      [NR_PORTS-1:0] rerr_o,             // read error (never set by this controller)
    input  wire      [NR_PORTS-1:0] rtrunc_i,           // end the port's oldest read not yet ended (hint, level)

// CONFIGURATION (APB4, PCLK = hclk_i; tie psel_i low to keep the reset values)
    input  wire                     psel_i,
    input  wire                     penable_i,
    input  wire               [7:0] paddr_i,
    input  wire                     pwrite_i,
    input  wire              [31:0] pwdata_i,
    input  wire               [3:0] pstrb_i,
    input  wire               [2:0] pprot_i,
    output wire                     pready_o,
    output wire              [31:0] prdata_o,
    output wire                     pslverr_o,

// SDRAM PINS
    output wire                     sdram_cke_o,        // clock enable
    output wire         [NR_CS-1:0] sdram_cs_n_o,       // chip selects
    output wire                     sdram_ras_n_o,      // row address strobe
    output wire                     sdram_cas_n_o,      // column address strobe
    output wire                     sdram_we_n_o,       // write enable
    output wire               [1:0] sdram_ba_o,         // bank address
    output wire         [ROW_W-1:0] sdram_a_o,          // address
    output wire               [1:0] sdram_dqm_o,        // byte masks
    output wire              [15:0] sdram_dq_o,         // write data
    output wire              [15:0] sdram_dq_oe_o,      // write data output enable, one flop per pin
    input  wire              [15:0] sdram_dq_i          // read data
);


//=============================================================================
// 1)  PARAMETER DECLARATION
//=============================================================================

// pragma translate_off
generate
    if ((NR_PORTS < 1) || (NR_PORTS > 4)) begin : CHECK_NR_PORTS
        initial $fatal(1, "arv_sdram_controller: NR_PORTS (%0d) must be 1..4.", NR_PORTS);
    end
    if ((CLK_RATIO < 1) || (CLK_RATIO > 4)) begin : CHECK_CLK_RATIO
        initial $fatal(1, "arv_sdram_controller: CLK_RATIO (%0d) must be 1..4.", CLK_RATIO);
    end
    if ((RD_FIFO_AW < 2) || (RD_FIFO_AW > 4)) begin : CHECK_RD_FIFO_AW
        initial $fatal(1, "arv_sdram_controller: RD_FIFO_AW (%0d) must be 2..4.", RD_FIFO_AW);
    end
    if (AW != (((NR_CS > 1) ? 1 : 0) + 2 + ROW_W + COL_W - 1)) begin : CHECK_AW
        initial $fatal(1, "arv_sdram_controller: AW is derived and must not be overridden.");
    end
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "arv_sdram_controller: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
    if ((AUTO_INIT != 0) && (AUTO_INIT != 1)) begin : CHECK_AUTO_INIT
        initial $fatal(1, "arv_sdram_controller: AUTO_INIT (%0d) must be 0 or 1.", AUTO_INIT);
    end
    if ((RANK_SEQ != 0) && (RANK_SEQ != 1)) begin : CHECK_RANK_SEQ
        initial $fatal(1, "arv_sdram_controller: RANK_SEQ (%0d) must be 0 or 1.", RANK_SEQ);
    end
    if ((INIT_REF_N < 2) || (INIT_REF_N > 31)) begin : CHECK_INIT_REF_N
        initial $fatal(1, "arv_sdram_controller: INIT_REF_N (%0d) must be 2..31.", INIT_REF_N);
    end
endgenerate
// pragma translate_on

localparam              ARST_EN = (ASYNC_RST_EN != 0);
localparam              NP      = NR_PORTS;
localparam              PID_W   = 2;                            // port identifier width
localparam              RQ_W    = PID_W + 6 + AW;               // {pid, write, wrap, len-1, addr}
localparam              CSB     = (NR_CS > 1) ? 1 : 0;
localparam              NB      = 4 * NR_CS;                    // banks
localparam              BW      = 2 + CSB;
localparam              RS_N    = COL_W - 1;                    // the engine's geometry selects (geo_o)
localparam              BS_LO   = 12;
localparam              BS_N    = COL_W + ROW_W - 12;
localparam              GEO_W   = RS_N + BS_N + ROW_W + 1;
localparam              SP_W    = NB + ROW_W;                   // {chip and bank one-hot, row}


//=============================================================================
// 2)  ARBITER (system clock domain)
//=============================================================================

wire              [4:0] owe_q;                      // write words still owed by the last write request
wire        [PID_W-1:0] own_q;                      // port owing them
wire        [PID_W-1:0] rr_q;                       // last granted port
wire                    rqf_full;
wire                    wdf_full;

reg            [NP-1:0] grant;
reg         [PID_W-1:0] gpid;

// A write is granted only with its first word, taken in the same cycle:
// a request whose first word is still owed would hold every other port.
wire           [NP-1:0] req_ok = req_valid_i & (~req_write_i | (wvalid_i & {NP{~wdf_full}}));
wire                    arb_hold = (owe_q != 5'd0) | rqf_full;

generate
    if (NP == 1) begin : g_arb1
        wire [PID_W-1:0] rr_unused = rr_q;
        always @(*) begin
            grant = req_ok & ~arb_hold;
            gpid  = {PID_W{1'b0}};
        end
    end else begin : g_arb_rr
        function [PID_W-1:0] rr_idx;                // (r + j) modulo NP, j = 1..NP
            input [PID_W-1:0] r;
            input [2:0]       j;
            integer           t;
            begin
                t = {{(32-PID_W){1'b0}}, r} + {29'd0, j};
                if (t >= NP) t = t - NP;
                rr_idx = t[PID_W-1:0];
            end
        endfunction

        reg   [PID_W-1:0] cand;
        integer           ki;
        integer           kp;
        always @(*) begin
            grant = {NP{1'b0}};
            gpid  = {PID_W{1'b0}};
            for (ki = NP; ki >= 1; ki = ki - 1) begin   // the lowest offset after rr_q wins
                cand = rr_idx(rr_q, ki[2:0]);
                for (kp = 0; kp < NP; kp = kp + 1)
                    if ((cand == kp[PID_W-1:0]) && req_ok[kp]) begin
                        grant     = {NP{1'b0}};
                        grant[kp] = 1'b1;
                        gpid      = cand;
                    end
            end
            if (arb_hold)
                grant = {NP{1'b0}};
        end
    end
endgenerate

wire                    rq_push = |grant;

wire                    owe_nz = (owe_q != 5'd0);
reg            [AW-1:0] g_addr;
reg               [3:0] g_lm1;                      // len - 1 (len[3:0]: 16 (5'd16) and 0 both read as 16)
reg                     g_wr;
reg                     g_wrap;
reg                     w_own;                      // the owing port's write word is valid
reg              [31:0] w_data;
reg               [3:0] w_strb;
reg            [NP-1:0] w_sel;                      // port whose write data is taken now
integer                 mi;
always @(*) begin
    g_addr  = {AW{1'b0}};
    g_lm1   = 4'd0;
    g_wr    = 1'b0;
    g_wrap  = 1'b0;
    w_own   = 1'b0;
    w_data  = 32'd0;
    w_strb  = 4'd0;
    for (mi = 0; mi < NP; mi = mi + 1) begin
        g_addr  = g_addr | ({AW{grant[mi]}} & req_addr_i[mi*AW +: AW]);
        g_lm1   = g_lm1  | ({4{grant[mi]}}  & (req_len_i[mi*5 +: 4] - 4'd1));
        g_wr    = g_wr   | (grant[mi] & req_write_i[mi]);
        g_wrap  = g_wrap | (grant[mi] & req_wrap_i[mi]);
        w_own   = w_own  | ((own_q == mi[PID_W-1:0]) & wvalid_i[mi]);
        w_sel[mi] = owe_nz ? (own_q == mi[PID_W-1:0]) : (grant[mi] & req_write_i[mi]);
        w_data  = w_data  | ({32{w_sel[mi]}} & wdata_i[mi*32 +: 32]);
        w_strb  = w_strb  | ({4{w_sel[mi]}}  & wstrb_i[mi*4 +: 4]);
    end
end

// a granted write has its first word valid and room for it (req_ok); while words are owed nothing
// is granted. The first word is taken with the grant, so len - 1 words are owed after it.
wire                    wd_push = (owe_nz & w_own & ~wdf_full) | g_wr;

arv_ipdff #(.WIDTH(5), .ARST_EN(ARST_EN)) u_owe (
    .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(wd_push), .d_i(g_wr ? {1'b0, g_lm1} : (owe_q - 5'd1)), .q_o(owe_q));

arv_ipdff #(.WIDTH(PID_W), .ARST_EN(ARST_EN)) u_own (
    .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(g_wr), .d_i(gpid), .q_o(own_q));

arv_ipdff #(.WIDTH(PID_W), .ARST_EN(ARST_EN)) u_rr (
    .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(rq_push), .d_i(gpid), .q_o(rr_q));

assign req_ready_o = grant;

// req_len_i[4] only distinguishes 16 from 0, which both mean 16 words
reg            [NP-1:0] len_hi;
integer                 li;
always @(*) for (li = 0; li < NP; li = li + 1) len_hi[li] = req_len_i[li*5 + 4];
wire                    len_hi_unused = |len_hi;
assign wready_o    = w_sel & {NP{~wdf_full}};


//=============================================================================
// 3)  CLOCK-DOMAIN FIFOS
//=============================================================================

wire                    rq_valid;
wire                    rq_qvalid;                  // a request waits in the FIFO
wire         [RQ_W-1:0] rq_dout;
wire         [SP_W-1:0] rq_sp;                      // rq_dout's address split
wire        [GEO_W-1:0] eng_geo;                    // the engine's address split selects
wire                    rq_pop;
wire                    wd_valid;
wire             [35:0] wd_dout;
wire                    wd_pop;
wire                    rd_push;
wire       [PID_W+32:0] rd_din;
wire       [RD_FIFO_AW:0] rd_wr_rptr;
wire                    rd_valid;
wire       [PID_W+32:0] rd_dout;
wire  [(1<<PID_W)-1:0] rd_pv;                       // the engine's push, per port identifier
wire  [(1<<PID_W)-1:0] rd_pl;
wire  [1:0]             rq_rptr_unused;
wire  [2:0]             wd_rptr_unused;

wire                    eng_idle;                   // the engine takes a request at once

// the engine's address split (arv_sdram_engine: split), with its geometry selects
function [SP_W-1:0] split;
    input    [AW-1:0] a;
    input [GEO_W-1:0] g;
    reg   [ROW_W-1:0] row;
    reg      [BW-1:0] bk;
    reg      [NB-1:0] bsel;
    integer           i;
    integer           j;
    begin
        row = {ROW_W{1'b0}};
        bk  = {BW{1'b0}};
        for (i = 0; i < ROW_W; i = i + 1)
            for (j = 0; j < RS_N; j = j + 1)
                row[i] = row[i] | (g[j] & a[i+j+1]);
        for (i = 0; i < BW; i = i + 1)
            for (j = 0; j < BS_N; j = j + 1)
                bk[i] = bk[i] | (g[RS_N+j] & a[BS_LO+i+j]);
        row = row & g[RS_N+BS_N +: ROW_W];
        if (CSB != 0) bk[BW-1] = bk[BW-1] & g[GEO_W-1];
        for (i = 0; i < NB; i = i + 1)
            bsel[i] = (bk == i[BW-1:0]);
        split = {bsel, row};
    end
endfunction

// CLK_RATIO = 1: a request granted while the engine is idle and nothing is queued goes
// straight into the engine's current-request register; otherwise through the FIFO, in order
generate
if (CLK_RATIO == 1) begin : g_rq_direct
    wire              rq_q_valid;
    wire   [RQ_W-1:0] rq_q_dout;
    wire              direct = eng_idle & ~rq_q_valid;
    arv_sdram_fifo #(.AW(1), .W(RQ_W), .ASYNC_RST_EN(ASYNC_RST_EN)) u_rq_fifo (
        .wclk_i(hclk_i), .wrst_n_i(hrst_n_i), .push_i(rq_push & ~direct),
        .din_i({gpid, g_wr, g_wrap, g_lm1, g_addr}), .full_o(rqf_full), .wr_rptr_o(rq_rptr_unused),
        .rclk_i(clk_mem_i), .rrst_n_i(mrst_n_i), .pop_i(rq_pop & rq_q_valid), .valid_o(rq_q_valid), .dout_o(rq_q_dout));
    assign rq_valid = rq_q_valid | (rq_push & direct);
    assign rq_qvalid = rq_q_valid;
    assign rq_dout  = rq_q_valid ? rq_q_dout : {gpid, g_wr, g_wrap, g_lm1, g_addr};
    // the direct request split per port, in parallel with the arbitration
    reg    [SP_W-1:0] g_sp;
    integer           si;
    always @(*) begin
        g_sp = {SP_W{1'b0}};
        for (si = 0; si < NP; si = si + 1)
            g_sp = g_sp | ({SP_W{grant[si]}} & split(req_addr_i[si*AW +: AW], eng_geo));
    end
    assign rq_sp    = rq_q_valid ? split(rq_q_dout[AW-1:0], eng_geo) : g_sp;
end else begin : g_rq_fifo
    arv_sdram_fifo #(.AW(1), .W(RQ_W), .ASYNC_RST_EN(ASYNC_RST_EN)) u_rq_fifo (
        .wclk_i(hclk_i), .wrst_n_i(hrst_n_i), .push_i(rq_push),
        .din_i({gpid, g_wr, g_wrap, g_lm1, g_addr}), .full_o(rqf_full), .wr_rptr_o(rq_rptr_unused),
        .rclk_i(clk_mem_i), .rrst_n_i(mrst_n_i), .pop_i(rq_pop), .valid_o(rq_valid), .dout_o(rq_dout));
    assign rq_qvalid = rq_valid;
    assign rq_sp     = split(rq_dout[AW-1:0], eng_geo);
    wire   idle_unused = eng_idle;
end
endgenerate
wire                    geo_cs_unused = eng_geo[GEO_W-1];   // read by split only with two chips

arv_sdram_fifo #(.AW(2), .W(36), .ASYNC_RST_EN(ASYNC_RST_EN)) u_wd_fifo (
    .wclk_i(hclk_i), .wrst_n_i(hrst_n_i), .push_i(wd_push),
    .din_i({w_strb, w_data}), .full_o(wdf_full), .wr_rptr_o(wd_rptr_unused),
    .rclk_i(clk_mem_i), .rrst_n_i(mrst_n_i), .pop_i(wd_pop), .valid_o(wd_valid), .dout_o(wd_dout));

// CLK_RATIO = 1: one clock, the consumer always ready: the read FIFO would only
// add latency. The return register takes the engine's word directly; the read
// credits count the words pushed (none waits).
generate
if (CLK_RATIO == 1) begin : g_rd_direct
    arv_ipdff #(.WIDTH(RD_FIFO_AW+1), .ARST_EN(ARST_EN)) u_rd_cnt (
        .clk_i(clk_mem_i), .rst_n_i(mrst_n_i), .en_i(rd_push), .d_i(rd_wr_rptr + {{RD_FIFO_AW{1'b0}}, 1'b1}), .q_o(rd_wr_rptr));
    assign rd_valid = rd_push;
    assign rd_dout  = rd_din;
end else begin : g_rd_fifo
    wire rd_full_unused;
    arv_sdram_fifo #(.AW(RD_FIFO_AW), .W(PID_W+33), .ASYNC_RST_EN(ASYNC_RST_EN)) u_rd_fifo (
        .wclk_i(clk_mem_i), .wrst_n_i(mrst_n_i), .push_i(rd_push),
        .din_i(rd_din), .full_o(rd_full_unused), .wr_rptr_o(rd_wr_rptr),
        .rclk_i(hclk_i), .rrst_n_i(hrst_n_i), .pop_i(rd_valid), .valid_o(rd_valid), .dout_o(rd_dout));
end
endgenerate


//=============================================================================
// 4)  READ RETURN (system clock domain)
//=============================================================================

wire  [(1<<PID_W)-1:0] ro_pv;                       // read word, per port identifier
wire  [(1<<PID_W)-1:0] ro_pl;                       // read word with last, per port identifier
wire             [31:0] ro_data_q;

// CLK_RATIO = 1: the word leaves from the engine's capture and push flops (the consumer registers
// it); otherwise from a return register after the FIFO
genvar gq;
generate
if (CLK_RATIO == 1) begin : g_ro_direct
    assign ro_pv     = rd_pv;
    assign ro_pl     = rd_pl;
    assign ro_data_q = rd_dout[31:0];
    wire   ro_unused = rd_valid | (|rd_dout[PID_W+32:32]);
end else begin : g_ro_reg
    wire              ro_v_q;
    wire  [PID_W-1:0] ro_pid_q;
    wire              ro_last_q;
    arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_ro_v (
        .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(rd_valid), .q_o(ro_v_q));
    arv_ipdff #(.WIDTH(PID_W+33), .ARST_EN(ARST_EN)) u_ro (
        .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(rd_valid), .d_i(rd_dout), .q_o({ro_pid_q, ro_last_q, ro_data_q}));
    for (gq = 0; gq < (1 << PID_W); gq = gq + 1) begin : g_rdec
        assign ro_pv[gq] = ro_v_q & (ro_pid_q == gq[PID_W-1:0]);
        assign ro_pl[gq] = ro_v_q & ro_last_q & (ro_pid_q == gq[PID_W-1:0]);
    end
    wire   ro_unused = (|rd_pv) | (|rd_pl);
end
endgenerate

genvar gp;
generate
    for (gp = 0; gp < NP; gp = gp + 1) begin : g_rport
        assign rvalid_o[gp]           = ro_pv[gp];
        assign rlast_o[gp]            = ro_pl[gp];
        assign rdata_o[gp*32 +: 32]   = ro_data_q;
        assign rerr_o[gp]             = 1'b0;
    end
endgenerate
wire                    ro_pv_unused = (|ro_pv) | (|ro_pl);


//=============================================================================
// 5)  CONFIGURATION REGISTERS (system clock domain, power-on reset)
//=============================================================================

// (the engine copies cfg while it waits to initialise: the values are static whenever it
// runs; the clocks are synchronous, every crossing path flop to flop)
wire                    cfg_en;
wire                    cfg_rein;
wire                    cfg_rein_ack;
wire     [90+ROW_W-1:0] cfg;
wire                [3:0] trunc_v;                // one bit per port identifier
wire       [NR_PORTS-1:0] trunc_m;                // the hints in a memory-clock flop
arv_ipdff #(.WIDTH(NR_PORTS), .ARST_EN(ARST_EN)) u_trunc (
    .clk_i(clk_mem_i), .rst_n_i(mrst_n_i), .en_i(1'b1), .d_i(rtrunc_i), .q_o(trunc_m));
genvar gt;
generate
for (gt = 0; gt < 4; gt = gt + 1) begin : g_trunc
    if (gt < NR_PORTS) begin : g_port
        assign trunc_v[gt] = trunc_m[gt];
    end else begin : g_none
        assign trunc_v[gt] = 1'b0;
    end
end
endgenerate

arv_sdram_regs #(
    .NR_CS        (NR_CS),
    .ROW_W        (ROW_W),
    .COL_W        (COL_W),
    .T_CL         (T_CL),
    .T_RCD        (T_RCD),
    .T_RP         (T_RP),
    .T_RC         (T_RC),
    .T_RAS        (T_RAS),
    .T_RRD        (T_RRD),
    .T_WR         (T_WR),
    .T_RFC        (T_RFC),
    .T_MRD        (T_MRD),
    .T_RDWR       (T_RDWR),
    .T_REFI       (T_REFI),
    .INIT_WAIT    (INIT_WAIT),
    .RD_LAT       (RD_LAT),
    .EMRS_EN      (EMRS_EN),
    .EMRS_VAL     (EMRS_VAL),
    .RANK_SEQ     (RANK_SEQ),
    .AUTO_INIT    (AUTO_INIT),
    .ASYNC_RST_EN (ASYNC_RST_EN)
) u_regs (
    .clk_i         (hclk_i),
    .rst_n_i       (hrst_n_i),
    .psel_i        (psel_i),
    .penable_i     (penable_i),
    .paddr_i       (paddr_i),
    .pwrite_i      (pwrite_i),
    .pwdata_i      (pwdata_i),
    .pstrb_i       (pstrb_i),
    .pprot_i       (pprot_i),
    .pready_o      (pready_o),
    .prdata_o      (prdata_o),
    .pslverr_o     (pslverr_o),
    .init_done_i   (init_done_o),
    .reinit_ack_i  (cfg_rein_ack),
    .en_o          (cfg_en),
    .reinit_o      (cfg_rein),
    .cfg_o         (cfg)
);


//=============================================================================
// 6)  COMMAND ENGINE (memory clock domain)
//=============================================================================

arv_sdram_engine #(
    .NR_CS        (NR_CS),
    .ROW_W        (ROW_W),
    .COL_W        (COL_W),
    .PID_W        (PID_W),
    .RD_AW        (RD_FIFO_AW),
    .T_CL         (T_CL),
    .T_RCD        (T_RCD),
    .T_RP         (T_RP),
    .T_RC         (T_RC),
    .T_RAS        (T_RAS),
    .T_RRD        (T_RRD),
    .T_WR         (T_WR),
    .T_RFC        (T_RFC),
    .T_MRD        (T_MRD),
    .T_RDWR       (T_RDWR),
    .T_REFI       (T_REFI),
    .INIT_WAIT    (INIT_WAIT),
    .RD_LAT       (RD_LAT),
    .EMRS_EN      (EMRS_EN),
    .INIT_REF_N   (INIT_REF_N),
    .RANK_SEQ     (RANK_SEQ),
    .EMRS_VAL     (EMRS_VAL),
    .ASYNC_RST_EN (ASYNC_RST_EN)
) u_engine (
    .clk_i         (clk_mem_i),
    .rst_n_i       (mrst_n_i),
    .init_done_o   (init_done_o),
    .req_valid_i   (rq_valid),
    .req_qvalid_i  (rq_qvalid),
    .req_i         (rq_dout),
    .req_sp_i      (rq_sp),
    .req_pop_o     (rq_pop),
    .idle_o        (eng_idle),
    .wd_valid_i    (wd_valid),
    .wd_i          (wd_dout),
    .wd_pop_o      (wd_pop),
    .rd_push_o     (rd_push),
    .rd_o          (rd_din),
    .rd_pv_o       (rd_pv),
    .rd_pl_o       (rd_pl),
    .rd_rptr_i     (rd_wr_rptr),
    .cfg_en_i      (cfg_en),
    .cfg_reinit_i  (cfg_rein),
    .cfg_reinit_o  (cfg_rein_ack),
    .cfg_i         (cfg),
    .rtrunc_i      (trunc_v),
    .geo_o         (eng_geo),
    .sdram_cke_o   (sdram_cke_o),
    .sdram_cs_n_o  (sdram_cs_n_o),
    .sdram_ras_n_o (sdram_ras_n_o),
    .sdram_cas_n_o (sdram_cas_n_o),
    .sdram_we_n_o  (sdram_we_n_o),
    .sdram_ba_o    (sdram_ba_o),
    .sdram_a_o     (sdram_a_o),
    .sdram_dqm_o   (sdram_dqm_o),
    .sdram_dq_o    (sdram_dq_o),
    .sdram_dq_oe_o (sdram_dq_oe_o),
    .sdram_dq_i    (sdram_dq_i)
);

endmodule // arv_sdram_controller

`default_nettype wire
