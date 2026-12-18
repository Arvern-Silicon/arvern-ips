//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_sdram_engine
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_sdram_engine.v
// Module Description : SDR SDRAM command engine, memory clock domain.
//                        + hardware initialisation: INIT_WAIT cycles of NOP
//                          with CKE and DQM high, PRECHARGE ALL, INIT_REF_N
//                          AUTO REFRESH, MODE REGISTER (burst length 2,
//                          sequential, CL), optionally EXTENDED MODE
//                          REGISTER (mobile SDR); a re-initialisation first
//                          closes every row and refreshes through its wait
//                        + one 32-bit word per READ / WRITE command (two
//                          16-bit beats), so any length and order (wrapping
//                          or incrementing) is a sequence of commands and no
//                          burst is ever terminated
//                        + open-row policy, one open row per bank; a word
//                          to another row precharges and activates
//                        + per-bank tRCD / tRAS / tRC / tRP / tWR and
//                          read-to-precharge counters, global tRRD, tRFC,
//                          tMRD, column spacing and read-to-write turnaround
//                        + AUTO REFRESH every T_REFI cycles, taken at the
//                          next word boundary (PRECHARGE ALL first)
//                        + read credits: a READ is issued only while the read
//                          FIFO has room for it and every word in flight
//                      Address of a word: {cs, bank, row, column[COL_W-1:1]}.
//                      Every output to the pins is a flop (I/O register);
//                      dq_i is captured in a flop, RD_LAT cycles after the
//                      READ command register loads.
//----------------------------------------------------------------------------
`default_nettype none

module  arv_sdram_engine #(
    parameter               NR_CS        = 1,       // chip selects (1 or 2)
    parameter               ROW_W        = 13,      // row address bits
    parameter               COL_W        = 10,      // column address bits (16-bit columns, 2..10)
    parameter               PID_W        = 1,       // port identifier width
    parameter               RD_AW        = 3,       // read FIFO depth = 1 << RD_AW words
    parameter               T_CL         = 3,       // CAS latency (2 or 3)
    parameter               T_RCD        = 3,       // ACTIVE to READ/WRITE
    parameter               T_RP         = 3,       // PRECHARGE to ACTIVE / REFRESH
    parameter               T_RC         = 7,       // ACTIVE to ACTIVE, same bank
    parameter               T_RAS        = 5,       // ACTIVE to PRECHARGE
    parameter               T_RRD        = 2,       // ACTIVE to ACTIVE, other bank
    parameter               T_WR         = 2,       // last write beat to PRECHARGE
    parameter               T_RFC        = 9,       // AUTO REFRESH to any command
    parameter               T_MRD        = 2,       // MODE REGISTER to any command
    parameter               T_RDWR       = 6,       // READ to WRITE command (DQ turnaround)
    parameter               T_REFI       = 793,     // AUTO REFRESH interval
    parameter               INIT_WAIT    = 20313,   // NOP cycles after reset before initialisation
    parameter               RD_LAT       = 4,       // READ command register load to beat-0 capture
    parameter               EMRS_EN      = 1,       // issue EXTENDED MODE REGISTER SET during initialisation
    parameter               INIT_REF_N   = 8,       // AUTO REFRESH commands of the initialisation (2-31; the part's minimum or more)
    parameter               RANK_SEQ     = 0,       // NR_CS = 2: each all-chip command to chip 0, then chip 1 (decoded chip selects)
    parameter   [ROW_W-1:0] EMRS_VAL     = {ROW_W{1'b0}}, // extended mode register value (A pins)
    parameter               ASYNC_RST_EN = 1,       // Reset style: 1=async active-low reset, 0=synchronous reset
    // derived, do not override
    parameter               AW           = ((NR_CS > 1) ? 1 : 0) + 2 + ROW_W + COL_W - 1   // word address width
) (
    input  wire             clk_i,                  // memory clock
    input  wire             rst_n_i,                // power-on reset, memory clock domain
    output wire             init_done_o,            // initialisation complete

// REQUEST FIFO (reader side)
    input  wire             req_valid_i,            // a request is waiting
    input  wire             req_qvalid_i,           // a request is waiting in the FIFO (req_valid_i while a request is current)
    input  wire [PID_W+6+AW-1:0] req_i,             // {pid, write, wrap, len-1[3:0], word address}
    input  wire [4*NR_CS+ROW_W-1:0] req_sp_i,       // the request's {chip and bank one-hot, row}, split with geo_o
    output wire             req_pop_o,              // request taken
    output wire             idle_o,                 // run mode, no current request (a request now is taken at once)

// WRITE DATA FIFO (reader side)
    input  wire             wd_valid_i,             // a write word is waiting
    input  wire      [35:0] wd_i,                   // {strobes, data}
    output wire             wd_pop_o,               // write word taken

// READ DATA FIFO (writer side)
    output wire             rd_push_o,              // read word
    output wire [PID_W+32:0] rd_o,                  // {pid, last, data}
    output wire [(1<<PID_W)-1:0] rd_pv_o,           // rd_push_o per port identifier
    output wire [(1<<PID_W)-1:0] rd_pl_o,           // rd_push_o with last, per port identifier
    input  wire     [RD_AW:0] rd_rptr_i,            // read FIFO read pointer (writer's copy)

// CONFIGURATION (the controller's registers; copied while waiting to initialise)
    input  wire             cfg_en_i,               // start: leave the reset wait (level)
    input  wire             cfg_reinit_i,           // toggles: drain, then initialise again
    output wire             cfg_reinit_o,           // the engine's copy of the toggle (equal: none pending)
    input  wire [90+ROW_W-1:0] cfg_i,               // timings, read latency, mode values, geometry (layout below)
    input  wire [(1<<PID_W)-1:0] rtrunc_i,          // per port: end its read in progress (memory clock, registered)
    output wire [(2*COL_W)+(2*ROW_W)-13:0] geo_o,   // address split selects (layout at GEO_W)

// SDRAM PINS
    output wire             sdram_cke_o,            // clock enable
    output wire [NR_CS-1:0] sdram_cs_n_o,           // chip selects
    output wire             sdram_ras_n_o,          // row address strobe
    output wire             sdram_cas_n_o,          // column address strobe
    output wire             sdram_we_n_o,           // write enable
    output wire       [1:0] sdram_ba_o,             // bank address
    output wire [ROW_W-1:0] sdram_a_o,              // address
    output wire       [1:0] sdram_dqm_o,            // byte masks
    output wire      [15:0] sdram_dq_o,             // write data
    output wire      [15:0] sdram_dq_oe_o,          // write data output enable, one flop per pin (its I/O output-enable register)
    input  wire      [15:0] sdram_dq_i              // read data
);

localparam              ARST_EN = (ASYNC_RST_EN != 0);
localparam              CSB     = (NR_CS > 1) ? 1 : 0;           // chip-select bit in the address
localparam              NB      = 4 * NR_CS;                     // banks
localparam              BW      = 2 + CSB;                       // bank index width
localparam              TW      = 5;                             // timing counter width
localparam              LAT_N   = 16;                            // read tag stages 0..15 (RD_LAT up to 15)
localparam              TG_W    = PID_W + 2;                     // read tag {valid, last, pid}
localparam              NPID    = 1 << PID_W;
localparam              RS_N    = COL_W - 1;                     // row shift one-hot: bit j = shift j + 1 (2..COL_W column bits)
localparam              BS_LO   = 12;                            // smallest bank shift (2 column, 11 row bits)
localparam              BS_N    = COL_W + ROW_W - 12;            // bank shift one-hot: bit j = shift BS_LO + j
localparam              GEO_W   = RS_N + BS_N + ROW_W + 1;       // {two chips, row mask, bank shift, row shift}

// cfg_i layout (bit offsets), MSB first: CL, RCD, RP, RC, RAS, RRD, WR, RFC, MRD, RDWR (5 bits each but CL),
// REFI (12), power-up wait (16), RD_LAT (4), EMRS enable, EMRS value (ROW_W), column bits (4), row bits (4),
// two chips, RANK_SEQ
localparam              O_RS    = 0,
                        O_CS2   = 1,
                        O_ROWB  = 2,
                        O_COLB  = 6,
                        O_EV    = 10,
                        O_EE    = 10 + ROW_W,
                        O_RDL   = 11 + ROW_W,
                        O_IW    = 15 + ROW_W,
                        O_REFI  = 31 + ROW_W,
                        O_RDWR  = 43 + ROW_W,
                        O_MRD   = 48 + ROW_W,
                        O_RFC   = 53 + ROW_W,
                        O_WR    = 58 + ROW_W,
                        O_RRD   = 63 + ROW_W,
                        O_RAS   = 68 + ROW_W,
                        O_RC    = 73 + ROW_W,
                        O_RP    = 78 + ROW_W,
                        O_RCD   = 83 + ROW_W,
                        O_CL    = 88 + ROW_W,
                        CFG_W   = 90 + ROW_W;

// pragma translate_off
generate
    if ((NR_CS != 1) && (NR_CS != 2)) begin : CHECK_NR_CS
        initial $fatal(1, "arv_sdram_engine: NR_CS (%0d) must be 1 or 2.", NR_CS);
    end
    if ((COL_W < 2) || (COL_W > 10)) begin : CHECK_COL_W
        initial $fatal(1, "arv_sdram_engine: COL_W (%0d) must be 2..10 (A10 is the precharge-all bit).", COL_W);
    end
    if ((ROW_W < 11) || (ROW_W > 14)) begin : CHECK_ROW_W
        initial $fatal(1, "arv_sdram_engine: ROW_W (%0d) must be 11..14.", ROW_W);
    end
    if ((T_CL != 2) && (T_CL != 3)) begin : CHECK_T_CL
        initial $fatal(1, "arv_sdram_engine: T_CL (%0d) must be 2 or 3.", T_CL);
    end
    if ((T_RCD < 1) || (T_RCD > 31) || (T_RP < 1) || (T_RP > 31) || (T_RC < 1) || (T_RC > 31) ||
        (T_RAS < 1) || (T_RAS > 31) || (T_RRD < 1) || (T_RRD > 31) || (T_WR < 1) || (T_WR > 30) ||
        (T_RFC < 1) || (T_RFC > 31) || (T_MRD < 1) || (T_MRD > 31) || (T_RDWR < 1) || (T_RDWR > 31)) begin : CHECK_T
        initial $fatal(1, "arv_sdram_engine: every T_* timing must be 1..31 cycles (T_WR 1..30).");
    end
    if ((T_REFI < 64) || (T_REFI > 4095)) begin : CHECK_T_REFI
        initial $fatal(1, "arv_sdram_engine: T_REFI (%0d) must be 64..4095.", T_REFI);
    end
    if ((INIT_WAIT < 1) || (INIT_WAIT > 65535)) begin : CHECK_INIT_WAIT
        initial $fatal(1, "arv_sdram_engine: INIT_WAIT (%0d) must be 1..65535.", INIT_WAIT);
    end
    if ((RD_LAT < 2) || (RD_LAT > 8)) begin : CHECK_RD_LAT
        initial $fatal(1, "arv_sdram_engine: RD_LAT (%0d) must be 2..8.", RD_LAT);
    end
    if (T_RDWR < RD_LAT + 2) begin : CHECK_T_RDWR
        initial $fatal(1, "arv_sdram_engine: T_RDWR (%0d) must be at least RD_LAT + 2 (%0d).", T_RDWR, RD_LAT + 2);
    end
    if (AW != (((NR_CS > 1) ? 1 : 0) + 2 + ROW_W + COL_W - 1)) begin : CHECK_AW
        initial $fatal(1, "arv_sdram_engine: AW is derived and must not be overridden.");
    end
    if ((EMRS_EN != 0) && (EMRS_EN != 1)) begin : CHECK_EMRS_EN
        initial $fatal(1, "arv_sdram_engine: EMRS_EN (%0d) must be 0 or 1.", EMRS_EN);
    end
    if ((INIT_REF_N < 2) || (INIT_REF_N > 31)) begin : CHECK_INIT_REF_N
        initial $fatal(1, "arv_sdram_engine: INIT_REF_N (%0d) must be 2..31.", INIT_REF_N);
    end
    if ((RANK_SEQ != 0) && (RANK_SEQ != 1)) begin : CHECK_RANK_SEQ
        initial $fatal(1, "arv_sdram_engine: RANK_SEQ (%0d) must be 0 or 1.", RANK_SEQ);
    end
    if ((RD_AW < 2) || (RD_AW > 4)) begin : CHECK_RD_AW
        initial $fatal(1, "arv_sdram_engine: RD_AW (%0d) must be 2..4.", RD_AW);
    end
    if ((PID_W < 1) || (PID_W > 2)) begin : CHECK_PID_W
        initial $fatal(1, "arv_sdram_engine: PID_W (%0d) must be 1 or 2.", PID_W);
    end
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "arv_sdram_engine: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
endgenerate
// pragma translate_on


//=============================================================================
// 1)  INITIALISATION SEQUENCE
//=============================================================================

localparam        [2:0] S_WAIT  = 3'd0,
                        S_PALL  = 3'd1,
                        S_REF   = 3'd2,
                        S_MRS   = 3'd4,
                        S_EMRS  = 3'd5,
                        S_RUN   = 3'd6;

localparam integer      REFI_I  = T_REFI - 1;
localparam integer      ONE_I   = 1;
localparam       [11:0] REFI_M1  = REFI_I[11:0];
localparam     [TW-1:0] ONE_C   = ONE_I[TW-1:0];
localparam       [31:0] P_CL = T_CL, P_RCD = T_RCD - 1, P_RP = T_RP - 1, P_RC = T_RC - 1, P_RAS = T_RAS - 1,
                        P_RRD = T_RRD - 1, P_WR = T_WR, P_RFC = T_RFC - 1, P_MRD = T_MRD - 1, P_RDWR = T_RDWR - 1,
                        P_REFI = T_REFI, P_IW = INIT_WAIT, P_RDL = RD_LAT, P_EE = EMRS_EN, P_COLB = COL_W,
                        P_ROWB = ROW_W, P_CS2 = (NR_CS > 1) ? 1 : 0, P_RS = (RANK_SEQ != 0) ? 1 : 0;
localparam [CFG_W-1:0]  CFG_RST = {P_CL[1:0], P_RCD[4:0], P_RP[4:0], P_RC[4:0], P_RAS[4:0], P_RRD[4:0], P_WR[4:0],
                                   P_RFC[4:0], P_MRD[4:0], P_RDWR[4:0], P_REFI[11:0], P_IW[15:0], P_RDL[3:0], P_EE[0],
                                   EMRS_VAL, P_COLB[3:0], P_ROWB[3:0], P_CS2[0], P_RS[0]};

// the configuration in use: copied from cfg_i while waiting to initialise, held from then on; the copy
// holds the counter timings minus one (their load values), WR as programmed
wire        [CFG_W-1:0] cfg_q;
wire        [CFG_W-1:0] cfg_cp  = {cfg_i[O_CL +: 2], cfg_i[O_RCD +: TW] - ONE_C, cfg_i[O_RP +: TW] - ONE_C,
                                   cfg_i[O_RC +: TW] - ONE_C, cfg_i[O_RAS +: TW] - ONE_C, cfg_i[O_RRD +: TW] - ONE_C,
                                   cfg_i[O_WR +: TW], cfg_i[O_RFC +: TW] - ONE_C, cfg_i[O_MRD +: TW] - ONE_C,
                                   cfg_i[O_RDWR +: TW] - ONE_C, cfg_i[O_RDWR-1:0]};
wire           [TW-1:0] ras_m1  = cfg_q[O_RAS  +: TW];
wire           [TW-1:0] rc_m1   = cfg_q[O_RC   +: TW];
wire           [TW-1:0] rp_m1   = cfg_q[O_RP   +: TW];
wire           [TW-1:0] rcd_m1  = cfg_q[O_RCD  +: TW];
wire           [TW-1:0] rrd_m1  = cfg_q[O_RRD  +: TW];
wire           [TW-1:0] rfc_m1  = cfg_q[O_RFC  +: TW];
wire           [TW-1:0] mrd_m1  = cfg_q[O_MRD  +: TW];
wire           [TW-1:0] rdwr_m1 = cfg_q[O_RDWR +: TW];
wire           [TW-1:0] wr_c    = cfg_q[O_WR   +: TW];
wire             [11:0] refi_m1 = cfg_q[O_REFI +: 12] - 1'b1;
wire              [1:0] c_cl    = cfg_q[O_CL   +: 2];
wire              [3:0] c_rdl   = cfg_q[O_RDL  +: 4];
wire                    c_ee    = cfg_q[O_EE];
wire        [ROW_W-1:0] c_ev    = cfg_q[O_EV   +: ROW_W];
wire              [3:0] c_colb  = cfg_q[O_COLB +: 4];
wire              [3:0] c_rowb  = cfg_q[O_ROWB +: 4];
wire                    c_cs2   = cfg_q[O_CS2];
wire                    c_rs    = cfg_q[O_RS];

wire              [2:0] st_q;
wire             [15:0] iwait_q;
wire           [TW-1:0] gbusy_q;                    // cycles before any command (tRP after PRECHARGE ALL, tRFC, tMRD)
wire                    run = (st_q == S_RUN);
wire                    gfree = (gbusy_q == {TW{1'b0}});

wire                    cmd_init;                   // initialisation command this cycle
wire                    rw_q;                       // in the power-up wait of a re-initialisation (refreshes go on)
wire                    ref_pend_q;
wire              [4:0] iref_q;                     // initialisation refreshes still to issue after this one
wire                    iref_last = (iref_q == 5'd0);
wire                    rk_first;                   // RANK_SEQ: the chip-0 copy of an all-chip command (no other effect)
wire                    rein_go;                    // re-initialisation: back to the reset wait
wire              [2:0] st_nxt;

// (a refresh due at the end of a re-initialisation's wait goes first)
assign cmd_init = gfree & ((st_q == S_WAIT) ? ((iwait_q == 16'd1) & cfg_en_i & ~(rw_q & ref_pend_q)) : ~run);
assign st_nxt   = (st_q == S_MRS) ? (c_ee ? S_EMRS : S_RUN) :
                  (st_q == S_REF) ? (iref_last ? S_MRS : S_REF) : (st_q + 3'd1);

wire                    st_en   = (cmd_init & ~rk_first) | rein_go;
wire              [2:0] st_d    = rein_go ? S_WAIT : st_nxt;
arv_ipdff #(.WIDTH(3), .RST_VAL(S_WAIT), .ARST_EN(ARST_EN)) u_st (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(st_en), .d_i(st_d), .q_o(st_q));

// the initialisation refresh count: loaded outside the refresh state, one less per refresh issued
localparam integer      IREF_I  = INIT_REF_N - 1;
localparam        [4:0] IREF_M1 = IREF_I[4:0];
wire                    init_ref;
arv_ipdff #(.WIDTH(5), .RST_VAL(IREF_M1), .ARST_EN(ARST_EN)) u_iref (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i((st_q != S_REF) | (init_ref & ~rk_first)),
    .d_i((st_q != S_REF) ? IREF_M1 : (iref_q - 5'd1)), .q_o(iref_q));

// a re-initialisation's power-up wait: from its start to the end of the wait
arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rw (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(rein_go | (cmd_init & (st_q == S_WAIT) & ~rk_first)), .d_i(rein_go), .q_o(rw_q));

// (the power-up wait runs from CTRL.EN: until then it holds the programmed value; it counts down to 1)
wire                    iw_load = rein_go | ~cfg_en_i;
arv_ipdff #(.WIDTH(16), .RST_VAL(P_IW[15:0]), .ARST_EN(ARST_EN)) u_iwait (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(iw_load | (iwait_q != 16'd1)),
    .d_i(iw_load ? cfg_i[O_IW +: 16] : (iwait_q - 16'd1)), .q_o(iwait_q));

// (the copy is taken every reset-wait cycle: the values are static while the engine runs)
arv_ipdff #(.WIDTH(CFG_W), .RST_VAL(CFG_RST), .ARST_EN(ARST_EN)) u_cfg (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(st_q == S_WAIT), .d_i(cfg_cp), .q_o(cfg_q));
wire                    cfg_unused = |cfg_q[O_IW +: 16];      // (the wait is loaded from cfg_i at its start)

// (from a flop: run mode, updated with the state)
wire                    done_q;
arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_done (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(st_en), .d_i(st_d == S_RUN), .q_o(done_q));
assign init_done_o = done_q;


//=============================================================================
// 2)  REFRESH TIMER
//=============================================================================


wire             [11:0] refc_q;
wire                    rfsh     = run | rw_q;      // the refresh timer runs (run mode, a re-initialisation's wait)
wire                    ref_tick = rfsh & (refc_q == 12'd0);
wire                    cmd_ref;                    // AUTO REFRESH issued in run mode

// (held at the configured interval outside run mode: the first interval after an initialisation is the
// programmed one)
arv_ipdff #(.WIDTH(12), .RST_VAL(REFI_M1), .ARST_EN(ARST_EN)) u_refc (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i((ref_tick | ~rfsh) ? refi_m1 : (refc_q - 12'd1)), .q_o(refc_q));

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_ref_pend (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(ref_tick | (cmd_ref & ~rk_first)), .d_i(ref_tick), .q_o(ref_pend_q));


//=============================================================================
// 3)  CURRENT REQUEST AND WORD
//=============================================================================

wire                    cur_v_q;
wire          [AW-1:0] cur_addr_q;
wire              [3:0] cur_rem_q;                  // words left after this one
wire              [3:0] cur_mask_q;                 // wrap mask (len-1) or 0 for incrementing
wire                    cur_wr_q;
wire        [PID_W-1:0] cur_pid_q;
wire           [NB-1:0] cur_bsel_q;                 // chip and bank of the word, one-hot
wire        [ROW_W-1:0] cur_row_q;                  // row of the word

wire          [AW-1:0] req_addr = req_i[AW-1:0];
wire              [3:0] req_lm1  = req_i[AW +: 4];
wire                    req_wrap = req_i[AW+4];
wire                    req_wr   = req_i[AW+5];
wire        [PID_W-1:0] req_pid  = req_i[AW+6 +: PID_W];

wire                    cur_last = (cur_rem_q == 4'd0);
// truncate hint: the current read ends at its next READ (that word carries last)
wire                    tr_cur   = rtrunc_i[cur_pid_q] & ~cur_wr_q;
wire                    cur_end  = cur_last | tr_cur;
wire                    cmd_col;                    // READ or WRITE for the current word
wire                    rein_pend;                  // a re-initialisation is pending
wire                    rein_pq;                    // registered: no new request
wire                    rd_flight;                  // a READ's words still in the tag pipeline
wire                    req_take = req_valid_i & run & ~rein_pq;
wire                    cur_load = req_take & (~cur_v_q | (cmd_col & cur_end));
// u_cur loads on a column command or an idle take; the data select needs no command term
// (a column command implies cur_v_q)
wire                    cur_sel_req = ~cur_v_q | (cur_end & req_qvalid_i & run & ~rein_pq);

wire          [AW-1:0] addr_inc = cur_addr_q + 1'b1;
wire          [AW-1:0] addr_nxt = (cur_mask_q == 4'd0) ? addr_inc :
                                   {cur_addr_q[AW-1:4], (cur_addr_q[3:0] & ~cur_mask_q) | (addr_inc[3:0] & cur_mask_q)};

// the address split selects, decoded from the copy outside run mode (the initialisation sequence
// separates the last copy from run mode): row and bank shift one-hots, row and column masks
localparam       [31:0] RSH_RST = 32'd1 << (RS_N - 1);
localparam       [31:0] BSH_RST = 32'd1 << (BS_N - 1);
localparam [GEO_W+COL_W-2:0] GEO_RST = {P_CS2[0], {ROW_W{1'b1}}, BSH_RST[BS_N-1:0], RSH_RST[RS_N-1:0], {(COL_W-1){1'b1}}};
wire        [GEO_W-1:0] geo_q;
wire        [COL_W-2:0] col_m_q;
wire              [4:0] cr_sum  = {1'b0, c_colb} + {1'b0, c_rowb};
wire         [RS_N-1:0] rsh_d;
wire         [BS_N-1:0] bsh_d;
genvar gs;
generate
    for (gs = 0; gs < RS_N; gs = gs + 1) begin : g_rsh
        assign rsh_d[gs] = ({28'd0, c_colb} == (gs + 2));
    end
    for (gs = 0; gs < BS_N; gs = gs + 1) begin : g_bsh
        assign bsh_d[gs] = ({27'd0, cr_sum} == (gs + BS_LO + 1));
    end
endgenerate
arv_ipdff #(.WIDTH(GEO_W+COL_W-1), .RST_VAL(GEO_RST), .ARST_EN(ARST_EN)) u_geo (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(~run),
    .d_i({c_cs2, ~({ROW_W{1'b1}} << c_rowb), bsh_d, rsh_d, ~({(COL_W-1){1'b1}} << (c_colb - 4'd1))}),
    .q_o({geo_q, col_m_q}));
assign geo_o = geo_q;

// a word address {chip, bank, row, column} split into its chip and bank one-hot and its row with the
// programmed widths (one-hot AND-OR); bits above the programmed size are ignored
function [NB+ROW_W-1:0] split;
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

wire     [NB+ROW_W-1:0] nxt_sp = split(addr_nxt, geo_q);

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_cur_v (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i((req_take & ~cur_v_q) | (cmd_col & cur_end)),
    .d_i(req_take), .q_o(cur_v_q));

arv_ipdff #(.WIDTH(AW+8+1+PID_W+NB+ROW_W), .ARST_EN(ARST_EN)) u_cur (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(cmd_col | (req_take & ~cur_v_q)),
    .d_i(cur_sel_req ? {req_addr, req_lm1, req_wrap ? req_lm1 : 4'd0, req_wr, req_pid, req_sp_i}
                     : {addr_nxt, cur_rem_q - 4'd1, cur_mask_q, cur_wr_q, cur_pid_q, nxt_sp}),
    .q_o({cur_addr_q, cur_rem_q, cur_mask_q, cur_wr_q, cur_pid_q, cur_bsel_q, cur_row_q}));

assign req_pop_o = cur_load;
assign idle_o    = run & ~cur_v_q & ~rein_pq;

wire        [COL_W-2:0] cur_colw = cur_addr_q[COL_W-2:0] & col_m_q;
reg            [BW-1:0] cur_bank;                   // index of cur_bsel_q
integer                 ei;
always @(*) begin
    cur_bank = {BW{1'b0}};
    for (ei = 0; ei < NB; ei = ei + 1)
        cur_bank = cur_bank | ({BW{cur_bsel_q[ei]}} & ei[BW-1:0]);
end


//=============================================================================
// 4)  BANK STATE AND TIMING COUNTERS
//=============================================================================

wire           [NB-1:0] open_q;
wire     [NB*ROW_W-1:0] row_q;
wire        [NB*TW-1:0] prew_q;                     // cycles before PRECHARGE
wire        [NB*TW-1:0] actw_q;                     // cycles before ACTIVE / REFRESH
wire        [NB*TW-1:0] rcdw_q;                     // cycles before READ / WRITE
wire           [TW-1:0] rrdw_q;                     // cycles before ACTIVE, any bank
wire           [TW-1:0] colw_q;                     // cycles before the next READ / WRITE
wire           [TW-1:0] rdww_q;                     // cycles before a WRITE (read turnaround)

wire                    cmd_act;
wire                    cmd_pre;                    // single-bank PRECHARGE of cur_bank
wire                    cmd_pall;                   // PRECHARGE ALL in run mode
wire                    cmd_rd;
wire                    cmd_wr;

wire           [NB-1:0] bank_sel;
wire           [NB-1:0] pre_ok;
wire           [NB-1:0] act_ok;

function [TW-1:0] dec_max;                          // saturating decrement, then at least m
    input [TW-1:0] v;
    input          ld;
    input [TW-1:0] m;
    reg   [TW-1:0] d;
    begin
        d       = (v == {TW{1'b0}}) ? v : (v - 1'b1);
        dec_max = (ld && (m > d)) ? m : d;
    end
endfunction

genvar gb;
generate
    for (gb = 0; gb < NB; gb = gb + 1) begin : g_bank
        wire          sel = cur_bsel_q[gb];
        wire [TW-1:0] pw  = prew_q[gb*TW +: TW];
        wire [TW-1:0] aw  = actw_q[gb*TW +: TW];
        wire [TW-1:0] cw  = rcdw_q[gb*TW +: TW];
        wire          act = cmd_act & sel;
        wire          pre = cmd_pre & sel;
        wire          rd  = cmd_rd  & sel;
        wire          wr  = cmd_wr  & sel;
        wire          clr = pre | ((cmd_pall | (cmd_init & (st_q == S_PALL))) & ~rk_first);

        assign bank_sel[gb] = sel;
        assign pre_ok[gb]   = (pw == {TW{1'b0}});
        assign act_ok[gb]   = (aw == {TW{1'b0}});

        arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_open (
            .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(act | clr), .d_i(act), .q_o(open_q[gb]));

        arv_ipdff #(.WIDTH(ROW_W), .ARST_EN(ARST_EN)) u_row (
            .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(act), .d_i(cur_row_q), .q_o(row_q[gb*ROW_W +: ROW_W]));

        arv_ipdff #(.WIDTH(TW), .ARST_EN(ARST_EN)) u_prew (
            .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
            .d_i(act ? dec_max(pw, 1'b1, ras_m1) :
                 wr  ? dec_max(pw, 1'b1, wr_c)      :
                 rd  ? dec_max(pw, 1'b1, ONE_C)         : dec_max(pw, 1'b0, {TW{1'b0}})),
            .q_o(prew_q[gb*TW +: TW]));

        // (ACTIVE needs aw = 0 and excludes clr: a plain load)
        arv_ipdff #(.WIDTH(TW), .ARST_EN(ARST_EN)) u_actw (
            .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
            .d_i(({TW{act}} & rc_m1) | dec_max(aw, clr, rp_m1)),
            .q_o(actw_q[gb*TW +: TW]));

        arv_ipdff #(.WIDTH(TW), .ARST_EN(ARST_EN)) u_rcdw (
            .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
            .d_i(dec_max(cw, act, rcd_m1)), .q_o(rcdw_q[gb*TW +: TW]));
    end
endgenerate

// (rrdw, colw and gbusy are 0 when their command loads them: plain loads)
arv_ipdff #(.WIDTH(TW), .ARST_EN(ARST_EN)) u_rrdw (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i(({TW{cmd_act}} & rrd_m1) | dec_max(rrdw_q, 1'b0, {TW{1'b0}})), .q_o(rrdw_q));

arv_ipdff #(.WIDTH(TW), .ARST_EN(ARST_EN)) u_colw (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i(({TW{cmd_col}} & ONE_C) | dec_max(colw_q, 1'b0, {TW{1'b0}})), .q_o(colw_q));

arv_ipdff #(.WIDTH(TW), .ARST_EN(ARST_EN)) u_rdww (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i(dec_max(rdww_q, cmd_rd, rdwr_m1)), .q_o(rdww_q));

wire                    init_pall = cmd_init & (st_q == S_PALL);
assign                  init_ref  = cmd_init & (st_q == S_REF);
wire                    init_mrs  = cmd_init & (st_q == S_MRS);
wire                    init_emrs = cmd_init & (st_q == S_EMRS);

wire                    gb_rp   = (init_pall | cmd_pall)  & ~rk_first;
wire                    gb_rfc  = (init_ref  | cmd_ref)   & ~rk_first;
wire                    gb_mrd  = (init_mrs  | init_emrs) & ~rk_first;
arv_ipdff #(.WIDTH(TW), .ARST_EN(ARST_EN)) u_gbusy (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i(({TW{gb_rp}} & rp_m1) | ({TW{gb_rfc}} & rfc_m1) | ({TW{gb_mrd}} & mrd_m1) |
         dec_max(gbusy_q, 1'b0, {TW{1'b0}})),
    .q_o(gbusy_q));


//=============================================================================
// 5)  COMMAND SELECTION (run mode)
//=============================================================================

wire                    any_open  = |open_q;
wire                    all_pre   = &(pre_ok | ~open_q);
wire                    all_act   = &act_ok;
wire                    b_open    = |(open_q & bank_sel);
wire                    b_pre_ok  = |(pre_ok & bank_sel);
wire                    b_act_ok  = |(act_ok & bank_sel);
wire                    b_rcd_ok;
wire        [ROW_W-1:0] b_row;

reg         [ROW_W-1:0] row_mux;
reg                     rcd_mux;
integer                 bi;
always @(*) begin
    row_mux = {ROW_W{1'b0}};
    rcd_mux = 1'b0;
    for (bi = 0; bi < NB; bi = bi + 1) begin
        row_mux = row_mux | ({ROW_W{bank_sel[bi]}} & row_q[bi*ROW_W +: ROW_W]);
        rcd_mux = rcd_mux | (bank_sel[bi] & (rcdw_q[bi*TW +: TW] == {TW{1'b0}}));
    end
end
assign b_row    = row_mux;
assign b_rcd_ok = rcd_mux;

wire                    row_hit   = b_open & (b_row == cur_row_q);

// re-initialisation: once the current request and a pending refresh (both chips' copies) are done and
// every bank may be precharged
wire                    rein_q;
assign rein_pend    = (cfg_reinit_i != rein_q);
// (once the last READ's words are captured: the copy moves the capture tap)
// every row closed (rein_close precharges them) and tRC from the last ACTIVE elapsed: the wait refreshes
wire                    rein_close = rein_pend & rein_pq & run & ~cur_v_q & ~ref_pend_q & (colw_q == {TW{1'b0}}) & ~rd_flight;
assign rein_go      = rein_close & gfree & ~any_open & all_act;
arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rein (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(rein_go), .d_i(cfg_reinit_i), .q_o(rein_q));
// (the toggle comes from the system-clock registers: taken into a memory-clock flop first)
arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rein_pq (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(rein_pend & ~rein_go), .q_o(rein_pq));
assign cfg_reinit_o = rein_q;
wire            [RD_AW:0] rd_iss_q;                  // read words issued (credit pointer)
wire            [RD_AW:0] rd_out  = rd_iss_q - rd_rptr_i;
wire                    rd_credit = (rd_out != (1 << RD_AW));

wire                    word_go   = run & gfree & ~ref_pend_q & cur_v_q;

assign cmd_pall = run & gfree & (ref_pend_q | rein_close) & any_open & all_pre;
assign cmd_ref  = rfsh & gfree & ref_pend_q & ~any_open & all_act;
// (the column command is one AND tree, row_hit last; the read / write split follows it)
wire                    col_pre   = word_go & (colw_q == {TW{1'b0}}) &
                                    (cur_wr_q ? ((rdww_q == {TW{1'b0}}) & wd_valid_i) : rd_credit);
assign cmd_col  = col_pre & b_rcd_ok & row_hit;
assign cmd_rd   = cmd_col & ~cur_wr_q;
assign cmd_wr   = cmd_col &  cur_wr_q;
assign cmd_pre  = word_go & b_open & ~row_hit & b_pre_ok;
assign cmd_act  = word_go & ~b_open & b_act_ok & (rrdw_q == {TW{1'b0}});

assign wd_pop_o = cmd_wr;

arv_ipdff #(.WIDTH(RD_AW+1), .ARST_EN(ARST_EN)) u_rd_iss (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(cmd_rd), .d_i(rd_iss_q + 1'b1), .q_o(rd_iss_q));


//=============================================================================
// 6)  PIN REGISTERS
//=============================================================================

wire        [ROW_W-1:0] mrs_val = {{(ROW_W-7){1'b0}}, 1'b0, c_cl, 1'b0, 3'b001};   // CL, sequential, BL2, burst write
wire        [ROW_W-1:0] a10     = {{(ROW_W-11){1'b0}}, 1'b1, 10'd0};
wire        [ROW_W-1:0] col_a   = {{(ROW_W-COL_W){1'b0}}, cur_colw, 1'b0};
wire        [NR_CS-1:0] cs_cur;                    // one-hot, active high
wire        [NR_CS-1:0] cs_all  = {NR_CS{1'b0}};

generate
    if (NR_CS > 1) begin : g_cs2
        assign cs_cur = cur_bank[2] ? 2'b10 : 2'b01;            // (cur_bank[2] is 0 with one chip programmed)
    end else begin : g_cs1
        assign cs_cur = 1'b1;
    end
endgenerate

// The commands are one-hot: the initialisation commands decode st_q outside run mode; in run
// mode ref_pend_q splits PRECHARGE ALL / REFRESH (any_open) from the word commands, which b_open,
// row_hit and cur_wr_q split into ACTIVE, PRECHARGE, READ and WRITE. Each pin is an AND-OR of them.
// {ras_n, cas_n, we_n}: NOP 111, ACTIVE 011, READ 101, WRITE 100, PRECHARGE 010, REFRESH 001, MRS 000
wire                    c_pre   = init_pall | cmd_pall | cmd_pre;
wire                    c_ref   = init_ref  | cmd_ref;
wire                    c_mrs   = init_mrs  | init_emrs;
wire                    c_word  = cmd_pre | cmd_act | cmd_col;
wire              [2:0] cmd_n   = ~{c_pre | c_ref | c_mrs | cmd_act, c_ref | c_mrs | cmd_col, c_pre | c_mrs | cmd_wr};

// an all-chip command: every chip at once, or (RANK_SEQ) chip 0 then chip 1 on the next cycle,
// the first copy without any other effect, so the second one is the same command
wire                    allc    = cmd_pall | cmd_ref | (cmd_init & (st_q != S_WAIT));
wire        [NR_CS-1:0] cs_allc;
generate
    if (NR_CS > 1) begin : g_rk_seq
        wire rk2_q;                                 // the chip-0 copy went out last cycle
        arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rk2 (
            .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(allc & c_rs), .d_i(~rk2_q), .q_o(rk2_q));
        assign rk_first = allc & c_rs & ~rk2_q;
        assign cs_allc  = ~c_rs ? cs_all : (rk2_q ? 2'b01 : 2'b10);
    end else begin : g_no_rk_seq
        assign rk_first = 1'b0;
        assign cs_allc  = cs_all;
        wire   rk_unused = allc | c_rs;
    end
endgenerate

// (allc: every command but the word commands and the reset-wait NOP)
wire        [NR_CS-1:0] cs_n    = ~(({NR_CS{c_word}} & cs_cur) | ({NR_CS{allc}} & ~cs_allc));

wire              [1:0] ba_n    = {init_emrs, 1'b0} | ({2{c_word}} & cur_bank[1:0]);

wire        [ROW_W-1:0] a_n     = ({ROW_W{init_pall | cmd_pall}} & a10)     |
                                  ({ROW_W{init_mrs}}             & mrs_val) |
                                  ({ROW_W{init_emrs}}            & c_ev)    |
                                  ({ROW_W{cmd_act}}              & cur_row_q) |
                                  ({ROW_W{cmd_col}}              & col_a);

// Second write beat
wire                    w2_q;
wire             [17:0] w2_d_q;                     // {dqm, data} of the upper half

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_w2 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(cmd_wr), .q_o(w2_q));

arv_ipdff #(.WIDTH(18), .ARST_EN(ARST_EN)) u_w2_d (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(cmd_wr), .d_i({~wd_i[35:34], wd_i[31:16]}), .q_o(w2_d_q));

wire             [15:0] dq_n    = cmd_wr ? wd_i[15:0]   : w2_q ? w2_d_q[15:0]  : 16'd0;
wire              [1:0] dqm_n   = ~run ? 2'b11 : cmd_wr ? ~wd_i[33:32] : w2_q ? w2_d_q[17:16] : 2'b00;
wire                    oe_n    = cmd_wr | w2_q;

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_cke (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(1'b1), .q_o(sdram_cke_o));

arv_ipdff #(.WIDTH(NR_CS+3+2+ROW_W), .RST_VAL({(NR_CS+3+2+ROW_W){1'b1}}), .ARST_EN(ARST_EN)) u_cmd (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i({cs_n, cmd_n, ba_n, a_n}),
    .q_o({sdram_cs_n_o, sdram_ras_n_o, sdram_cas_n_o, sdram_we_n_o, sdram_ba_o, sdram_a_o}));

arv_ipdff #(.WIDTH(2+16+16), .RST_VAL({2'b11, 32'h0}), .ARST_EN(ARST_EN)) u_dq (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i({dqm_n, dq_n, {16{oe_n}}}),
    .q_o({sdram_dqm_o, sdram_dq_o, sdram_dq_oe_o}));


//=============================================================================
// 7)  READ CAPTURE AND RETURN
//=============================================================================

wire             [15:0] dq_cap_q;
wire             [15:0] lo_q;
wire     [LAT_N*TG_W-1:0] tag_q;                    // stage k: {valid, last, pid}, k cycles before the beat-0 capture
wire           [TG_W-1:0] tag_p_q;                  // the word pushed: beat 1 in dq_cap_q
wire           [NPID-1:0] rd_pv_q;
wire           [NPID-1:0] rd_pl_q;
wire           [TG_W-1:0] tag_new = {1'b1, cur_end, cur_pid_q};

arv_ipdff #(.WIDTH(16), .ARST_EN(ARST_EN)) u_dq_cap (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(sdram_dq_i), .q_o(dq_cap_q));

// a READ's tag enters stage RD_LAT (2..15) with the command register and counts down; the stages
// above it stay empty, so each stage ORs its entry into the shift
genvar gl;
generate
    for (gl = 0; gl < LAT_N; gl = gl + 1) begin : g_tag
        wire [TG_W-1:0] up;
        wire [TG_W-1:0] inj;
        if (gl == LAT_N - 1) begin : g_top
            assign up = {TG_W{1'b0}};
        end else begin : g_mid
            assign up = tag_q[(gl+1)*TG_W +: TG_W];
        end
        if (gl >= 2) begin : g_inj
            assign inj = {TG_W{cmd_rd & ({28'd0, c_rdl} == gl)}} & tag_new;
        end else begin : g_no_inj
            assign inj = {TG_W{1'b0}};
        end
        arv_ipdff #(.WIDTH(TG_W), .ARST_EN(ARST_EN)) u_tag (
            .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
            .d_i(inj | up), .q_o(tag_q[gl*TG_W +: TG_W]));
    end
endgenerate

// stage 0: the beat-0 capture; the push stage, also decoded per port identifier
reg            [NPID-1:0] pv_d;
integer                   pi;
always @(*)
    for (pi = 0; pi < NPID; pi = pi + 1) pv_d[pi] = tag_q[TG_W-1] & (tag_q[PID_W-1:0] == pi[PID_W-1:0]);

arv_ipdff #(.WIDTH(TG_W+2*NPID), .ARST_EN(ARST_EN)) u_tagp (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i({tag_q[TG_W-1:0], pv_d, pv_d & {NPID{tag_q[PID_W]}}}), .q_o({tag_p_q, rd_pv_q, rd_pl_q}));

reg                     rd_fl;
integer                 fi;
always @(*) begin
    rd_fl = tag_p_q[TG_W-1];
    for (fi = 0; fi < LAT_N; fi = fi + 1) rd_fl = rd_fl | tag_q[fi*TG_W + TG_W - 1];
end
assign rd_flight = rd_fl;

arv_ipdff #(.WIDTH(16), .ARST_EN(ARST_EN)) u_lo (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(tag_q[TG_W-1]), .d_i(dq_cap_q), .q_o(lo_q));

assign rd_push_o = tag_p_q[TG_W-1];
assign rd_o      = {tag_p_q[PID_W-1:0], tag_p_q[PID_W], dq_cap_q, lo_q};
assign rd_pv_o   = rd_pv_q;
assign rd_pl_o   = rd_pl_q;

endmodule // arv_sdram_engine

`default_nettype wire
