//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_sdram_regs
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_sdram_regs.v
// Module Description : APB4 completer of arv_sdram_controller: the device
//                      timings, the read capture latency, the mode values
//                      and the geometry, reset to the build parameters, and
//                      the start / re-initialisation control.
//                        + 0x00 CTRL    [0] EN (write 1: start; 0 ignored
//                          once set; reset AUTO_INIT), [1] REINIT (write 1:
//                          drain, then initialise again; reads 0)
//                        + 0x04 STATUS  [0] INIT_DONE, [1] BUSY
//                        + 0x08 GEOM    [3:0] column bits, [11:8] row bits,
//                          [16] two chips, [17] RANK_SEQ
//                        + 0x0C TIM0    [3:0] CL, [8:4] RCD, [13:9] RP,
//                          [18:14] RC, [23:19] RAS, [28:24] RRD
//                        + 0x10 TIM1    [4:0] WR, [9:5] RFC, [14:10] MRD,
//                          [19:15] RDWR, [23:20] RD_LAT
//                        + 0x14 TIM2    [11:0] REFI, [31:16] power-up wait
//                        + 0x18 EMRS    [ROW_W-1:0] value, [31] enable
//                        + a value out of range is written clamped (WARL);
//                          the engine takes the values when it initialises
//                        + writes need a privileged access (PPROT[0]) and a
//                          whole word (PSTRB 0xF), else PSLVERR, ignored;
//                          unmapped offsets read 0; zero wait states
//                        + every register on the power-on reset
//----------------------------------------------------------------------------
`default_nettype none
module  arv_sdram_regs #(
    parameter                 NR_CS        = 1,
    parameter                 ROW_W        = 13,
    parameter                 COL_W        = 10,
    parameter                 T_CL         = 3,
    parameter                 T_RCD        = 3,
    parameter                 T_RP         = 3,
    parameter                 T_RC         = 7,
    parameter                 T_RAS        = 5,
    parameter                 T_RRD        = 2,
    parameter                 T_WR         = 2,
    parameter                 T_RFC        = 9,
    parameter                 T_MRD        = 2,
    parameter                 T_RDWR       = 6,
    parameter                 T_REFI       = 793,
    parameter                 INIT_WAIT    = 20313,
    parameter                 RD_LAT       = 4,
    parameter                 EMRS_EN      = 1,
    parameter     [ROW_W-1:0] EMRS_VAL     = {ROW_W{1'b0}},
    parameter                 RANK_SEQ     = 0,
    parameter                 AUTO_INIT    = 1,
    parameter                 ASYNC_RST_EN = 1
) (
    input  wire                 clk_i,                  // system clock (PCLK is HCLK)
    input  wire                 rst_n_i,                // power-on reset

    input  wire                 psel_i,
    input  wire                 penable_i,
    input  wire           [7:0] paddr_i,
    input  wire                 pwrite_i,
    input  wire          [31:0] pwdata_i,
    input  wire           [3:0] pstrb_i,
    input  wire           [2:0] pprot_i,
    output wire                 pready_o,
    output wire          [31:0] prdata_o,
    output wire                 pslverr_o,

    input  wire                 init_done_i,            // the engine is in run mode
    input  wire                 reinit_ack_i,           // the engine's copy of the re-initialisation toggle
    output wire                 en_o,                   // start
    output wire                 reinit_o,               // re-initialisation toggle
    output wire  [90+ROW_W-1:0] cfg_o                   // the engine's configuration (its layout)
);

localparam              ARST_EN = (ASYNC_RST_EN != 0);
localparam       [31:0] P_CL = T_CL, P_RCD = T_RCD, P_RP = T_RP, P_RC = T_RC, P_RAS = T_RAS, P_RRD = T_RRD,
                        P_WR = T_WR, P_RFC = T_RFC, P_MRD = T_MRD, P_RDWR = T_RDWR, P_REFI = T_REFI,
                        P_IW = INIT_WAIT, P_RDL = RD_LAT, P_COLB = COL_W, P_ROWB = ROW_W, P_AI = AUTO_INIT,
                        P_EE = EMRS_EN;
localparam              TWO = (NR_CS > 1);

// the access (setup phase decoded, the write taken in the access phase)
wire        acc     = psel_i & penable_i;
wire        priv_ok = pprot_i[0] & (pstrb_i == 4'hF);
wire        wr_go   = acc & pwrite_i & priv_ok;
wire  [5:0] wa      = paddr_i[7:2];
wire        s_ctrl  = (wa == 6'h00);
wire        s_stat  = (wa == 6'h01);
wire        s_geom  = (wa == 6'h02);
wire        s_tim0  = (wa == 6'h03);
wire        s_tim1  = (wa == 6'h04);
wire        s_tim2  = (wa == 6'h05);
wire        s_emrs  = (wa == 6'h06);

// WARL clamps
function [4:0] clamp_t;                             // 1..max
    input [4:0] v;
    input [4:0] mx;
    begin
        clamp_t = (v == 5'd0) ? 5'd1 : ((v > mx) ? mx : v);
    end
endfunction
function [3:0] clamp_r;                             // lo..hi
    input [3:0] v;
    input [3:0] lo;
    input [3:0] hi;
    begin
        clamp_r = (v < lo) ? lo : ((v > hi) ? hi : v);
    end
endfunction

wire [31:0] wd = pwdata_i;
localparam [3:0] COLB_MAX = P_COLB[3:0];
localparam [3:0] ROWB_MAX = P_ROWB[3:0];

// CTRL
wire        en_q;
wire        rein_q;
arv_ipdff #(.WIDTH(1), .RST_VAL(P_AI[0]), .ARST_EN(ARST_EN)) u_en (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_ctrl & wd[0]), .d_i(1'b1), .q_o(en_q));
// (a REINIT written while one is pending is the same request: ignored)
arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rein (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_ctrl & wd[1] & (rein_q == reinit_ack_i)), .d_i(~rein_q), .q_o(rein_q));

// GEOM
wire  [3:0] colb_q, rowb_q;
wire        cs2_q, rs_q;
arv_ipdff #(.WIDTH(10), .RST_VAL({P_COLB[3:0], P_ROWB[3:0], TWO ? 1'b1 : 1'b0, (TWO && (RANK_SEQ != 0)) ? 1'b1 : 1'b0}),
            .ARST_EN(ARST_EN)) u_geom (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_geom),
    .d_i({clamp_r(wd[3:0], 4'd2, COLB_MAX), clamp_r(wd[11:8], 4'd11, ROWB_MAX), wd[16] & TWO, wd[17] & TWO}),
    .q_o({colb_q, rowb_q, cs2_q, rs_q}));

// TIM0
wire  [1:0] cl_q;
wire  [4:0] rcd_q, rp_q, rc_q, ras_q, rrd_q;
arv_ipdff #(.WIDTH(27), .RST_VAL({P_CL[1:0], P_RCD[4:0], P_RP[4:0], P_RC[4:0], P_RAS[4:0], P_RRD[4:0]}),
            .ARST_EN(ARST_EN)) u_tim0 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_tim0),
    .d_i({(wd[3:0] <= 4'd2) ? 2'd2 : 2'd3, clamp_t(wd[8:4], 5'd31), clamp_t(wd[13:9], 5'd31), clamp_t(wd[18:14], 5'd31),
          clamp_t(wd[23:19], 5'd31), clamp_t(wd[28:24], 5'd31)}),
    .q_o({cl_q, rcd_q, rp_q, rc_q, ras_q, rrd_q}));

// TIM1
wire  [4:0] wr_q, rfc_q, mrd_q, rdwr_q;
wire  [3:0] rdl_q;
arv_ipdff #(.WIDTH(24), .RST_VAL({P_WR[4:0], P_RFC[4:0], P_MRD[4:0], P_RDWR[4:0], P_RDL[3:0]}),
            .ARST_EN(ARST_EN)) u_tim1 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_tim1),
    .d_i({clamp_t(wd[4:0], 5'd30), clamp_t(wd[9:5], 5'd31), clamp_t(wd[14:10], 5'd31), clamp_t(wd[19:15], 5'd31),
          clamp_r(wd[23:20], 4'd2, 4'd15)}),
    .q_o({wr_q, rfc_q, mrd_q, rdwr_q, rdl_q}));

// TIM2
wire [11:0] refi_q;
wire [15:0] iw_q;
arv_ipdff #(.WIDTH(28), .RST_VAL({P_REFI[11:0], P_IW[15:0]}), .ARST_EN(ARST_EN)) u_tim2 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_tim2),
    .d_i({(wd[11:0] < 12'd64) ? 12'd64 : wd[11:0], (wd[31:16] == 16'd0) ? 16'd1 : wd[31:16]}),
    .q_o({refi_q, iw_q}));

// EMRS
wire [ROW_W-1:0] ev_q;
wire             ee_q;
arv_ipdff #(.WIDTH(ROW_W+1), .RST_VAL({P_EE[0], EMRS_VAL}), .ARST_EN(ARST_EN)) u_emrs (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_emrs), .d_i({wd[31], wd[ROW_W-1:0]}), .q_o({ee_q, ev_q}));

// RDWR at least RD_LAT + 2: the WRITE's DQ enable loads after the read's last beat is captured
// (registered with the TIM1 write: no compare on the engine's copy path)
localparam [31:0] P_RDWRE = (T_RDWR < RD_LAT + 2) ? (RD_LAT + 2) : T_RDWR;
wire  [4:0] rdwr_w = clamp_t(wd[19:15], 5'd31);
wire  [4:0] rdl2_w = {1'b0, clamp_r(wd[23:20], 4'd2, 4'd15)} + 5'd2;
wire  [4:0] rdwr_e;
arv_ipdff #(.WIDTH(5), .RST_VAL(P_RDWRE[4:0]), .ARST_EN(ARST_EN)) u_rdwr_e (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_tim1), .d_i((rdwr_w < rdl2_w) ? rdl2_w : rdwr_w), .q_o(rdwr_e));

assign en_o     = en_q;
assign reinit_o = rein_q;
assign cfg_o    = {cl_q, rcd_q, rp_q, rc_q, ras_q, rrd_q, wr_q, rfc_q, mrd_q, rdwr_e, refi_q, iw_q, rdl_q, ee_q, ev_q,
                   colb_q, rowb_q, cs2_q, rs_q};

// read data
// (the engine's status through two system-clock flops: the crossing ends inside the controller; both
// bits move together, so BUSY has no gap)
wire  [1:0] st_s1, st_s2;
arv_ipdff #(.WIDTH(2), .ARST_EN(ARST_EN)) u_st_s1 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i({init_done_i, reinit_ack_i}), .q_o(st_s1));
arv_ipdff #(.WIDTH(2), .ARST_EN(ARST_EN)) u_st_s2 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(st_s1), .q_o(st_s2));
wire        done_s = st_s2[1];
wire        ack_s  = st_s2[0];
wire        busy = ~done_s | (rein_q != ack_s);
// (the offset selects are one-hot: one word address each)
wire [31:0] rd = ({32{s_ctrl}} & {31'h0, en_q})                                |
                 ({32{s_stat}} & {30'h0, busy, done_s})                        |
                 ({32{s_geom}} & {14'h0, rs_q, cs2_q, 4'h0, rowb_q, 4'h0, colb_q}) |
                 ({32{s_tim0}} & {3'h0, rrd_q, ras_q, rc_q, rp_q, rcd_q, 2'b00, cl_q}) |
                 ({32{s_tim1}} & {8'h0, rdl_q, rdwr_q, mrd_q, rfc_q, wr_q})    |
                 ({32{s_tim2}} & {iw_q, 4'h0, refi_q})                         |
                 ({32{s_emrs}} & {ee_q, {(31-ROW_W){1'b0}}, ev_q});

assign pready_o  = 1'b1;
assign prdata_o  = rd & {32{acc & ~pwrite_i}};
assign pslverr_o = acc & pwrite_i & ~priv_ok;

wire regs_unused = (|pprot_i[2:1]) | (|paddr_i[1:0]);

endmodule // arv_sdram_regs

`default_nettype wire
