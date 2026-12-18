//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_dcache
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_dcache.v
// Module Description : D-side cache of the aRVern core, on its data AHB-Lite
//                      port (arv_cache_core with SIDE = 1, and the register
//                      block): write-through with a write buffer, and
//                      write-back with write-allocate (WRITE_BACK). See
//                      doc/arv_cache.md.
//----------------------------------------------------------------------------
`default_nettype none

module  arv_dcache #(
    parameter                    SIZE_KB              = 16,      // capacity in KB (1-64)
    parameter                    WAYS                 = 2,       // associativity (1, 2, 4)
    parameter                    LINE_WORDS           = 8,       // words per line (8, 16)
    parameter             [63:0] HIT_MODE             = "LATE",  // "LATE": 0-wait-state load hits; "REG": HREADYOUT from flops, one wait state per load unless a micro-tag hits
    parameter                    MICROTAG_N           = 0,       // micro-tags (HIT_MODE = "REG": 0, 8, 16)
    parameter                    WRITE_BACK           = 0,       // 1: write-back capable, CTRL.WB selects (reset write-through)
    parameter                    PREFETCH             = 0,       // 1: next-line prefetch into the cache (FEAT.PF_EN)
    parameter                    UC_WINDOWS           = 2,       // run-time uncached windows (0-4, APB WIN registers)
    parameter                    ADDR_W               = 32,      // address bits compared in the tags
    parameter              [3:0] SNOOP_HMASTER        = 4'h9,    // HMASTER of snooped stores (debug SBA)
    parameter              [3:0] SNOOP_HMASTER_MASK   = 4'hF,    // HMASTER bits compared
    parameter              [3:0] NOALLOC_HMASTER      = 4'h0,    // HMASTER of a manager (a DMA) served without allocating and not snooped
    parameter              [3:0] NOALLOC_HMASTER_MASK = 4'h0,    // its bits compared (0: no such manager)
    parameter                    UC_ALIAS_BIT         = -1,      // HADDR bit marking the uncached alias (-1: none)
    parameter                    SU_MODE_EN           =  1,      // 0: M-only core (every APB access is a machine access)
    parameter                    ASYNC_RST_EN         =  1
) (
    input  wire                  hclk_i,                         // clock (ungated)
    input  wire                  hrst_n_i,                       // hart / system reset
    input  wire                  porst_n_i,                      // power-on reset
    output wire                  hclk_en_o,                      // clock request

// AHB-LITE SUBORDINATE
    input  wire                  hsel_i,
    input  wire           [31:0] haddr_i,
    input  wire            [1:0] htrans_i,
    input  wire            [2:0] hsize_i,
    input  wire                  hwrite_i,
    input  wire            [3:0] hprot_i,
    input  wire            [3:0] hmaster_i,
    input  wire           [31:0] hwdata_i,
    input  wire                  hready_i,
    output wire                  hreadyout_o,
    output wire           [31:0] hrdata_o,
    output wire                  hresp_o,

// MEMORY PORT (arv_sdram_controller request protocol)
    output wire                  mreq_valid_o,
    input  wire                  mreq_ready_i,
    output wire     [ADDR_W-3:0] mreq_addr_o,                    // word address
    output wire            [4:0] mreq_len_o,                     // words (0: 16)
    output wire                  mreq_write_o,
    output wire                  mreq_wrap_o,
    output wire                  mwvalid_o,
    input  wire                  mwready_i,
    output wire           [31:0] mwdata_o,
    output wire            [3:0] mwstrb_o,
    input  wire                  mrvalid_i,
    input  wire           [31:0] mrdata_i,
    input  wire                  mrlast_i,
    input  wire                  mrerr_i,
    output wire                  mrtrunc_o,                      // truncate hint (held to the last word)

// CACHE MEMORIES (per way one tag RAM and one data RAM, outside the IP)
    output wire                                                                          [WAYS-1:0] tag_en_o,      // per-way tag RAM enable (all ways: read; a write: the written way)
    output wire                                                                          [WAYS-1:0] tag_we_o,      // per-way write enable (0: read)
    output wire                                    [$clog2((SIZE_KB*1024)/(4*LINE_WORDS*WAYS))-1:0] tag_addr_o,    // set
    output wire      [(ADDR_W-$clog2((SIZE_KB*1024)/(4*LINE_WORDS*WAYS))-$clog2(LINE_WORDS)-2)-1:0] tag_wdata_o,   // tag written
    input  wire [WAYS*(ADDR_W-$clog2((SIZE_KB*1024)/(4*LINE_WORDS*WAYS))-$clog2(LINE_WORDS)-2)-1:0] tag_rdata_i,   // per-way tag read (one cycle after the read)

    output wire                                                                          [WAYS-1:0] data_en_o,     // per-way data RAM enable (all ways: read; a write: the written way)
    output wire                                                                        [WAYS*4-1:0] data_we_o,     // per-way byte write enable (all 0: read)
    output wire               [($clog2((SIZE_KB*1024)/(4*LINE_WORDS*WAYS))+$clog2(LINE_WORDS))-1:0] data_addr_o,   // {set, word}
    output wire                                                                              [31:0] data_wdata_o,  // word written
    input  wire                                                                       [WAYS*32-1:0] data_rdata_i,  // per-way word read (one cycle after the read)

// APB4 COMPLETER (PCLK = HCLK)
    input  wire                  psel_i,
    input  wire                  penable_i,
    input  wire            [7:0] paddr_i,
    input  wire                  pwrite_i,
    input  wire           [31:0] pwdata_i,
    input  wire            [3:0] pstrb_i,
    input  wire            [2:0] pprot_i,
    input  wire                  psmode_i,
    output wire                  pready_o,
    output wire           [31:0] prdata_o,
    output wire                  pslverr_o,

// CORE / SoC SIDEBAND
    output wire                  wbuf_empty_o,                   // to the core's cache_data_wbuf_empty_i (flop)
    output wire                  snoop_valid_o,                  // snooped store, one cycle (to the I-cache)
    output wire           [31:0] snoop_addr_o,
    output wire                  late_err_o,                     // failed buffered write (none with this memory port)
    input  wire                  clean_req_i,                    // the core's cache_data_clean_req_o (FENCE.I)
    output wire                  clean_ack_o,                    // to the core's cache_data_clean_ack_i
    input  wire                  wfi_clean_i,                    // the core's cache_data_wfi_clean_o (write-back: clean while it sleeps, FEAT.WC_EN)

// PERFORMANCE EVENT
    output wire                  hpm_event_o                     // CTRL.HPM_SEL event, from a flop (to the core's hpm_platform_events_i)
);

// string parameters: 64-bit words, compared with constants of the same width
localparam [63:0] S_LATE     = "LATE";
localparam [63:0] S_REG      = "REG";
localparam        WB_B       = (WRITE_BACK != 0);
localparam        D_HIT_LATE = (HIT_MODE == S_LATE);
localparam        D_HIT_REG  = (HIT_MODE == S_REG);
localparam        D_HIT_MTN  = D_HIT_REG && (MICROTAG_N != 0);   // micro-tags present

// pragma translate_off
generate
    if ((MICROTAG_N != 0) && (MICROTAG_N != 8) && (MICROTAG_N != 16)) begin : CHECK_MICROTAG_N
        initial $fatal(1, "arv_dcache: MICROTAG_N (%0d) must be 0, 8 or 16.", MICROTAG_N);
    end
    if (!D_HIT_LATE && !D_HIT_REG) begin : CHECK_HIT_MODE
        initial $fatal(1, "arv_dcache: HIT_MODE \"%0s\" must be \"LATE\" or \"REG\".", HIT_MODE);
    end
    if ((WRITE_BACK != 0) && (WRITE_BACK != 1)) begin : CHECK_WRITE_BACK
        initial $fatal(1, "arv_dcache: WRITE_BACK (%0d) must be 0 or 1.", WRITE_BACK);
    end
    if ((WAYS != 1) && (WAYS != 2) && (WAYS != 4)) begin : CHECK_WAYS
        initial $fatal(1, "arv_dcache: WAYS (%0d) must be 1, 2 or 4.", WAYS);
    end
    if ((LINE_WORDS != 8) && (LINE_WORDS != 16)) begin : CHECK_LINE_WORDS
        initial $fatal(1, "arv_dcache: LINE_WORDS (%0d) must be 8 or 16.", LINE_WORDS);
    end
    if ((PREFETCH != 0) && (PREFETCH != 1)) begin : CHECK_PREFETCH
        initial $fatal(1, "arv_dcache: PREFETCH (%0d) must be 0 or 1.", PREFETCH);
    end
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "arv_dcache: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
    if ((UC_WINDOWS < 0) || (UC_WINDOWS > 4)) begin : CHECK_UC_WINDOWS
        initial $fatal(1, "arv_dcache: UC_WINDOWS (%0d) must be 0-4.", UC_WINDOWS);
    end
endgenerate
// pragma translate_on

wire ctrl_en;
wire inv_all;
wire wb_mode;
wire [7:0] feat;
wire [2:0] hpm_sel;
wire maint_start;
wire [1:0] maint_op;
wire maint_all;
wire [31:0] maint_addr;
wire [31:0] maint_size;
wire maint_busy;
wire maint_wc;
wire maint_pend;
wire [4:0] ev;
wire late_err_unused;

// the selected event, from a flop: 0 miss, 1 read access, 2 read-stall cycles,
// 3 discard (I) / write-buffer-full stall cycles (D), 4 uncached access
wire [1:0] pf_ev;                                   // PREFETCH: {first use of a prefetched line, prefetch fill started}
wire       wb_ev;                                   // a line write-back accepted (CNT_WB, HPM_SEL 7)
wire hpm_ev_nxt = (hpm_sel == 3'd0) ? ev[1] : (hpm_sel == 3'd1) ? ev[0] : (hpm_sel == 3'd2) ? ev[2] :
                  (hpm_sel == 3'd3) ? ev[3] : (hpm_sel == 3'd4) ? ev[4] : (hpm_sel == 3'd5) ? pf_ev[0] :
                  (hpm_sel == 3'd6) ? pf_ev[1] : wb_ev;
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_hpm_ev (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(hpm_ev_nxt), .q_o(hpm_event_o));

// the clock request: the core's, an APB access, and the edge that clears the event flop
wire core_hclk_en;
assign hclk_en_o = core_hclk_en | psel_i | hpm_event_o;
wire [UC_WINDOWS*32+31:0] win_base;
wire [UC_WINDOWS*32+31:0] win_mask;
wire [UC_WINDOWS:0]       win_en;
wire                      uc_win;

// uncached windows: compared on the address-phase HADDR, registered with the request
reg     uc_win_r;
integer wn;
always @(*) begin
    uc_win_r = 1'b0;
    for (wn = 0; wn < UC_WINDOWS; wn = wn + 1)
        if (win_en[wn] && (((haddr_i ^ win_base[wn*32 +: 32]) & ~win_mask[wn*32 +: 32]) == 32'h0))
            uc_win_r = 1'b1;
end
assign uc_win = uc_win_r;

// PREFETCH: the candidate line overlaps a window
localparam [31:0] LINE_M = 4 * LINE_WORDS - 1;
localparam        PF_B   = (PREFETCH != 0);
// CAP (0x3C, read-only): [0] D side, [2:1] log2 WAYS, [4:3] log2 LINE_WORDS - 2, [7:5] log2 SIZE_KB,
// [9:8] hits (0 LATE, 1 REG with micro-tags, 2 REG without), [11:10] log2 MICROTAG_N - 2 (micro-tags),
// [13:12] write-back (0 none, 2 present), [16:14] UC_WINDOWS, [17] PREFETCH, [18] park yield (LATE),
// [19] uncached alias, [20] WFI clean (write-back builds)
localparam [31:0] CAP_W  = $clog2(WAYS), CAP_L = $clog2(LINE_WORDS) - 2, CAP_S = $clog2(SIZE_KB),
                  CAP_HM = D_HIT_MTN ? 1 : (D_HIT_REG ? 2 : 0), CAP_MT = D_HIT_MTN ? ($clog2(MICROTAG_N) - 2) : 0, CAP_WP = WB_B ? 2 : 0, CAP_UW = UC_WINDOWS;
localparam [31:0] CAP = {11'h0, WB_B, (UC_ALIAS_BIT >= 0), D_HIT_LATE, PF_B, CAP_UW[2:0], CAP_WP[1:0],
                         CAP_MT[1:0], CAP_HM[1:0], CAP_S[2:0], CAP_L[1:0], CAP_W[1:0], 1'b1};
wire [31:0] pf_addr;
reg         pf_uc_r;
integer     wd;
always @(*) begin
    pf_uc_r = 1'b0;
    for (wd = 0; wd < UC_WINDOWS; wd = wd + 1)
        if (win_en[wd] && (((pf_addr ^ win_base[wd*32 +: 32]) & ~win_mask[wd*32 +: 32] & ~LINE_M) == 32'h0))
            pf_uc_r = 1'b1;
end
wire [WAYS-1:0] lock;
wire busy;
wire wbuf_empty;

arv_cache_core #(.SIDE(1), .SIZE_KB(SIZE_KB), .WAYS(WAYS), .LINE_WORDS(LINE_WORDS), .ADDR_W(ADDR_W),
                 .UC_ALIAS_BIT(UC_ALIAS_BIT), .SNOOP_HMASTER(SNOOP_HMASTER),
                 .SNOOP_HMASTER_MASK(SNOOP_HMASTER_MASK), .NOALLOC_HMASTER(NOALLOC_HMASTER),
                 .NOALLOC_HMASTER_MASK(NOALLOC_HMASTER_MASK), .REG_HIT(D_HIT_REG ? 1 : 0), .HIT_MT(D_HIT_REG ? 1 : 0), .MICROTAG_N(D_HIT_REG ? MICROTAG_N : 0),
                 .WB_EN(WB_B ? 1 : 0),
                 .PARK_YIELD(D_HIT_LATE ? 1 : 0),
                 .PREFETCH(PF_B ? 1 : 0), .ASYNC_RST_EN(ASYNC_RST_EN)) u_core (
    .hclk_i         ( hclk_i         ),
    .hrst_n_i       ( hrst_n_i       ),
    .porst_n_i      ( porst_n_i      ),
    .hclk_en_o      ( core_hclk_en   ),
    .hsel_i         ( hsel_i         ),
    .haddr_i        ( haddr_i        ),
    .htrans_i       ( htrans_i       ),
    .hsize_i        ( hsize_i        ),
    .hwrite_i       ( hwrite_i       ),
    .hmaster_i      ( hmaster_i      ),
    .hwdata_i       ( hwdata_i       ),
    .hready_i       ( hready_i       ),
    .hreadyout_o    ( hreadyout_o    ),
    .hrdata_o       ( hrdata_o       ),
    .hresp_o        ( hresp_o        ),
    .mreq_valid_o   ( mreq_valid_o   ),
    .mreq_ready_i   ( mreq_ready_i   ),
    .mreq_addr_o    ( mreq_addr_o    ),
    .mreq_len_o     ( mreq_len_o     ),
    .mreq_write_o   ( mreq_write_o   ),
    .mreq_wrap_o    ( mreq_wrap_o    ),
    .mwvalid_o      ( mwvalid_o      ),
    .mwready_i      ( mwready_i      ),
    .mwdata_o       ( mwdata_o       ),
    .mwstrb_o       ( mwstrb_o       ),
    .mrvalid_i      ( mrvalid_i      ),
    .mrdata_i       ( mrdata_i       ),
    .mrlast_i       ( mrlast_i       ),
    .mrerr_i        ( mrerr_i        ),
    .mrtrunc_o      ( mrtrunc_o      ),
    .tag_en_o       ( tag_en_o       ),
    .tag_we_o       ( tag_we_o       ),
    .tag_addr_o     ( tag_addr_o     ),
    .tag_wdata_o    ( tag_wdata_o    ),
    .tag_rdata_i    ( tag_rdata_i    ),
    .data_en_o      ( data_en_o      ),
    .data_we_o      ( data_we_o      ),
    .data_addr_o    ( data_addr_o    ),
    .data_wdata_o   ( data_wdata_o   ),
    .data_rdata_i   ( data_rdata_i   ),
    .ctrl_en_i      ( ctrl_en        ),
    .inv_all_i      ( inv_all        ),
    .lock_i         ( lock           ),
    .uc_win_i       ( uc_win         ),
    .busy_o         ( busy           ),
    .maint_start_i  ( maint_start    ),
    .maint_op_i     ( maint_op       ),
    .maint_all_i    ( maint_all      ),
    .maint_addr_i   ( maint_addr     ),
    .maint_size_i   ( maint_size     ),
    .maint_busy_o   ( maint_busy     ),
    .maint_wc_o     ( maint_wc       ),
    .maint_pend_i   ( maint_pend     ),
    .ev_o           ( ev             ),
    .wbuf_empty_o   ( wbuf_empty     ),
    .wb_mode_i      ( WB_B & wb_mode ),
    .clean_req_i    ( clean_req_i    ),
    .clean_ack_o    ( clean_ack_o    ),
    .wfi_clean_i    ( wfi_clean_i    ),
    .wc_en_i        ( feat[3]        ),
    .fs_en_i        ( feat[0]        ),
    .py_en_i        ( feat[1]        ),
    .pf_en_i        ( feat[2]        ),
    .pf_addr_o      ( pf_addr        ),
    .pf_ev_o        ( pf_ev          ),
    .pf_uc_i        ( pf_uc_r        ),
    .wb_ev_o        ( wb_ev          ),
    .discard_i      ( 1'b0           ),
    .inval_i        ( 1'b0           ),
    .snoop_valid_i  ( 1'b0           ),
    .snoop_addr_i   ( 32'h0          ),
    .snoop_valid_o  ( snoop_valid_o  ),
    .snoop_addr_o   ( snoop_addr_o   )
);

assign wbuf_empty_o = wbuf_empty;
// the memory port carries no write response: a buffered write cannot fail
assign late_err_o   = 1'b0;

arv_cache_apb #(.WAYS(WAYS), .UC_WINDOWS(UC_WINDOWS), .WB_SEL(WB_B ? 1 : 0), .IS_D(1), .PFC_SEL(PF_B ? 1 : 0), .WBC_SEL(WB_B ? 1 : 0), .CAP(CAP), .SU_MODE_EN(SU_MODE_EN),
                .FEAT_SEL({4'h0, WB_B, PF_B, D_HIT_LATE, 1'b1}),
                .FEAT_RST({5'h0, PF_B, D_HIT_LATE, 1'b1}),   // (every present feature on at reset, WC_EN off)
                .ASYNC_RST_EN(ASYNC_RST_EN)) u_apb (
    .clk_i          ( hclk_i         ),
    .rst_n_i        ( hrst_n_i       ),
    .psel_i         ( psel_i         ),
    .penable_i      ( penable_i      ),
    .paddr_i        ( paddr_i        ),
    .pwrite_i       ( pwrite_i       ),
    .pwdata_i       ( pwdata_i       ),
    .pstrb_i        ( pstrb_i        ),
    .pprot_i        ( pprot_i        ),
    .psmode_i       ( psmode_i       ),
    .pready_o       ( pready_o       ),
    .prdata_o       ( prdata_o       ),
    .pslverr_o      ( pslverr_o      ),
    .ctrl_en_o      ( ctrl_en        ),
    .wb_mode_o      ( wb_mode        ),
    .feat_o         ( feat           ),
    .hpm_sel_o      ( hpm_sel        ),
    .maint_start_o  ( maint_start    ),
    .maint_op_o     ( maint_op       ),
    .maint_all_o    ( maint_all      ),
    .maint_addr_o   ( maint_addr     ),
    .maint_size_o   ( maint_size     ),
    .maint_busy_i   ( maint_busy     ),
    .maint_wc_i     ( maint_wc       ),
    .maint_pend_o   ( maint_pend     ),
    .late_err_i     ( 1'b0           ),
    .late_addr_i    ( 32'h0          ),
    .late_err_o     ( late_err_unused ),
    .cnt_ev_i       ( {wb_ev, pf_ev, ev[3:0]} ),
    .inv_all_o      ( inv_all        ),
    .lock_o         ( lock           ),
    .win_base_o     ( win_base       ),
    .win_mask_o     ( win_mask       ),
    .win_en_o       ( win_en         ),
    .wbuf_empty_i   ( wbuf_empty         ),
    .busy_i         ( busy           )
);

wire top_unused = (|hprot_i) | (|pf_addr) | wb_mode | (|feat[7:4]) | late_err_unused | win_en[UC_WINDOWS] | (|win_base[UC_WINDOWS*32 +: 32]) | (|win_mask[UC_WINDOWS*32 +: 32]);

endmodule
`default_nettype wire
