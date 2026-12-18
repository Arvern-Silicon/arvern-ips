//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    tb_arv_sdram_controller
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : tb_arv_sdram_controller.v
// Module Description : Testbench for arv_sdram_controller.
//                        + clk_mem and hclk from one time base (both edges
//                          scheduled as blocking events, so flops of the two
//                          domains sample pre-edge values at an aligned edge)
//                        + pins delayed by TCO (I/O register to pin), the
//                          model clocked by DRAM_CLK = clk_mem + PH, read
//                          data back through TBRD of board delay
//                        + sdram_model per chip select (protocol / timing
//                          checker), the optional AHB-Lite port on the last
//                          request port (AHB_PORT)
//                        + per-port drivers (port_write / port_read) and a
//                          scoreboard: requests are checked against a shadow
//                          memory updated in acceptance order, which is the
//                          controller's ordering guarantee
//                      Build knobs (defines, see bin/sim_configs.py):
//                      CLK_RATIO, NR_PORTS, NR_CS, T_CL, RD_LAT, T_RDWR, T_REFI,
//                      MODEL_REFI, RD_FIFO_AW, T_RCD..T_MRD (DUT and model),
//                      MEM_ROWB (row bits stored by the model and shadow),
//                      PH, TCO, TBRD, TM, ASYNC_RST_EN, AHB_PORT,
//                      EXPECT_RD_FAIL, EXPECT_MODEL_FAIL;
//                      PROG_CFG: the DUT gets reset values unlike the device
//                      (software programs it, test prog_init), DUT_COL_W its
//                      column capacity, DEV_ROWB the device's row bits.
//                      The stimulus file is `included as stimulus.v.
//----------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_arv_sdram_controller;

`ifndef CLK_RATIO
 `define CLK_RATIO 3
`endif
`ifndef NR_PORTS
 `define NR_PORTS 2
`endif
`ifndef NR_CS
 `define NR_CS 1
`endif
`ifndef RD_LAT
 `define RD_LAT 4
`endif
`ifndef T_RDWR
 `define T_RDWR 6
`endif
`ifndef T_REFI
 `define T_REFI 793
`endif
`ifndef MODEL_REFI
 `define MODEL_REFI (`T_REFI + 40)
`endif
`ifndef RD_FIFO_AW
 `define RD_FIFO_AW 3
`endif
`ifndef T_RCD
 `define T_RCD 3
`endif
`ifndef T_RP
 `define T_RP 3
`endif
`ifndef T_RC
 `define T_RC 7
`endif
`ifndef T_RAS
 `define T_RAS 5
`endif
`ifndef T_RRD
 `define T_RRD 2
`endif
`ifndef T_WR
 `define T_WR 2
`endif
`ifndef T_RFC
 `define T_RFC 9
`endif
`ifndef T_MRD
 `define T_MRD 2
`endif
`ifndef RANK_SEQ
 `define RANK_SEQ 0
`endif
`ifndef AUTO_INIT
 `define AUTO_INIT 1
`endif
`ifndef EMRS_EN
 `define EMRS_EN 1
`endif
`ifndef T_CL
 `define T_CL 3
`endif
`ifndef PH
 `define PH 0.0
`endif
`ifndef TCO
 `define TCO 1.5
`endif
`ifndef TBRD
 `define TBRD 1.0
`endif
`ifndef TM
 `define TM 9.846
`endif
`ifndef ASYNC_RST_EN
 `define ASYNC_RST_EN 1
`endif
// device organisation and the model's read / input timing (ns); defaults: the
// DE25's IS42VM16320G (1.8 V)
`ifndef ROW_W
 `define ROW_W 13
`endif
`ifndef COL_W
 `define COL_W 10
`endif
`ifndef DUT_COL_W
 `define DUT_COL_W `COL_W
`endif
`ifndef DEV_ROWB
 `define DEV_ROWB `ROW_W
`endif
// the DUT's parameters (the registers' reset values): the device's, or under
// PROG_CFG values the device does not accept (software must program it)
`ifdef PROG_CFG
 `define D_T_RCD 3
 `define D_T_RP 3
 `define D_T_RC 7
 `define D_T_RAS 5
 `define D_T_RRD 2
 `define D_T_WR 2
 `define D_T_RFC 9
 `define D_T_MRD 2
 `define D_T_RDWR 8
 `define D_T_REFI 793
 `define D_RD_LAT (`RD_LAT + 2)
 `define D_INIT_W 20
`else
 `define D_T_RCD `T_RCD
 `define D_T_RP `T_RP
 `define D_T_RC `T_RC
 `define D_T_RAS `T_RAS
 `define D_T_RRD `T_RRD
 `define D_T_WR `T_WR
 `define D_T_RFC `T_RFC
 `define D_T_MRD `T_MRD
 `define D_T_RDWR `T_RDWR
 `define D_T_REFI `T_REFI
 `define D_RD_LAT `RD_LAT
 `define D_INIT_W INIT_W
`endif
`ifndef M_TAC
 `define M_TAC 6.0
`endif
`ifndef M_TOH
 `define M_TOH 2.5
`endif
`ifndef M_TLZ
 `define M_TLZ 1.0
`endif
`ifndef M_THZ
 `define M_THZ 5.5
`endif
`ifndef M_TIS
 `define M_TIS 1.5
`endif
`ifndef M_TIH
 `define M_TIH 0.8
`endif
`ifndef SEED
 `define SEED 1
`endif

localparam      R       = `CLK_RATIO;
localparam      NP      = `NR_PORTS;
localparam      NCS     = `NR_CS;
localparam      ROW_W   = `ROW_W;
localparam      COL_W   = `COL_W;
localparam      CSB     = (NCS > 1) ? 1 : 0;
localparam      DEV_ROWB = `DEV_ROWB;
localparam      DUT_COLW = `DUT_COL_W;
localparam      AW      = CSB + 2 + DEV_ROWB + COL_W - 1;       // the device's word address
localparam      DAW     = CSB + 2 + ROW_W + DUT_COLW - 1;       // the DUT's request address
localparam      INIT_W  = 100;
`ifndef MEM_ROWB
 `define MEM_ROWB 8
`endif
localparam      MROWB   = `MEM_ROWB;                // row bits the model and the shadow store
localparam      MEM_AW  = 2 + MROWB + COL_W;        // model halfwords per chip
localparam      SW      = CSB + 2 + MROWB + (COL_W - 1); // shadow word index bits
localparam real TM      = `TM;
localparam real PH      = `PH;
localparam real TCO     = `TCO;
localparam real TBRD    = `TBRD;

//-----------------------------------------------------------------------------
// Clocks and resets
//-----------------------------------------------------------------------------
reg             clk_mem;
reg             hclk;
initial begin clk_mem = 1'b0; hclk = 1'b0; end
always #(TM / 2.0)       clk_mem = ~clk_mem;
always #(TM * R / 2.0)   hclk    = ~hclk;

reg             por_n;
reg             hrst_n;
reg             mrst_n;
initial begin
    por_n = 1'b0;
    #(TM * R * 5.3) por_n = 1'b1;
end
always @(posedge hclk)    hrst_n <= por_n;
always @(posedge clk_mem) mrst_n <= por_n;
initial begin hrst_n = 1'b0; mrst_n = 1'b0; end

integer         hcyc;
initial hcyc = 0;
always @(posedge hclk) hcyc = hcyc + 1;

//-----------------------------------------------------------------------------
// DUT
//-----------------------------------------------------------------------------
reg      [NP-1:0] req_valid;
wire     [NP-1:0] req_ready;
reg   [NP*AW-1:0] req_addr;
reg    [NP*5-1:0] req_len;
reg      [NP-1:0] req_write;
reg      [NP-1:0] req_wrap;
reg      [NP-1:0] wvalid;
wire     [NP-1:0] wready;
reg   [NP*32-1:0] wdata;
reg    [NP*4-1:0] wstrb;
wire     [NP-1:0] rvalid;
wire  [NP*32-1:0] rdata;
wire     [NP-1:0] rlast;
wire     [NP-1:0] rerr;
reg      [NP-1:0] rtrunc;                       // truncate hints (the AHB port's, when present, stays low)
initial rtrunc = {NP{1'b0}};
wire              init_done;

wire              cke_o;
wire    [NCS-1:0] cs_n_o;
wire              ras_n_o, cas_n_o, we_n_o;
wire        [1:0] ba_o;
wire  [ROW_W-1:0] a_o;
wire        [1:0] dqm_o;
wire       [15:0] dq_o;
wire       [15:0] dq_oe_o;
wire       [15:0] dq_in;

initial begin
    req_valid = 0; req_addr = 0; req_len = 0; req_write = 0; req_wrap = 0;
    wvalid = 0; wdata = 0; wstrb = 0;
end


// what the controller sees: the bench drivers, or the AHB port on the last port
wire     [NP-1:0] sb_req_valid;
wire  [NP*AW-1:0] sb_req_addr;
wire   [NP*5-1:0] sb_req_len;
wire     [NP-1:0] sb_req_write;
wire     [NP-1:0] sb_req_wrap;
wire     [NP-1:0] sb_wvalid;
wire     [NP-1:0] dut_rtrunc;
wire  [NP*32-1:0] sb_wdata;
wire   [NP*4-1:0] sb_wstrb;

`ifdef AHB_PORT
reg               ahb_sel;
reg        [31:0] ahb_addr;
reg         [1:0] ahb_trans;
reg               ahb_write;
reg         [2:0] ahb_size;
reg        [31:0] ahb_wdata;
wire              ahb_readyout;
wire       [31:0] ahb_rdata;
wire              ahb_resp;
wire              ap_req_valid, ap_req_write, ap_req_wrap, ap_wvalid;
wire     [AW-1:0] ap_req_addr;
wire        [4:0] ap_req_len;
wire       [31:0] ap_wdata;
wire        [3:0] ap_wstrb;
reg               ahb_rst_n;                        // the AHB port's own reset (tests pulse it)
initial begin ahb_sel = 0; ahb_addr = 0; ahb_trans = 0; ahb_write = 0; ahb_size = 0; ahb_wdata = 0; ahb_rst_n = 1'b1; end

arv_sdram_ahb_port #(.AW(AW), .ASYNC_RST_EN(`ASYNC_RST_EN)) u_ahb_port (
    .hclk_i      (hclk),
    .hresetn_i   (hrst_n & ahb_rst_n),
    .porst_n_i   (hrst_n),
    .hsel_i      (ahb_sel),
    .haddr_i     (ahb_addr),
    .htrans_i    (ahb_trans),
    .hwrite_i    (ahb_write),
    .hsize_i     (ahb_size),
    .hwdata_i    (ahb_wdata),
    .hready_i    (ahb_readyout),
    .hreadyout_o (ahb_readyout),
    .hrdata_o    (ahb_rdata),
    .hresp_o     (ahb_resp),
    .req_valid_o (ap_req_valid),
    .req_ready_i (req_ready[NP-1]),
    .req_addr_o  (ap_req_addr),
    .req_len_o   (ap_req_len),
    .req_write_o (ap_req_write),
    .req_wrap_o  (ap_req_wrap),
    .wvalid_o    (ap_wvalid),
    .wready_i    (wready[NP-1]),
    .wdata_o     (ap_wdata),
    .wstrb_o     (ap_wstrb),
    .rvalid_i    (rvalid[NP-1]),
    .rdata_i     (rdata[(NP-1)*32 +: 32]),
    .rlast_i     (rlast[NP-1]),
    .rerr_i      (rerr[NP-1])
);

assign sb_req_valid = {ap_req_valid, req_valid[NP-2:0]};
assign dut_rtrunc   = {1'b0, rtrunc[NP-2:0]};
assign sb_req_addr  = {ap_req_addr,  req_addr[(NP-1)*AW-1:0]};
assign sb_req_len   = {ap_req_len,   req_len[(NP-1)*5-1:0]};
assign sb_req_write = {ap_req_write, req_write[NP-2:0]};
assign sb_req_wrap  = {ap_req_wrap,  req_wrap[NP-2:0]};
assign sb_wvalid    = {ap_wvalid,    wvalid[NP-2:0]};
assign sb_wdata     = {ap_wdata,     wdata[(NP-1)*32-1:0]};
assign sb_wstrb     = {ap_wstrb,     wstrb[(NP-1)*4-1:0]};
`else
assign sb_req_valid = req_valid;
assign dut_rtrunc   = rtrunc;
assign sb_req_addr  = req_addr;
assign sb_req_len   = req_len;
assign sb_req_write = req_write;
assign sb_req_wrap  = req_wrap;
assign sb_wvalid    = wvalid;
assign sb_wdata     = wdata;
assign sb_wstrb     = wstrb;
`endif

// APB master (the configuration registers): idle unless a test programs them
reg         apb_sel, apb_en, apb_wr;
reg   [7:0] apb_addr;
reg  [31:0] apb_wdata;
reg   [2:0] apb_prot;
reg   [3:0] apb_strb;
wire        apb_ready, apb_err;
wire [31:0] apb_rdata;
initial begin apb_sel = 1'b0; apb_en = 1'b0; apb_wr = 1'b0; apb_addr = 8'h0; apb_wdata = 32'h0; apb_prot = 3'b001; apb_strb = 4'hF; end

task apb_write;
    input  [7:0] a;
    input [31:0] d;
    begin
        @(posedge hclk); #1;
        apb_sel = 1'b1; apb_wr = 1'b1; apb_addr = a; apb_wdata = d;
        @(posedge hclk); #1;
        apb_en = 1'b1;
        @(posedge hclk); #1;
        apb_sel = 1'b0; apb_en = 1'b0; apb_wr = 1'b0;
    end
endtask

task apb_read;
    input   [7:0] a;
    output [31:0] d;
    begin
        @(posedge hclk); #1;
        apb_sel = 1'b1; apb_wr = 1'b0; apb_addr = a;
        @(posedge hclk); #1;
        apb_en = 1'b1;
        #1 d = apb_rdata;
        @(posedge hclk); #1;
        apb_sel = 1'b0; apb_en = 1'b0;
    end
endtask

// the device address, zero-extended to the DUT's capacity
wire [NP*DAW-1:0] dut_req_addr;
genvar gpa;
generate for (gpa = 0; gpa < NP; gpa = gpa + 1) begin : g_req_addr
    assign dut_req_addr[gpa*DAW +: DAW] = sb_req_addr[gpa*AW +: AW];
end endgenerate

arv_sdram_controller #(
    .NR_PORTS     (NP),
    .CLK_RATIO    (R),
    .NR_CS        (NCS),
    .ROW_W        (ROW_W),
    .COL_W        (DUT_COLW),
    .T_CL         (`T_CL),
    .T_RCD        (`D_T_RCD),
    .T_RP         (`D_T_RP),
    .T_RC         (`D_T_RC),
    .T_RAS        (`D_T_RAS),
    .T_RRD        (`D_T_RRD),
    .T_WR         (`D_T_WR),
    .T_RFC        (`D_T_RFC),
    .T_MRD        (`D_T_MRD),
    .T_RDWR       (`D_T_RDWR),
    .T_REFI       (`D_T_REFI),
    .INIT_WAIT    (`D_INIT_W),
    .RD_LAT       (`D_RD_LAT),
    .RD_FIFO_AW   (`RD_FIFO_AW),
    .EMRS_EN      (`EMRS_EN),
    .RANK_SEQ     (`RANK_SEQ),
    .AUTO_INIT    (`AUTO_INIT),
    .ASYNC_RST_EN (`ASYNC_RST_EN)
) dut (
    .hclk_i        (hclk),
    .hrst_n_i      (hrst_n),
    .clk_mem_i     (clk_mem),
    .mrst_n_i      (mrst_n),
    .init_done_o   (init_done),
    .req_valid_i   (sb_req_valid),
    .req_ready_o   (req_ready),
    .req_addr_i    (dut_req_addr),
    .req_len_i     (sb_req_len),
    .req_write_i   (sb_req_write),
    .req_wrap_i    (sb_req_wrap),
    .wvalid_i      (sb_wvalid),
    .wready_o      (wready),
    .wdata_i       (sb_wdata),
    .wstrb_i       (sb_wstrb),
    .rvalid_o      (rvalid),
    .rdata_o       (rdata),
    .rlast_o       (rlast),
    .rerr_o        (rerr),
    .rtrunc_i      (dut_rtrunc),
    .psel_i        (apb_sel),
    .penable_i     (apb_en),
    .paddr_i       (apb_addr),
    .pwrite_i      (apb_wr),
    .pwdata_i      (apb_wdata),
    .pstrb_i       (apb_strb),
    .pprot_i       (apb_prot),
    .pready_o      (apb_ready),
    .prdata_o      (apb_rdata),
    .pslverr_o     (apb_err),
    .sdram_cke_o   (cke_o),
    .sdram_cs_n_o  (cs_n_o),
    .sdram_ras_n_o (ras_n_o),
    .sdram_cas_n_o (cas_n_o),
    .sdram_we_n_o  (we_n_o),
    .sdram_ba_o    (ba_o),
    .sdram_a_o     (a_o),
    .sdram_dqm_o   (dqm_o),
    .sdram_dq_o    (dq_o),
    .sdram_dq_oe_o (dq_oe_o),
    .sdram_dq_i    (dq_in)
);

//-----------------------------------------------------------------------------
// Board: pin delays, DRAM_CLK phase, models
//-----------------------------------------------------------------------------
reg               dram_clk;
reg               p_cke;
reg     [NCS-1:0] p_cs_n;
reg               p_ras_n, p_cas_n, p_we_n;
reg         [1:0] p_ba;
reg   [ROW_W-1:0] p_a;
reg         [1:0] p_dqm;
reg        [15:0] p_dq_o;
reg        [15:0] p_dq_oe;
wire       [15:0] dq;
reg        [15:0] dq_in_r;

// transport delays (an inertial delay longer than a pulse would swallow it)
initial begin
    dram_clk = 1'b0; p_cke = 1'b0; p_cs_n = {NCS{1'b1}}; p_ras_n = 1'b1; p_cas_n = 1'b1; p_we_n = 1'b1;
    p_ba = 2'b00; p_a = {ROW_W{1'b0}}; p_dqm = 2'b00; p_dq_o = 16'h0; p_dq_oe = 16'h0; dq_in_r = 16'hzzzz;
end
initial begin #(PH); forever #(TM / 2.0) dram_clk = ~dram_clk; end   // clk_mem delayed by PH, from the same time base
always @(cke_o)   p_cke    <= #(TCO)  cke_o;
always @(cs_n_o)  p_cs_n   <= #(TCO)  cs_n_o;
always @(ras_n_o) p_ras_n  <= #(TCO)  ras_n_o;
always @(cas_n_o) p_cas_n  <= #(TCO)  cas_n_o;
always @(we_n_o)  p_we_n   <= #(TCO)  we_n_o;
always @(ba_o)    p_ba     <= #(TCO)  ba_o;
always @(a_o)     p_a      <= #(TCO)  a_o;
always @(dqm_o)   p_dqm    <= #(TCO)  dqm_o;
always @(dq_o)    p_dq_o   <= #(TCO)  dq_o;
always @(dq_oe_o) p_dq_oe  <= #(TCO)  dq_oe_o;
always @(dq)      dq_in_r  <= #(TBRD) dq;
genvar gdq;
generate for (gdq = 0; gdq < 16; gdq = gdq + 1) begin : g_dq_pin
    assign dq[gdq] = p_dq_oe[gdq] ? p_dq_o[gdq] : 1'bz;     // each pin its own output enable
end endgenerate
assign dq_in = dq_in_r;

genvar gc;
generate
    for (gc = 0; gc < NCS; gc = gc + 1) begin : g_chip
        sdram_model #(
            .ROW_W    (ROW_W),
            .COL_W    (COL_W),
            .MEM_AW   (MEM_AW),
            .T_RCD    (`T_RCD),
            .T_RP     (`T_RP),
            .T_RC     (`T_RC),
            .T_RAS    (`T_RAS),
            .T_RRD    (`T_RRD),
            .T_WR     (`T_WR),
            .T_RFC    (`T_RFC),
            .T_MRD    (`T_MRD),
            .INIT_MIN (INIT_W),
            .REFI_MAX (`MODEL_REFI),
            .TAC      (`M_TAC),
            .TOH      (`M_TOH),
            .TLZ      (`M_TLZ),
            .THZ      (`M_THZ),
            .TIS      (`M_TIS),
            .TIH      (`M_TIH)
        ) u_chip (
            .clk_i    (dram_clk),
            .cke_i    (p_cke),
`ifdef CS_DECODED
            // a decoded-chip-select module: one select line, the second chip on its inverse
            .cs_n_i   ((gc == 0) ? p_cs_n[0] : ~p_cs_n[0]),
`else
            .cs_n_i   (p_cs_n[gc]),
`endif
            .ras_n_i  (p_ras_n),
            .cas_n_i  (p_cas_n),
            .we_n_i   (p_we_n),
            .ba_i     (p_ba),
            .a_i      (p_a),
            .dqm_i    (p_dqm),
            .dq_io    (dq),
            .ctl_oe_i (p_dq_oe[0])
        );
    end
endgenerate

function integer model_errors;
    input dummy;
    integer k;
    begin
        model_errors = g_chip[0].u_chip.errors;
`ifdef NR_CS_2
        model_errors = model_errors + g_chip[1].u_chip.errors;
`endif
    end
endfunction

// READs held back by the read credit limit (memory cycles)
integer           n_credit_wait;
initial n_credit_wait = 0;
always @(posedge clk_mem)
    if (dut.u_engine.word_go & dut.u_engine.row_hit & ~dut.u_engine.cur_wr_q & ~dut.u_engine.rd_credit)
        n_credit_wait = n_credit_wait + 1;

//-----------------------------------------------------------------------------
// Scoreboard
//-----------------------------------------------------------------------------
reg        [31:0] shadow [0:(1<<SW)-1];
reg               known  [0:(1<<SW)-1];
integer           errors;
integer           n_rd_words;
integer           n_wr_words;
integer           si;
initial begin
    errors = 0; n_rd_words = 0; n_wr_words = 0;
    for (si = 0; si < (1 << SW); si = si + 1) known[si] = 1'b0;
end

// the 16 output enables are copies of one another
always @(posedge clk_mem)
    if (mrst_n && (dq_oe_o !== 16'h0000) && (dq_oe_o !== 16'hffff)) begin
        $display("ERROR @%0t: sdram_dq_oe_o bits differ (%h)", $realtime, dq_oe_o);
        errors = errors + 1;
    end

function [SW-1:0] sidx;
    input [AW-1:0] a;
    begin
        sidx = {a[AW-1 -: CSB+2], a[COL_W-1 +: MROWB], a[COL_W-2:0]};
    end
endfunction

function [AW-1:0] next_addr;
    input [AW-1:0] a;
    input          wrap;
    input [4:0]    len;
    reg   [3:0]    m;
    reg   [AW-1:0] inc;
    begin
        m   = len - 5'd1;
        inc = a + 1'b1;
        next_addr = wrap ? {a[AW-1:4], (a[3:0] & ~m) | (inc[3:0] & m)} : inc;
    end
endfunction

// expected read words per port
localparam        QD = 256;
reg        [31:0] exp_d [0:NP*QD-1];
reg               exp_k [0:NP*QD-1];
reg               exp_l [0:NP*QD-1];
integer           exp_wp [0:NP-1];
integer           exp_rp [0:NP-1];
integer           pi;
initial for (pi = 0; pi < NP; pi = pi + 1) begin exp_wp[pi] = 0; exp_rp[pi] = 0; end

// write in progress (one at a time: the arbiter accepts no request while data is owed)
integer           wr_port;
reg      [AW-1:0] wr_addr;
integer           wr_left;
reg               wr_wrap;
reg         [4:0] wr_len;
initial begin wr_port = -1; wr_left = 0; end

// request-to-last-word latency of the latest read per port (hclk cycles)
integer           rd_t0  [0:NP-1];
reg      [NP-1:0] tr_seen;                      // the port's hint seen during its read in progress
integer           n_trunc;                      // reads ended early by the hint
initial begin tr_seen = {NP{1'b0}}; n_trunc = 0; end
integer           rd_lat [0:NP-1];

reg      [AW-1:0] ma;
reg        [31:0] mw;
integer           mk, mp, ml;
always @(posedge hclk) if (hrst_n === 1'b1) begin
    for (mp = 0; mp < NP; mp = mp + 1) begin
        if (dut_rtrunc[mp] === 1'b1) tr_seen[mp] = 1'b1;
        // read data
        if (rvalid[mp]) begin
            if (exp_rp[mp] == exp_wp[mp]) begin
                errors = errors + 1;
                $display("ERROR port %0d: unexpected read word %h", mp, rdata[mp*32 +: 32]);
            end else begin
                mk = (mp * QD) + (exp_rp[mp] % QD);
                if (exp_k[mk] && (rdata[mp*32 +: 32] !== exp_d[mk])) begin
                    errors = errors + 1;
                    if (errors <= 20)
                        $display("ERROR port %0d @%0t: read %h, expected %h", mp, $realtime, rdata[mp*32 +: 32], exp_d[mk]);
                end
                if (rlast[mp] && !exp_l[mk] && tr_seen[mp]) begin
                    // truncated: the request's other words are not coming
                    n_trunc = n_trunc + 1;
                    while (!exp_l[(mp * QD) + (exp_rp[mp] % QD)]) exp_rp[mp] = exp_rp[mp] + 1;
                end else if (rlast[mp] !== exp_l[mk]) begin
                    errors = errors + 1;
                    $display("ERROR port %0d @%0t: rlast %b, expected %b", mp, $realtime, rlast[mp], exp_l[mk]);
                end
                if (rlast[mp]) begin rd_lat[mp] = hcyc - rd_t0[mp]; tr_seen[mp] = 1'b0; end
                n_rd_words = n_rd_words + 1;
                exp_rp[mp] = exp_rp[mp] + 1;
            end
        end
        if (rerr[mp]) begin
            errors = errors + 1;
            $display("ERROR port %0d: rerr", mp);
        end
        // request accepted
        if (sb_req_valid[mp] && req_ready[mp]) begin
            ma = sb_req_addr[mp*AW +: AW];
            if (sb_req_write[mp]) begin
                if (wr_left != 0) begin
                    errors = errors + 1;
                    $display("ERROR: write request accepted while write data is owed");
                end
                wr_port = mp; wr_addr = ma; wr_left = (sb_req_len[mp*5 +: 5] == 0) ? 16 : sb_req_len[mp*5 +: 5];
                wr_wrap = sb_req_wrap[mp]; wr_len = sb_req_len[mp*5 +: 5];
            end else begin
                ml = (sb_req_len[mp*5 +: 5] == 0) ? 16 : sb_req_len[mp*5 +: 5];
                rd_t0[mp] = hcyc;
                for (mk = 0; mk < ml; mk = mk + 1) begin
                    exp_d[(mp * QD) + (exp_wp[mp] % QD)] = shadow[sidx(ma)];
                    exp_k[(mp * QD) + (exp_wp[mp] % QD)] = known[sidx(ma)];
                    exp_l[(mp * QD) + (exp_wp[mp] % QD)] = (mk == ml - 1);
                    exp_wp[mp] = exp_wp[mp] + 1;
                    ma = next_addr(ma, sb_req_wrap[mp], sb_req_len[mp*5 +: 5]);
                end
            end
        end
    end
    // write data accepted (after the request of the same cycle)
    for (mp = 0; mp < NP; mp = mp + 1) begin
        if (sb_wvalid[mp] && wready[mp]) begin
            if (mp != wr_port || wr_left == 0) begin
                errors = errors + 1;
                $display("ERROR port %0d: write word accepted without a write request", mp);
            end else begin
                mw = known[sidx(wr_addr)] ? shadow[sidx(wr_addr)] : 32'h0;
                for (mk = 0; mk < 4; mk = mk + 1)
                    if (sb_wstrb[mp*4 + mk]) mw[mk*8 +: 8] = sb_wdata[mp*32 + mk*8 +: 8];
                if (known[sidx(wr_addr)] || (sb_wstrb[mp*4 +: 4] == 4'hf)) begin
                    shadow[sidx(wr_addr)] = mw;
                    known[sidx(wr_addr)]  = 1'b1;
                end
                wr_addr = next_addr(wr_addr, wr_wrap, wr_len);
                wr_left = wr_left - 1;
                n_wr_words = n_wr_words + 1;
            end
        end
    end
end

//-----------------------------------------------------------------------------
// Port drivers
//-----------------------------------------------------------------------------
integer           seed;
initial seed = `SEED;
reg               stall_en;                         // random gaps in the write data stream
reg               hold_w;                           // no new write word is presented while set
initial begin stall_en = 1'b0; hold_w = 1'b0; end

function [AW-1:0] mk_addr;                          // {cs, bank, row (0..255), column word}
    input [0:0]  cs;
    input [1:0]  bank;
    input [7:0]  row;
    input [8:0]  colw;
    begin
        mk_addr = {{(DEV_ROWB-8){1'b0}}, row, colw};
        mk_addr[AW-CSB-1 -: 2] = bank;
        if (CSB) mk_addr[AW-1] = cs;
    end
endfunction

task automatic port_write;
    input integer  p;
    input [AW-1:0] addr;
    input integer  len;
    input          wrap;
    input [31:0]   d0;                              // word k = d0 + k * 32'h01010101
    input [3:0]    strb;
    integer        k;
    integer        r;
    reg            rq, wq;
    begin
        while ((por_n !== 1'b1) || (hrst_n !== 1'b1) || (init_done !== 1'b1)) @(posedge hclk);
        @(posedge hclk); #1;
        req_valid[p] = 1'b1; req_write[p] = 1'b1; req_wrap[p] = wrap;
        req_addr[p*AW +: AW] = addr; req_len[p*5 +: 5] = ((len == 16) && seed[0]) ? 5'd0 : len[4:0];
        k = 0;
        wvalid[p] = 1'b1; wdata[p*32 +: 32] = d0; wstrb[p*4 +: 4] = strb;
        while ((k < len || req_valid[p]) && (por_n === 1'b1)) begin
            @(posedge hclk);
            rq = req_valid[p] & req_ready[p];
            wq = wvalid[p] & wready[p];
            #1;
            if (rq) req_valid[p] = 1'b0;
            if (wq) k = k + 1;
            if (k < len) begin
                if (wq || !wvalid[p]) begin             // a presented word is held until taken
                    r = $random(seed);
                    wvalid[p] = !hold_w && (!stall_en || (r[2:0] != 3'd0));
                    wdata[p*32 +: 32] = d0 + k * 32'h01010101;
                end
            end else
                wvalid[p] = 1'b0;
        end
        req_valid[p] = 1'b0;
        wvalid[p] = 1'b0;
    end
endtask

task automatic port_read;
    input integer  p;
    input [AW-1:0] addr;
    input integer  len;
    input          wrap;
    begin
        while ((por_n !== 1'b1) || (hrst_n !== 1'b1) || (init_done !== 1'b1)) @(posedge hclk);
        @(posedge hclk); #1;
        req_valid[p] = 1'b1; req_write[p] = 1'b0; req_wrap[p] = wrap;
        req_addr[p*AW +: AW] = addr; req_len[p*5 +: 5] = ((len == 16) && seed[1]) ? 5'd0 : len[4:0];
        @(posedge hclk);
        while (!req_ready[p] && (por_n === 1'b1)) @(posedge hclk);
        #1 req_valid[p] = 1'b0;
    end
endtask

task automatic wait_reads;                          // until every expected word has arrived
    integer p;
    integer busy;
    integer t;
    begin
        t = 0;
        busy = 1;
        while (busy && t < 100000) begin
            @(posedge hclk);
            busy = 0;
            for (p = 0; p < NP; p = p + 1) if (exp_rp[p] != exp_wp[p]) busy = 1;
            t = t + 1;
        end
        if (busy) begin
            errors = errors + 1;
            $display("ERROR: read data missing");
        end
    end
endtask

// power-on reset pulse in operation: words in flight are lost, the shadow
// forgets everything (writes still in the FIFOs never reach the device)
task automatic por_pulse;
    input integer cycles;
    integer p, k;
    begin
        @(posedge hclk); #2;
        por_n = 1'b0;
        req_valid = {NP{1'b0}}; wvalid = {NP{1'b0}};
        repeat (cycles) @(posedge hclk);
        for (p = 0; p < NP; p = p + 1) exp_rp[p] = exp_wp[p];
        wr_left = 0; wr_port = -1;
        for (k = 0; k < (1 << SW); k = k + 1) known[k] = 1'b0;
        #2 por_n = 1'b1;
    end
endtask

task wait_init;
    begin
        while ((hrst_n !== 1'b1) || (mrst_n !== 1'b1)) @(posedge hclk);
        while (init_done !== 1'b1) @(posedge hclk);
        repeat (2) @(posedge hclk);
    end
endtask

// random traffic on one port: n requests in a window of rows / banks
task automatic port_random;
    input integer p;
    input integer n;
    integer       k, r, len, wrap, lg;
    reg  [AW-1:0] a;
    begin
        for (k = 0; k < n; k = k + 1) begin
            r    = $random(seed);
            lg   = r[1:0];                          // wrap lengths 2..16
            wrap = r[2];
            len  = wrap ? (2 << lg) : (1 + r[7:4]);
            a    = mk_addr(r[8], r[10:9], {5'd0, r[13:11]}, {r[20:16], 4'd0} | r[24:21]);
            if (r[27:25] < 3)
                port_write(p, a, len, wrap, $random(seed), (r[28] ? 4'hf : ((r[31:29] == 3'd0) ? 4'h8 : {1'b0, r[31:29]})));
            else
                port_read(p, a, len, wrap);
        end
    end
endtask

//-----------------------------------------------------------------------------
// Stimulus, end of test
//-----------------------------------------------------------------------------
reg               stimulus_done;
initial stimulus_done = 1'b0;

`include "stimulus.v"

initial begin
`ifndef NODUMP
    $dumpfile("tb_arv_sdram_controller.vcd");
    $dumpvars(0, tb_arv_sdram_controller);
`endif
    @(posedge stimulus_done);
    repeat (20) @(posedge hclk);
    $display("");
    $display(" reads %0d words, writes %0d words, model errors %0d, bench errors %0d, credit waits %0d",
             n_rd_words, n_wr_words, model_errors(0), errors, n_credit_wait);
`ifdef EXPECT_RD_FAIL
    if (errors != 0 && model_errors(0) == 0) begin
        $display(" ===============================================");
        $display("|  SIMULATION PASSED (read capture failed, as   |");
        $display("|  expected for this RD_LAT / phase pair)       |");
        $display(" ===============================================");
    end else begin
        $display(" ===============================================");
        $display("|               SIMULATION FAILED               |");
        $display("|  (a wrong capture point was not detected)     |");
        $display(" ===============================================");
    end
`elsif EXPECT_MODEL_FAIL
    if (model_errors(0) != 0) begin
        $display(" ===============================================");
        $display("|  SIMULATION PASSED (the model flagged the     |");
        $display("|  protocol violation, as expected)             |");
        $display(" ===============================================");
    end else begin
        $display(" ===============================================");
        $display("|               SIMULATION FAILED               |");
        $display("|  (a protocol violation was not detected)      |");
        $display(" ===============================================");
    end
`else
    if (errors == 0 && model_errors(0) == 0) begin
        $display(" ===============================================");
        $display("|               SIMULATION PASSED               |");
        $display(" ===============================================");
    end else begin
        $display(" ===============================================");
        $display("|               SIMULATION FAILED               |");
        $display(" ===============================================");
    end
`endif
    $finish;
end

initial begin
    #(TM * R * 2000000.0);
    $display("TIMEOUT");
    $display("|               SIMULATION FAILED               |");
    $finish;
end

endmodule
