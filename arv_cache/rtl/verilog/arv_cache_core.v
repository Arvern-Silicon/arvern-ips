//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_cache_core
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_cache_core.v
// Module Description : Shared core of arv_icache and arv_dcache.
//                        + AHB-Lite subordinate: tags and data of every way
//                          read in the address phase, hit from the tag
//                          compare in the data phase (0 wait states), the
//                          word through a one-hot way mux
//                        + 1, 2 or 4 ways: invalid ways filled first, then
//                          one LRU bit (2 ways) or tree pseudo-LRU (4 ways);
//                          locked ways are never victims
//                        + blocking miss: wrapping line fill (critical word
//                          first) on the memory port, every word written to
//                          the data RAM as it arrives, then the requested
//                          word read back from the RAM
//                        + uncached accesses (cache disabled, alias bit,
//                          D-side debug misses): one-word requests
//                        + I-side (SIDE=0): discard notice, invalidate-all
//                          pulse, snoop invalidate; writes answer ERROR;
//                          HIT_MT: micro-tags of the last lines used,
//                          compared in the address phase, give the hit from a
//                          flop; otherwise one wait state for the registered
//                          tag compare
//                        + D-side (SIDE=1): write-through, no write-allocate;
//                          every store goes through the write buffer, a
//                          store hit also updates the data RAM through a
//                          parked word (loads take its bytes meanwhile);
//                          misses and uncached loads wait for the buffer
//                        + D-side WB_EN: write-back mode (wb_mode_i) with
//                          write-allocate and dirty bits; a dirty victim is
//                          copied into a one-line write-back buffer before
//                          its fill and written back after it; the
//                          maintenance walker writes dirty lines back and
//                          holds the AHB side meanwhile (a transfer waiting
//                          for it re-reads its tag and word); it also serves
//                          INV_ALL, the FENCE.I clean handshake and, after a
//                          hart reset, the write-back of dirty lines
//                        + valid bits in flops; the read words owed by the
//                          memory port and the write buffer on the power-on
//                          reset
//----------------------------------------------------------------------------
`default_nettype none

module  arv_cache_core #(
    parameter               SIDE           = 0,           // 0: I-cache, 1: D-side
    parameter               SIZE_KB        = 16,          // capacity in KB
    parameter               WAYS           = 1,           // associativity (1, 2, 4)
    parameter               LINE_WORDS     = 8,           // words per line (4, 8, 16)
    parameter               ADDR_W         = 32,          // address bits compared
    parameter               UC_ALIAS_BIT   = -1,          // HADDR bit marking the uncached alias (-1: none)
    parameter         [3:0] FETCH_HMASTER  = 4'h0,        // I-side: HMASTER of the core's fetch port
    parameter         [3:0] SNOOP_HMASTER  = 4'h9,        // D-side: HMASTER of snooped stores (debug SBA)
    parameter         [3:0] SNOOP_HMASTER_MASK = 4'hF,    // D-side: bits of HMASTER compared
    parameter         [3:0] NOALLOC_HMASTER = 4'h0,       // D-side: HMASTER of a manager served without allocating, no snoop
    parameter         [3:0] NOALLOC_HMASTER_MASK = 4'h0,  // D-side: its bits compared (0: no such manager)
    parameter               REG_HIT        = 0,           // D-side: 1 = hit registered, HREADYOUT from flops (one wait state per load)
    parameter               WB_EN          = 0,           // D-side: 1 = write-back capable (dirty bits, write-back buffer)
    parameter               HIT_MT         = 0,           // 1 = micro-tag hit (HREADYOUT from flops); D-side with REG_HIT
    parameter               MICROTAG_N     = 4,           // micro-tags (4, 8, 16; 0: HIT_MT with none, every hit registered)
    parameter               PARK_YIELD     = 0,           // D-side LATE: 1 = a parked store word yields the data RAM to loads (py_en_i)
    parameter               PREFETCH       = 0,           // 1: next-line prefetch into the cache (pf_en_i)
    parameter               ASYNC_RST_EN   = 1            // Reset style: 1=async active-low reset, 0=synchronous reset
) (
    input  wire                  hclk_i,                  // clock
    input  wire                  hrst_n_i,                // hart / system reset: AHB side, tags state
    input  wire                  porst_n_i,               // power-on reset: memory-port bookkeeping, write buffer
    output wire                  hclk_en_o,               // clock request

// AHB-LITE SUBORDINATE
    input  wire                  hsel_i,
    input  wire           [31:0] haddr_i,
    input  wire            [1:0] htrans_i,
    input  wire            [2:0] hsize_i,
    input  wire                  hwrite_i,
    input  wire            [3:0] hmaster_i,
    input  wire           [31:0] hwdata_i,
    input  wire                  hready_i,
    output wire                  hreadyout_o,
    output wire           [31:0] hrdata_o,
    output wire                  hresp_o,

// MEMORY PORT
    output wire                  mreq_valid_o,
    input  wire                  mreq_ready_i,
    output wire     [ADDR_W-3:0] mreq_addr_o,
    output wire            [4:0] mreq_len_o,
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
    output wire                  mrtrunc_o,               // truncate hint: the read's words still owed are not needed

// CACHE MEMORIES (per way one tag RAM and one data RAM, outside the IP)
    output wire       [WAYS-1:0] tag_en_o,                // per-way tag RAM enable (all ways: read; a write: the written way)
    output wire       [WAYS-1:0] tag_we_o,                // per-way write enable (0: read)
    output wire [$clog2((SIZE_KB*1024)/(4*LINE_WORDS*WAYS))-1:0] tag_addr_o, // set
    output wire [(ADDR_W-$clog2((SIZE_KB*1024)/(4*LINE_WORDS*WAYS))-$clog2(LINE_WORDS)-2)-1:0] tag_wdata_o, // tag written
    input  wire [WAYS*(ADDR_W-$clog2((SIZE_KB*1024)/(4*LINE_WORDS*WAYS))-$clog2(LINE_WORDS)-2)-1:0] tag_rdata_i, // per-way tag read (one cycle after the read)
    output wire       [WAYS-1:0] data_en_o,               // per-way data RAM enable (all ways: read; a write: the written way)
    output wire     [WAYS*4-1:0] data_we_o,               // per-way byte write enable (all 0: read)
    output wire [($clog2((SIZE_KB*1024)/(4*LINE_WORDS*WAYS))+$clog2(LINE_WORDS))-1:0] data_addr_o, // {set, word}
    output wire           [31:0] data_wdata_o,            // word written
    input  wire    [WAYS*32-1:0] data_rdata_i,            // per-way word read (one cycle after the read)

// CONTROL / STATUS (registers)
    input  wire                  ctrl_en_i,               // cache enabled
    input  wire                  inv_all_i,               // invalidate every line (pulse)
    input  wire       [WAYS-1:0] lock_i,                  // locked ways: never replaced
    input  wire                  uc_win_i,                // D-side: the address-phase HADDR is in an uncached window
    output wire                  busy_o,                  // a miss or uncached access in progress
    input  wire                  maint_start_i,           // maintenance command (one cycle)
    input  wire            [1:0] maint_op_i,              // 1 invalidate, 2 clean, 3 flush
    input  wire                  maint_all_i,             // the whole cache
    input  wire           [31:0] maint_addr_i,            // range start (byte address)
    input  wire           [31:0] maint_size_i,            // range length (bytes)
    output wire                  maint_busy_o,
    output wire                  maint_wc_o,              // D-side WB_EN: the walk busy (or its tail) is a WFI clean
    input  wire                  maint_pend_i,            // a maintenance command waits for that walk to stop
    output wire            [4:0] ev_o,                    // this cycle: {uncached, discard (I) / store waits (D), read stall, fill started, read done}
    output wire                  wbuf_empty_o,            // D-side: no buffered write, no write-back pending (flops)
    input  wire                  wb_mode_i,               // D-side WB_EN: cached stores are write-back
    input  wire                  clean_req_i,             // D-side: FENCE.I clean request (four-phase)
    output wire                  clean_ack_o,             // D-side: clean done (held while the request is)
    input  wire                  wfi_clean_i,             // D-side WB_EN: the core sleeps in WFI (cache_data_wfi_clean_o)
    input  wire                  wc_en_i,                 // D-side WB_EN: clean while the core sleeps (FEAT.WC_EN)
    input  wire                  fs_en_i,                 // streaming fills enabled (FEAT.FS_EN)
    input  wire                  py_en_i,                 // PARK_YIELD: parked word yields to loads (FEAT.PY_EN)
    input  wire                  pf_en_i,                 // PREFETCH: prefetch enabled (FEAT.PF_EN)
    output wire           [31:0] pf_addr_o,               // PREFETCH: byte address of the candidate line
    output wire            [1:0] pf_ev_o,                 // ... this cycle: {first use of a table line, prefetch fill started}
    output wire                  wb_ev_o,                 // WB_EN: a line write-back accepted by the memory port, this cycle
    input  wire                  pf_uc_i,                 // ... which overlaps an uncached window

// I-SIDE SIDEBAND
    input  wire                  discard_i,               // core's discard notice
    input  wire                  inval_i,                 // FENCE.I invalidate (pulse)
    input  wire                  snoop_valid_i,           // invalidate the set of snoop_addr_i
    input  wire           [31:0] snoop_addr_i,

// D-SIDE SIDEBAND
    output wire                  snoop_valid_o,           // a snooped store (one cycle)
    output wire           [31:0] snoop_addr_o
);

//=============================================================================
// 1)  PARAMETERS
//=============================================================================

localparam OFF_W   = $clog2(LINE_WORDS);
localparam SETS    = (SIZE_KB * 1024) / (4 * LINE_WORDS * WAYS);
localparam IDX_W   = $clog2(SETS);
localparam TAG_W   = ADDR_W - IDX_W - OFF_W - 2;
localparam DATA_AW = IDX_W + OFF_W;
localparam MAW     = ADDR_W - 2;
localparam IS_D    = (SIDE != 0);
localparam UC_ALIAS_EN = (UC_ALIAS_BIT >= 0);
localparam UC_BIT  = UC_ALIAS_EN ? UC_ALIAS_BIT : 0;
localparam PB      = (WAYS == 4) ? 3 : 1;               // replacement bits per set
localparam [31:0]  SETS_32 = SETS;
localparam [IDX_W:0] SETS_N = SETS_32[IDX_W:0];         // set count, IDX_W+1 bits

// pragma translate_off
generate
    if ((LINE_WORDS != 4) && (LINE_WORDS != 8) && (LINE_WORDS != 16)) begin : CHECK_LINE
        initial $fatal(1, "arv_cache_core: LINE_WORDS (%0d) must be 4, 8 or 16.", LINE_WORDS);
    end
    if ((WAYS != 1) && (WAYS != 2) && (WAYS != 4)) begin : CHECK_WAYS
        initial $fatal(1, "arv_cache_core: WAYS (%0d) must be 1, 2 or 4.", WAYS);
    end
    if ((SETS < 2) || ((1 << IDX_W) != SETS)) begin : CHECK_SETS
        initial $fatal(1, "arv_cache_core: SIZE_KB (%0d) gives %0d sets: must be a power of 2, at least 2.", SIZE_KB, SETS);
    end
    if ((ADDR_W < 16) || (ADDR_W > 32) || (TAG_W < 1)) begin : CHECK_ADDR
        initial $fatal(1, "arv_cache_core: ADDR_W (%0d) must be 16..32 and leave a tag.", ADDR_W);
    end
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "arv_cache_core: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
    if (UC_ALIAS_BIT > 31) begin : CHECK_ALIAS
        initial $fatal(1, "arv_cache_core: UC_ALIAS_BIT (%0d) must be -1..31.", UC_ALIAS_BIT);
    end
endgenerate
// pragma translate_on

localparam [3:0] S_IDLE  = 4'd0,   // data phase judged from the tag compare
                 S_WAIT  = 4'd1,   // miss: wait for the port (and the D-side buffer)
                 S_FREQ  = 4'd2,   // line-fill request offered
                 S_FILL  = 4'd3,   // fill words arriving
                 S_RPL   = 4'd4,   // requested word read back from the RAM
                 S_DONE  = 4'd5,   // transfer completes with the RAM output
                 S_UREQ  = 4'd6,   // uncached read request offered
                 S_UWAIT = 4'd7,   // uncached word awaited
                 S_ERR1  = 4'd8,   // ERROR, first cycle
                 S_ERR2  = 4'd9,   // ERROR, second cycle
                 S_DREG  = 4'd10,  // D-side REG_HIT: registered hit, the load completes from the held RAM output
                 S_EVICT = 4'd11,  // WB_EN: dirty victim copied to the write-back buffer
                 S_MHOLD = 4'd12,  // WB_EN: transfer held while the maintenance walker runs
                 S_RRD   = 4'd13,  // its tag and word read again
                 S_FWAIT = 4'd14,  // waits for the fill buffer to end, then S_RRD
                 S_RESP  = 4'd15;  // completes with the word captured from the port

//=============================================================================
// 2)  DECLARATIONS
//=============================================================================

wire                 aph;
wire                 aph_rd;
wire                 read_presented;
wire           [3:0] st;
reg            [3:0] st_nxt;
wire                 st_idle, st_wait, st_freq, st_fill, st_rpl, st_done, st_ureq, st_uwait, st_err1, st_err2, st_dreg;
wire                 st_evict, st_mhold, st_rrd;
wire                 st_resp;
wire                 rd_fb;                             // the transfer completes from the fill buffer
wire          [31:0] rsp_data;                          // the word captured from the port
wire                 rsp_err;                           // ... it came with mrerr_i
wire                 rrd_ram;                           // S_RRD re-reads the held transfer's tag and word
localparam           WBE = IS_D && (WB_EN != 0);        // write-back capable
wire                 wbc;                               // the registered store is a cached write-back store
wire                 m_excl;                            // WB_EN: the walker holds the AHB side
wire                 m_walk;                            // WB_EN: a walk in progress or pending
wire                 own;                               // WB_EN: the walker may use the RAMs this cycle
wire                 wc_clk;                            // WB_EN: a WFI clean is wanted (the clock must run)
wire      [WAYS-1:0] dirty_set;                         // dirty bits of set q_idx
wire                 ev_dirty;                          // the chosen victim is dirty
wire                 cp_start;                          // copy a line to the write-back buffer
wire                 mc_na;                             // WB_EN: the walk copies a line, but for an address phase
wire                 cp_ev;                             // WB_EN: a miss copies its dirty victim
wire                 cp_rd_na;                          // the copy reads the data RAM, but for an address-phase read
wire     [IDX_W-1:0] cp_idx_nxt;
wire      [WAYS-1:0] cp_way_nxt;
wire                 cp_v;                              // copy in progress
wire                 cp_rd;                             // copy: a data RAM read this cycle
wire     [IDX_W-1:0] cp_idx;
wire     [OFF_W:0]   cp_k;                              // copy: next word to read
wire                 cp_done;
wire                 wbb_v;                             // write-back buffer holds a line
wire                 wbb_offer;                         // its write request on the port
wire                 wbb_stream;                        // its later words on the port
wire       [MAW-1:0] wbb_addr;
wire          [31:0] wbb_word;
wire                 m_busy;
wire     [IDX_W-1:0] m_idx;
wire                 m_clr;
wire                 m_kill;
wire                 m_all_now;
wire                 wb_dirty_set;                      // a dirty bit set this cycle (park_load of a write-back store)
wire                 alloc_ok;                          // the last fill validated its line
wire                 fill_ok;                           // the fill ends and validates its line
wire [WAYS*SETS-1:0] dirty_bits;                        // way w, set i: bit w*SETS+i (power-on reset)
localparam           RH = IS_D && (REG_HIT != 0);       // registered D-side hit
localparam           MT = (HIT_MT != 0) && (!IS_D || (REG_HIT != 0)); // micro-tag fast path (micro-tags when MICROTAG_N > 0)
localparam           MTN = MT && (MICROTAG_N > 0);      // ... micro-tags present
localparam           PY = IS_D && !RH && (PARK_YIELD != 0); // parked word yields the data RAM to loads
wire      [WAYS-1:0] hit_wq;                            // registered hit way (REG_HIT, MICROTAG)
wire      [WAYS-1:0] hit_w_eff;                         // way of the hit judged this cycle
wire                 hit_eff;
wire                 mt_hit_q;                          // MICROTAG: the address phase matched a micro-tag
wire      [WAYS-1:0] mt_way_q;
wire                 mt_clr;                            // MICROTAG: every micro-tag cleared
localparam           PF = (PREFETCH != 0);                  // next-line prefetch into the cache
wire                 pf_start;                          // a prefetch fill through the buffer starts
wire                 pf_on_a;                           // ... with the address phase on its line (on the buffer)
wire                 pf_on_s;                           // ... with the address phase on its set (micro-tag hit masked)
wire                 pf_rd;                             // ... may read the candidate's tags (no address phase)
wire                 pf_clk;                            // ... has work pending (clock request)
wire     [IDX_W-1:0] pf_idx;                            // candidate set
wire     [TAG_W-1:0] pf_tag;                            // candidate tag
wire      [WAYS-1:0] pf_vic;                            // victim in the candidate set
wire          [31:0] pf_idx_x;                          // pf_idx, integer width
wire                 pf_offer;                          // its request on the port
wire       [MAW-1:0] pf_addr;                           // ... word address
wire                 freq_acc;                          // the fill starts (request accepted, or from the buffer)
wire                 hit_q;                             // REG_HIT: hit of the load in its first data-phase cycle
wire                 rd_first;                          // a load's first data-phase cycle (REG_HIT)
wire                 rd_lost;                           // LATE: the load's address-phase RAM read gave way to a parked store

wire          [31:0] q_addr;
wire          [31:0] q_maddr;                           // q_addr towards memory: the alias bit cleared
wire                 q_write;
wire           [1:0] q_size;
wire           [3:0] q_master;
wire                 q_uc;
wire                 uc_nxt;
wire                 dph_v;
wire                 dph_v_nxt;
wire                 dph_done;
wire                 q_fetch;
wire                 q_snoop;
wire                 q_noalloc;

wire     [IDX_W-1:0] a_idx;
wire     [OFF_W-1:0] a_word;
wire     [IDX_W-1:0] q_idx;
wire     [OFF_W-1:0] q_word;
wire     [TAG_W-1:0] q_tag;
wire          [31:0] q_idx_x;                           // index, integer width (bit-vector offsets)

wire [WAYS*TAG_W-1:0] tag_rdata;
wire    [WAYS*32-1:0] data_rdata;
wire      [WAYS-1:0] tag_we;
wire     [IDX_W-1:0] tag_addr;
wire    [WAYS*4-1:0] data_we;
wire   [DATA_AW-1:0] data_addr;
wire          [31:0] data_wdata;

wire [WAYS*SETS-1:0] valid;                             // way w, set i: bit w*SETS+i
wire [WAYS*SETS-1:0] valid_nxt;
wire      [WAYS-1:0] hit_w;
wire                 hit;
wire      [WAYS-1:0] set_valid;                         // valid bits of set q_idx
wire      [WAYS-1:0] vic;                               // victim way (one-hot), chosen when the fill starts
wire      [WAYS-1:0] vic_nxt;
wire                 all_locked;
wire   [SETS*PB-1:0] plru;
reg    [SETS*PB-1:0] plru_nxt;
wire      [PB-1:0]   plru_set;
reg       [WAYS-1:0] touch_w;                           // way used this cycle (replacement update)
wire      [WAYS-1:0] rd_sel;                            // way of the read data
reg           [31:0] way_word;
wire      [WAYS-1:0] park_way;
wire      [WAYS-1:0] park_way_d;                        // way of the store parked now
wire                 discard;
wire                 req_offered;                       // a request is on the port, not yet accepted
wire                 req_withdraw;                      // discard before the fill / uncached request was offered
wire                 req_abandon;                       // discard after it was offered: held until accepted
wire                 hold_v;
wire                 hold_v_nxt;
wire                 hold_eff;                          // a held read on the port (hold_v, or one just vanished)
wire                 rd_off;                            // a demand or prefetch read on the port (not held)
wire                 rd_off_q;                          // ... offered last cycle and not accepted
wire       [MAW-1:0] hold_addr;
wire           [4:0] hold_len;
wire                 hold_wrap;
wire                 wb_head_snp;

wire     [OFF_W-1:0] beat_word;
wire     [OFF_W-1:0] beat_word_nxt;
wire                 beat;
wire                 fill_last;
wire                 fill_err;
wire                 fill_err_nxt;
wire                 req_err;
wire                 req_err_nxt;
wire                 fill_kill;
wire                 fill_kill_nxt;
wire                 clear_all;
wire                 snoop_clr;
wire     [IDX_W-1:0] snoop_idx;

wire           [4:0] rd_owed;
wire           [4:0] rd_owed_nxt;
wire                 rd_acc;
wire           [4:0] req_len;

wire                 wb_empty;
wire                 wb_full;
wire                 wb_push;
wire        [MAW-1:0] wb_head_addr;
wire          [31:0] wb_head_data;
wire           [3:0] wb_head_strb;
wire                 wb_pop;
wire                 drain_valid;
wire           [3:0] q_strb;

wire                 park_v;
wire                 park_v_nxt;
wire                 park_load;
wire                 park_wr;
wire                 park_go;                           // the parked word may be written (flops only)
wire                 park_defer;                        // ... but not in a load's address-phase read cycle
wire       [MAW-1:0] park_waddr;
wire          [31:0] park_data;
wire           [3:0] park_strb;
wire           [3:0] fwd_mask;
wire           [3:0] fwd_mask_nxt;
wire          [31:0] fwd_lane;
wire          [31:0] ram_word;

reg                  hr_base;                           // HREADYOUT with the tag compare taken as a miss
reg                  hr_use;                            // ... and 1 where a hit completes the transfer
wire                 hreadyout;
reg                  hresp;

// fill buffer
wire                 fb_v;                              // the buffer holds a line not yet committed
wire                 fb_fill;                           // its words still arriving
wire     [IDX_W-1:0] fb_idx;                            // its set
wire     [TAG_W-1:0] fb_tag;                            // its tag
wire                 fbh_q;                             // the registered transfer is on the buffered line
wire                 fb_arr_q;                          // ... and its word has arrived
wire          [31:0] fb_word_q;                         // ... that word
wire                 fb_dead;                           // ... and it will not be served from the buffer
wire                 fs_start;                          // a fill through the buffer starts
wire                 fs_commit;                         // the buffered line is written to the tag RAM and validated
wire                 vp;                                // the committed line's valid bit is set this cycle
wire     [IDX_W-1:0] vp_idx;                            // ... its set
wire      [WAYS-1:0] vp_way;                            // ... its way
wire     [OFF_W-1:0] drain_k;                           // ... its word index
wire          [31:0] drain_word;                        // ... its value
wire                 ram_free_na;                       // ... but for an address-phase read
wire     [IDX_W-1:0] fl_idx;                            // set of the fill in progress (buffer or blocking)
wire                 st_fwait;

//=============================================================================
// 3)  ADDRESS PHASE
//=============================================================================

assign aph            = hsel_i & hready_i & htrans_i[1];
assign aph_rd         = aph & ~hwrite_i;
assign read_presented = hsel_i & htrans_i[1] & ~hwrite_i;

generate
if (UC_ALIAS_EN) begin : g_alias
    assign uc_nxt = ~ctrl_en_i | haddr_i[UC_BIT] | uc_win_i;
end else begin : g_no_alias
    assign uc_nxt = ~ctrl_en_i | uc_win_i;
end
endgenerate

arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_q_addr (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph), .d_i(haddr_i),     .q_o(q_addr));
arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_q_write (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph), .d_i(hwrite_i),    .q_o(q_write));
arv_ipdff #(.WIDTH(2),  .ARST_EN(ASYNC_RST_EN)) u_q_size (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph), .d_i(hsize_i[1:0]), .q_o(q_size));
arv_ipdff #(.WIDTH(4),  .ARST_EN(ASYNC_RST_EN)) u_q_master (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph), .d_i(hmaster_i),   .q_o(q_master));
arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_q_uc (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph), .d_i(uc_nxt),      .q_o(q_uc));

assign dph_done  = dph_v & hreadyout;
assign dph_v_nxt = aph | (dph_v & ~dph_done);
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_dph_v (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(dph_v_nxt), .q_o(dph_v));

assign a_idx   = haddr_i[OFF_W+2 +: IDX_W];
assign a_word  = haddr_i[2 +: OFF_W];
assign q_idx   = q_addr[OFF_W+2 +: IDX_W];
assign q_word  = q_addr[2 +: OFF_W];
assign q_tag   = q_addr[ADDR_W-1 -: TAG_W];
assign q_idx_x = {{(32-IDX_W){1'b0}}, q_idx};

assign q_maddr   = UC_ALIAS_EN ? (q_addr & ~(32'h1 << UC_BIT)) : q_addr;

assign q_fetch   = (q_master == FETCH_HMASTER);
assign q_snoop   = IS_D & ((q_master & SNOOP_HMASTER_MASK) == (SNOOP_HMASTER & SNOOP_HMASTER_MASK));
// a second class (a DMA on the data bus): never allocates, written through, but no snoop of the I-cache
wire   q_na2     = IS_D & (NOALLOC_HMASTER_MASK != 4'h0) & ((q_master & NOALLOC_HMASTER_MASK) == (NOALLOC_HMASTER & NOALLOC_HMASTER_MASK));
assign q_noalloc = q_uc | q_snoop | q_na2 | all_locked; // served without allocating a line

// byte strobes of the registered transfer
assign q_strb  = (q_size == 2'b00) ? (4'b0001 << q_addr[1:0]) :
                 (q_size == 2'b01) ? (q_addr[1] ? 4'b1100 : 4'b0011) : 4'b1111;

//=============================================================================
// 4)  STATE
//=============================================================================

assign st_idle  = (st == S_IDLE);
assign st_wait  = (st == S_WAIT);
assign st_freq  = (st == S_FREQ);
assign st_fill  = (st == S_FILL);
assign st_rpl   = (st == S_RPL);
assign st_done  = (st == S_DONE);
assign st_ureq  = (st == S_UREQ);
assign st_uwait = (st == S_UWAIT);
assign st_err1  = (st == S_ERR1);
assign st_err2  = (st == S_ERR2);
assign st_dreg  = (st == S_DREG);
assign st_evict = (st == S_EVICT);
assign st_mhold = (st == S_MHOLD);
assign st_rrd   = (st == S_RRD);
assign st_fwait = (st == S_FWAIT);
assign st_resp  = (st == S_RESP);
assign wbc      = WBE & wb_mode_i & ~q_noalloc;

assign discard  = (~IS_D) & discard_i & dph_v & q_fetch;

// a request, once offered, is held until accepted; one not offered yet is
// withdrawn by a discard
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_req_offered (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(mreq_valid_o & ~mreq_ready_i), .q_o(req_offered));
assign req_withdraw = (st_freq | st_ureq) & discard & ~req_offered;
assign req_abandon  = (st_freq | st_ureq) & discard &  req_offered;

// a read once offered stays on the port until accepted, whatever happens to its
// owner: the fields of the read on the port are copied every cycle (power-on
// reset); a read that leaves the port unaccepted (an abandoned fetch, or the hart
// reset clearing its state) is then held from the copy, the transfer completes
// and its words are dropped
assign hold_eff   = hold_v | (rd_off_q & ~rd_off);
assign hold_v_nxt = (req_abandon | hold_eff) & ~mreq_ready_i;
arv_ipdff #(.WIDTH(1),   .ARST_EN(ASYNC_RST_EN)) u_hold_v (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(1'b1),        .d_i(hold_v_nxt),         .q_o(hold_v));
arv_ipdff #(.WIDTH(1),   .ARST_EN(ASYNC_RST_EN)) u_rd_off_q (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(1'b1),        .d_i(rd_off & ~hold_eff & ~mreq_ready_i), .q_o(rd_off_q));
arv_ipdff #(.WIDTH(MAW), .ARST_EN(ASYNC_RST_EN)) u_hold_addr (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(rd_off & ~hold_eff), .d_i(mreq_addr_o),    .q_o(hold_addr));
arv_ipdff #(.WIDTH(5),   .ARST_EN(ASYNC_RST_EN)) u_hold_len (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(rd_off & ~hold_eff), .d_i(mreq_len_o),     .q_o(hold_len));
arv_ipdff #(.WIDTH(1),   .ARST_EN(ASYNC_RST_EN)) u_hold_wrap (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(rd_off & ~hold_eff), .d_i(mreq_wrap_o),    .q_o(hold_wrap));
genvar gw;
generate
for (gw = 0; gw < WAYS; gw = gw + 1) begin : g_hit
    assign set_valid[gw] = valid[gw*SETS + q_idx_x];
    assign dirty_set[gw] = dirty_bits[gw*SETS + q_idx_x];
    assign hit_w[gw]     = set_valid[gw] & (tag_rdata[gw*TAG_W +: TAG_W] == q_tag) & ~q_uc;
end
endgenerate
assign hit = |hit_w;

assign rd_first = RH & st_idle & dph_v & ~q_write;
generate
if (RH || MT) begin : g_reg_hit
    // the hit and its way, judged in the first data-phase cycle (an invalidation
    // after it does not change the transfer's outcome)
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_hit_q (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(st_idle & dph_v), .d_i(hit),   .q_o(hit_q));
    arv_ipdff #(.WIDTH(WAYS), .ARST_EN(ASYNC_RST_EN)) u_hit_wq (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(st_idle & dph_v), .d_i(hit_w), .q_o(hit_wq));
end else begin : g_late_hit
    assign hit_q  = 1'b0;
    assign hit_wq = {WAYS{1'b0}};
end
endgenerate
// (a micro-tag hit is a read: a D-side store is judged from the tag compare)
wire   mt_rd     = MT & st_idle & ~(IS_D & q_write);
assign hit_eff   = st_dreg ? hit_q  : (mt_rd ? mt_hit_q : hit);
assign hit_w_eff = st_dreg ? hit_wq : (mt_rd ? mt_way_q : hit_w);
wire   hit_eff_unused = hit_eff | (|hit_w_eff);          // (read by the write-back park logic and HRDATA only)

// read words owed by the memory port (power-on reset): no request while any
assign rd_acc       = mreq_valid_o & mreq_ready_i & ~mreq_write_o;
assign req_len      = st_freq ? ((LINE_WORDS == 16) ? 5'd0 : LINE_WORDS[4:0]) : 5'd1;
// (a read ends at its last word: a truncated one before its length)
assign rd_owed_nxt  = (rd_acc ? ((mreq_len_o == 5'd0) ? 5'd16 : mreq_len_o) : 5'd0) +
                      ((mrvalid_i & mrlast_i) ? 5'd0 : (rd_owed - {4'd0, mrvalid_i}));
arv_ipdff #(.WIDTH(5), .ARST_EN(ASYNC_RST_EN)) u_rd_owed (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(1'b1), .d_i(rd_owed_nxt), .q_o(rd_owed));

// truncate hint (power-on reset): raised while words are owed that no read uses (a killed or
// discarded fill, a discarded uncached read, a hart reset), held to the last word; low for a
// cycle before the next read
wire   rd_live  = st_fill | (fb_fill & ~fill_kill) | st_uwait;      // (in S_FILL the transfer waits for words)
wire   trunc_q, trunc_lo_q;
arv_ipdff #(.WIDTH(2), .ARST_EN(ASYNC_RST_EN)) u_trunc (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(1'b1),
                .d_i({(rd_owed_nxt != 5'd0) & (trunc_q | ((rd_owed != 5'd0) & ~rd_live)), trunc_q}),
                .q_o({trunc_q, trunc_lo_q}));
assign mrtrunc_o = trunc_q;

// (a prefetch request still offered is a read in flight too: a fill killed before its request was
// accepted leaves it offered, held until accepted)
wire go = (rd_owed == 5'd0) & ~trunc_q & ~trunc_lo_q & ~pf_offer & ~hold_v & (~IS_D | (wb_empty & ~park_v)) & ~wbb_v & ~cp_v & ~fb_v & ~vp;

always @(*) begin
    hr_base = 1'b1;
    hr_use  = 1'b0;
    hresp     = 1'b0;
    st_nxt    = st;
    case (st)
        S_IDLE: begin
            if (dph_v) begin
                if (m_excl) begin                               // WB_EN: the walker runs
                    hr_base = 1'b0;
                    st_nxt    = S_MHOLD;
                end else if (!IS_D && q_write) begin            // I-side: no writes
                    hr_base = 1'b0;
                    hresp     = 1'b1;
                    st_nxt    = S_ERR2;
                end else if (fbh_q && !q_write && ((fb_arr_q && !fill_kill) || discard)) begin  // from the fill buffer
                    hr_base = 1'b1;
                end else if (fbh_q) begin                 // its word still to come; a store waits for the commit
                    hr_base = 1'b0;
                    if (q_write || fb_dead) st_nxt = S_FWAIT;
                end else if (q_write && wbc) begin              // write-back store: hit, or allocate
                    if (RH) begin
                        hr_base = 1'b0;
                        st_nxt    = S_DREG;
                    end else begin                      // (completes if it hits)
                        hr_base = 1'b0;
                        hr_use  = 1'b1;
                        if (!hit) st_nxt = S_WAIT;
                    end
                end else if (q_write) begin                     // D-side store: into the buffer
                    // (from flops only; REG_HIT: the parked word written first)
                    hr_base = ~wb_full & ~(RH & park_v);
                end else if (IS_D && !RH && rd_lost) begin       // LATE load whose RAM read gave way: read again
                    hr_base = 1'b0;
                    st_nxt    = S_RRD;
                end else if (MT && !mt_hit_q) begin             // MICROTAG miss: the tag compare registered
                    hr_base = discard;
                    if (!discard) st_nxt = S_DREG;
                end else if (MT) begin                          // MICROTAG hit
                    hr_base = 1'b1;
                end else if (RH) begin                          // REG_HIT load: hit registered
                    hr_base = 1'b0;
                    st_nxt    = S_DREG;
                end else if (!discard) begin                    // a read: completes if it hits, else a miss
                    hr_base = 1'b0;
                    hr_use  = 1'b1;
                    if (!hit) st_nxt = S_WAIT;
                end
            end
        end
        S_WAIT: begin
            hr_base = discard;
            if (discard)  st_nxt = S_IDLE;
            else if (go)  st_nxt = q_noalloc ? S_UREQ : (ev_dirty ? S_EVICT : S_FREQ);
        end
        S_FREQ: begin
            hr_base = discard;
            if (discard)                    st_nxt = S_IDLE;
            else if (mreq_ready_i)          st_nxt = S_FILL;
        end
        S_FILL: begin
            if (fb_fill) begin                        // through the buffer: the first word is the requested one
                if (discard) begin
                    st_nxt    = S_IDLE;
                end else begin                              // completes the next cycle, from the captured word
                    hr_base = 1'b0;
                    if (mrvalid_i) st_nxt = S_RESP;
                end
            end else begin
                hr_base = discard;
                if (discard)                    st_nxt = S_IDLE;
                else if (mrvalid_i && mrlast_i) st_nxt = (req_err_nxt && !q_write) ? S_ERR1 : S_RPL;
            end
        end
        S_RPL: begin
            hr_base = 1'b0;
            st_nxt    = S_DONE;
        end
        S_DONE: begin
            // a write-back store whose allocation failed goes to the write buffer
            hr_base = ~(q_write & ~alloc_ok & wb_full);
            if (hr_base) st_nxt = S_IDLE;
        end
        S_UREQ: begin
            hr_base = discard;
            if (discard)           st_nxt = S_IDLE;
            else if (mreq_ready_i) st_nxt = S_UWAIT;
        end
        S_UWAIT: begin
            if (discard) begin
                st_nxt    = S_IDLE;
            end else begin                                  // completes the next cycle, from the captured word
                hr_base = 1'b0;
                if (mrvalid_i) st_nxt = S_RESP;
            end
        end
        S_DREG: begin
            if (q_write) begin                                  // write-back store: the parked word first
                hr_base = hit_q & ~park_v;
                st_nxt    = ~hit_q ? S_WAIT : (park_v ? S_DREG : S_IDLE);
            end else begin
                hr_base = hit_q | discard;
                st_nxt    = (hit_q | discard) ? S_IDLE : S_WAIT;
            end
        end
        S_EVICT: begin
            hr_base = 1'b0;
            if (cp_done) st_nxt = S_FREQ;
        end
        S_MHOLD: begin                                      // (a fill let through meanwhile: wait for it, its
            hr_base = 1'b0;                               // line may be this transfer's)
            if (!m_excl) st_nxt = fb_v ? S_FWAIT : S_RRD;
        end
        S_RRD: begin
            hr_base = discard;                       // (I side, after S_FWAIT: a discard completes it)
            st_nxt    = S_IDLE;
        end
        S_FWAIT: begin
            hr_base = discard;
            if (discard)    st_nxt = S_IDLE;
            else if (!fb_v) st_nxt = S_RRD;
        end
        S_RESP: begin                                       // (a discarded fetch completes OKAY)
            hr_base = ~rsp_err | discard;
            hresp     = rsp_err & ~discard;
            st_nxt    = (rsp_err & ~discard) ? S_ERR2 : S_IDLE;
        end
        S_ERR1: begin
            hr_base = 1'b0;
            hresp     = 1'b1;
            st_nxt    = S_ERR2;
        end
        S_ERR2: begin
            hresp     = 1'b1;
            st_nxt    = S_IDLE;
        end
        default: st_nxt = S_IDLE;
    endcase
end

arv_ipdff #(.WIDTH(4), .RST_VAL(S_IDLE), .ARST_EN(ASYNC_RST_EN)) u_st (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(st_nxt), .q_o(st));

// (the tag compare enters once, after every flop-only term)
assign hreadyout   = hr_base | (hr_use & hit);
assign hreadyout_o = hreadyout;
assign hresp_o     = hresp;
assign busy_o      = ~st_idle | fb_v | vp;

// events (counters, hpm_event_o)
wire ev_read_done = dph_done & ~q_write;
wire ev_fill      = st_freq & mreq_ready_i & ~discard;
wire ev_stall     = dph_v & ~q_write & ~hreadyout & ~((RH | MT) & (st_idle | st_dreg));
// (D: a store held by the write buffer: full, or the parked word first; or, after a failed allocation, full)
wire ev_x         = IS_D ? (dph_v & q_write & ~hreadyout & ((st_idle & ~m_excl & ~fbh_q & ~wbc) | (st_done & ~alloc_ok)))
                         : (dph_done & discard);
wire ev_unc       = dph_done & q_uc;
assign ev_o       = {ev_unc, ev_x, ev_stall, ev_fill, ev_read_done};

//=============================================================================
// 5)  LINE FILL
//=============================================================================

assign freq_acc      = st_freq & ~discard & mreq_ready_i;
wire   fill_start    = st_freq;
assign beat          = fb_fill ? mrvalid_i : (st_fill & mrvalid_i & ~discard);   // a discarded fill drops its words (the port is the next fetch's)
// through the buffer, a word is written into the RAM when the RAM is free, else later
wire   blk_wr        = beat & ~fb_fill;
wire   buf_wr_na     = beat &  fb_fill & ram_free_na;
wire   fill_wr_na    = blk_wr | buf_wr_na;
assign fill_last     = beat & mrlast_i;
// (a prefetch fill: incrementing from word 0)
assign beat_word_nxt = pf_start ? {OFF_W{1'b0}} : (fill_start ? q_word : (beat_word + {{(OFF_W-1){1'b0}}, 1'b1}));
arv_ipdff #(.WIDTH(OFF_W), .ARST_EN(ASYNC_RST_EN)) u_beat_word (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fill_start | pf_start | beat), .d_i(beat_word_nxt), .q_o(beat_word));

wire   beat_err      = beat & mrerr_i;
assign fill_err_nxt  = (fill_start | pf_start) ? 1'b0 : (fill_err | beat_err);
assign req_err_nxt   = (fill_start | pf_start) ? 1'b0 : (req_err  | (beat_err & (beat_word == q_word)));
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_fill_err (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fill_start | pf_start | beat), .d_i(fill_err_nxt), .q_o(fill_err));
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_req_err (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fill_start | pf_start | beat), .d_i(req_err_nxt),  .q_o(req_err));

// an invalidation while the line is in flight keeps it invalid
assign snoop_clr     = (~IS_D) & snoop_valid_i;
assign snoop_idx     = snoop_addr_i[OFF_W+2 +: IDX_W];
assign clear_all     = (inv_all_i & ~WBE) | ((~IS_D) & inval_i) | m_all_now;
wire   snoop_hit_fill = snoop_clr & (snoop_idx == fl_idx);
// the memory reads the line after accepting the request: an invalidation from
// the acceptance cycle on keeps the line invalid, one before it does not matter
// (a prefetch fill starts with no invalidation, no walk: from its start on)
assign fill_kill_nxt = st_freq ? (freq_acc & (clear_all | snoop_hit_fill | m_kill)) :
                       pf_start ? 1'b0 :
                       (fill_kill | clear_all | snoop_hit_fill | m_kill | (st_fill & fb_fill & discard));
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_fill_kill (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(fill_kill_nxt), .q_o(fill_kill));

//-----------------------------------------------------------------------------
// Fill buffer: a read miss filled from memory goes through a
// one-line buffer. Its transfer completes with the first (requested) word; each
// word is marked as it arrives and is written into the data RAM in its arrival
// cycle if the RAM is free, else later in a free cycle; once every word is in the
// RAM the tag and valid bit are written (commit) in a cycle without a tag read.
// Meanwhile a read of the buffered line completes once its word has arrived,
// other lines hit as usual, a miss waits for the buffer to end. An error word is
// never marked (no commit); an invalidation of the set, a discard of the first
// transfer before its word, or a hart reset end the buffer.
//-----------------------------------------------------------------------------
wire [LINE_WORDS-1:0]    fb_arr;                    // words arrived without error
wire [LINE_WORDS-1:0]    fb_wr;                     // words written into the data RAM
wire [LINE_WORDS*32-1:0] fb_data;
reg               [31:0] fq_mux;
reg               [31:0] fd_mux;
reg        [OFF_W-1:0]   dk;
integer                  fw;

// (FS_EN off: the next miss fills blocking; a fill already streaming completes as such)
// (PREFETCH: a prefetch fill also goes through the buffer, pf_start)
assign fs_start   = freq_acc & ~q_write & fs_en_i;
wire   fb_start   = fs_start | pf_start;
wire   fb_fill_nxt = fb_start | (fb_fill & ~fill_last & ~fill_kill_nxt);
wire   fb_end     = fs_commit | ((fill_kill | fill_err) & ~fb_fill);
wire   fb_v_nxt   = fb_start | (fb_v & ~fb_end);
arv_ipdff #(.WIDTH(1),     .ARST_EN(ASYNC_RST_EN)) u_fb_fill (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),     .d_i(fb_fill_nxt), .q_o(fb_fill));
arv_ipdff #(.WIDTH(1),     .ARST_EN(ASYNC_RST_EN)) u_fb_v (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),     .d_i(fb_v_nxt),    .q_o(fb_v));
arv_ipdff #(.WIDTH(IDX_W), .ARST_EN(ASYNC_RST_EN)) u_fb_idx (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fb_start), .d_i(pf_start ? pf_idx : q_idx), .q_o(fb_idx));
arv_ipdff #(.WIDTH(TAG_W), .ARST_EN(ASYNC_RST_EN)) u_fb_tag (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fb_start), .d_i(pf_start ? pf_tag : q_tag), .q_o(fb_tag));

// the lowest word arrived but not yet in the RAM
wire [LINE_WORDS-1:0] pend = fb_arr & ~fb_wr;
always @(*) begin
    dk = {OFF_W{1'b0}};
    for (fw = LINE_WORDS - 1; fw >= 0; fw = fw - 1)
        if (pend[fw]) dk = fw[OFF_W-1:0];
end
assign drain_k  = dk;
wire   drain_na = fb_v & ~fill_kill & (|pend) & ram_free_na & ~fill_wr_na & ~cp_rd_na;

genvar gfb;
generate
for (gfb = 0; gfb < LINE_WORDS; gfb = gfb + 1) begin : g_fbw
    wire this_beat = fb_fill & beat & (beat_word == gfb);
    // the word goes to the RAM this cycle (its beat, or the drain) unless an address phase reads the
    // RAM, the address phase last
    wire wr_slot   = (this_beat & ram_free_na) | (drain_na & (drain_k == gfb));
    arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_arr (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fb_start | this_beat),
            .d_i(~fb_start & ~mrerr_i), .q_o(fb_arr[gfb]));
    arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_wr (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fb_start | (wr_slot & ~aph_rd)),
            .d_i(~fb_start), .q_o(fb_wr[gfb]));
    arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_d (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(this_beat), .d_i(mrdata_i), .q_o(fb_data[gfb*32 +: 32]));
end
endgenerate
always @(*) begin
    fq_mux = 32'h0;
    fd_mux = 32'h0;
    for (fw = 0; fw < LINE_WORDS; fw = fw + 1) begin
        fq_mux = fq_mux | (fb_data[fw*32 +: 32] & {32{({{(32-OFF_W){1'b0}}, q_word}  == fw)}});
        fd_mux = fd_mux | (fb_data[fw*32 +: 32] & {32{({{(32-OFF_W){1'b0}}, drain_k} == fw)}});
    end
end
assign fb_word_q  = fq_mux;
assign drain_word = fd_mux;
assign fb_arr_q   = |(fb_arr & ({{(LINE_WORDS-1){1'b0}}, 1'b1} << q_word));

// every word in the RAM, no error, not invalidated since; not with a tag read nor
// while a transfer is judged from the held tag output (a write may change it), nor
// during a copy (an invalidation in the commit cycle clears the valid bit after it)
wire   fsc_na     = fb_v & ~fb_fill & (&fb_wr) & ~fill_err & ~fill_kill & ~st_rrd & ~(mc_na | cp_ev) & ~cp_v &
                    ~(dph_v & (st_idle | st_dreg));
assign fs_commit  = fsc_na & ~aph;

// the address phase on the buffered line (a cached read or write of it)
// (not with an invalidation of the line this cycle, nor once an errored fill is over)
wire   fbh_nxt    = fb_v & ~fill_kill & ~(fill_err & ~fb_fill) & ~clear_all & ~snoop_hit_fill & ~m_kill &
                    (haddr_i[ADDR_W-1:OFF_W+2] == {fb_tag, fb_idx}) & ~uc_nxt;
arv_ipdff #(.WIDTH(1),     .ARST_EN(ASYNC_RST_EN)) u_fbh_q (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph | st_rrd), .d_i(aph & (fbh_nxt | pf_on_a)), .q_o(fbh_q));
assign fb_dead    = ~fb_v | fill_kill | (~fb_fill & ~fb_arr_q);
assign fl_idx     = fb_v ? fb_idx : q_idx;

// valid bits: the victim is invalid from the fill request's acceptance, valid again
// with the last word unless an error or an invalidation intervened
//-----------------------------------------------------------------------------
// Micro-tags (I-side HIT_MT): MICROTAG_N {line address, way} of lines that hit
// in the tag RAM, replaced round-robin; all cleared by any invalidation, the one
// naming a victim's set and way by its replacement. Compared with the
// address-phase HADDR; the result is registered with the transfer.
//-----------------------------------------------------------------------------
localparam LA_W = ADDR_W - OFF_W - 2;                  // line address bits
generate
if (MTN) begin : g_mt
    localparam MTP = (MICROTAG_N <= 2) ? 1 : $clog2(MICROTAG_N);
    wire [MICROTAG_N-1:0]      mt_v;
    wire [MICROTAG_N*LA_W-1:0] mt_line;
    wire [MICROTAG_N*WAYS-1:0] mt_way;
    wire [MICROTAG_N-1:0]      mt_match;
    wire           [MTP-1:0]   mt_ptr;
    reg            [WAYS-1:0]  mt_way_m;
    integer                    mm;
    wire [LA_W-1:0] a_line = haddr_i[ADDR_W-1:OFF_W+2];
    wire [LA_W-1:0] q_line = q_addr[ADDR_W-1:OFF_W+2];
    // a tag-RAM hit of the registered compare (one wait state) enters a micro-tag
    wire            mt_repl = freq_acc;
    // (not after an invalidation in either data-phase cycle: no micro-tag may
    // name a line invalidated since its tag was compared)
    wire            mt_clr_q;
    arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_mt_clr_q (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(st_idle & dph_v), .d_i(mt_clr), .q_o(mt_clr_q));
    // (nor a line a prefetch fill evicted while its tags were compared; a prefetch
    // fill starts only in S_IDLE)
    wire            mt_pfv_q;
    arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_mt_pfv_q (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(st_idle & dph_v),
                .d_i(pf_start & (q_idx == pf_idx) & (|(hit_w & pf_vic))), .q_o(mt_pfv_q));
    wire            mt_ins  = st_dreg & hit_q & ~discard & ~mt_clr & ~mt_clr_q & ~mt_pfv_q;
    genvar gt;
    for (gt = 0; gt < MICROTAG_N; gt = gt + 1) begin : g_ent
        wire sel = mt_ins & ({{(32-MTP){1'b0}}, mt_ptr} == gt);
        // the victim of an accepted fill: this entry's line, if it names it
        wire rep = (mt_repl & (mt_line[gt*LA_W +: IDX_W] == q_idx) & (|(mt_way[gt*WAYS +: WAYS] & vic))) |
                   (pf_start & (mt_line[gt*LA_W +: IDX_W] == pf_idx) & (|(mt_way[gt*WAYS +: WAYS] & pf_vic)));
        assign mt_match[gt] = mt_v[gt] & (mt_line[gt*LA_W +: LA_W] == a_line);
        arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_v (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(sel | mt_clr | rep), .d_i(~(mt_clr | rep)), .q_o(mt_v[gt]));
        arv_ipdff #(.WIDTH(LA_W), .ARST_EN(ASYNC_RST_EN)) u_line (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(sel), .d_i(q_line), .q_o(mt_line[gt*LA_W +: LA_W]));
        arv_ipdff #(.WIDTH(WAYS), .ARST_EN(ASYNC_RST_EN)) u_way (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(sel), .d_i(hit_wq), .q_o(mt_way[gt*WAYS +: WAYS]));
    end
    arv_ipdff #(.WIDTH(MTP), .ARST_EN(ASYNC_RST_EN)) u_mt_ptr (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(mt_ins),
                .d_i(mt_ptr + {{(MTP-1){1'b0}}, 1'b1}), .q_o(mt_ptr));
    // the line entering a micro-tag this cycle matches too (no duplicate entry)
    wire ins_match = mt_ins & (q_line == a_line);
    always @(*) begin
        mt_way_m = hit_wq & {WAYS{ins_match}};
        for (mm = 0; mm < MICROTAG_N; mm = mm + 1)
            mt_way_m = mt_way_m | (mt_way[mm*WAYS +: WAYS] & {WAYS{mt_match[mm]}});
    end
    // an uncached access never hits; nor does one in the cycle of a clear
    wire mt_hit_nxt = ((|mt_match) | ins_match) & ~uc_nxt & ~hwrite_i & ~mt_clr & ~pf_on_s;
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_mt_hit_q (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph | st_rrd), .d_i(mt_hit_nxt & ~st_rrd), .q_o(mt_hit_q));
    arv_ipdff #(.WIDTH(WAYS), .ARST_EN(ASYNC_RST_EN)) u_mt_way_q (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph), .d_i(mt_way_m),   .q_o(mt_way_q));
end else begin : g_no_mt
    assign mt_hit_q = 1'b0;
    assign mt_way_q = {WAYS{1'b0}};
    wire   mt_unused = mt_clr | pf_on_s;
end
endgenerate
// any invalidation clears every micro-tag
assign mt_clr = clear_all | snoop_clr | m_clr;

//-----------------------------------------------------------------------------
// Prefetch (PREFETCH, pf_en_i): next-line prefetch into the cache
// through the fill buffer. A candidate line L+1 is set by a cached read miss
// on L filled through the buffer (on the I side only when L follows the line
// of the previous fill or of the last prefetched line used: a stream, not a
// jump), and by the first use of a line in
// the prefetch table (the last two lines prefetched); two candidates wait, in
// order (a third replaces the younger, one already waiting is not added). The
// older candidate's tags are
// read in a cycle without an address phase, a store in its data phase or a
// commit (a read's data phase judges from the tags of its own read, in its
// first cycle); the line resident: dropped; not: the result holds until a tag
// of that set is written. Then, with the buffer free and the port free (as for
// a miss), its victim not dirty, no store and no transfer on the line in its
// address or data phase, the fill starts (victim invalidated, way made the most
// recent) and its request (incrementing, LINE_WORDS words) is offered, held
// until accepted. The fill is the buffer's: a transfer on the line takes its
// words, a store waits for the commit, a miss waits for the buffer to end; an
// error or an invalidation leaves it uncommitted.
// Dropped: cache or FS_EN disabled, all ways locked, the line resident, its
// victim dirty, past the top of the address space or into the alias, or
// overlapping an uncached window (pf_uc_i).
//-----------------------------------------------------------------------------
generate
if (PF) begin : g_pf
    localparam CL_W = 30 - OFF_W;                       // line address bits of a 32-bit address
    localparam [31:0] AL_M = (UC_ALIAS_EN && (UC_BIT >= OFF_W + 2) && (UC_BIT < ADDR_W)) ? (32'h1 << (UC_BIT - OFF_W - 2)) : 32'h0;
    wire                 c_v;                           // the candidate (the older)
    wire      [CL_W-1:0] c_line;                        // ... its line
    wire                 c_bad;                         // ... past the top of ADDR_W or into the alias
    wire                 c1_v;                          // the next candidate
    wire      [CL_W-1:0] c1_line;
    wire                 c1_bad;
    wire                 h_ld;                          // the older candidate replaced (the next, or a new one)
    wire                 chk_q;                         // its tags on the RAM output
    wire                 chk_ok;                        // ... read: the line not resident
    wire                 off_q;                         // its request offered, not accepted
    wire           [1:0] t_v;                           // prefetch table (entry 1 the older)
    wire  [2*LA_W-1:0]   t_line;
    wire      [WAYS-1:0] cv_set;                        // candidate set: valid, dirty bits
    wire      [WAYS-1:0] cd_set;
    wire      [WAYS-1:0] c_res;                         // ... ways holding the line
    integer              cw;

    wire [LA_W-1:0] q_line = q_addr[ADDR_W-1:OFF_W+2];
    wire [1:0]      t_m    = t_v & {(t_line[LA_W +: LA_W] == q_line), (t_line[0 +: LA_W] == q_line)};
    wire            tr_use = dph_done & (st_idle | st_dreg) & ~q_uc & (|t_m);
    // I side: a fill sets a candidate only on a stream (its line after the previous fill's, or after
    // the last prefetched line used)
    wire            lm_v;
    wire [LA_W-1:0] lm_nx;                              // the line after the last fill or prefetched line used
    wire            seq_m  = lm_v & (q_line == lm_nx);
    wire            c_set  = (fs_start & (IS_D | seq_m)) | tr_use;
    // the next line, x + 1, from a five-stage prefix AND (bit i flips when every bit below it is set)
    wire [CL_W-1:0] q_cl   = q_addr[31:OFF_W+2];
    wire [CL_W-1:0] cx1    = q_cl & {q_cl[CL_W-2:0], 1'b1};
    wire [CL_W-1:0] cx2    = cx1  & {cx1[CL_W-3:0],  2'b11};
    wire [CL_W-1:0] cx4    = cx2  & {cx2[CL_W-5:0],  4'hF};
    wire [CL_W-1:0] cx8    = cx4  & {cx4[CL_W-9:0],  8'hFF};
    wire [CL_W-1:0] cx16   = cx8  & {cx8[CL_W-17:0], 16'hFFFF};      // cx16[i] = &q_cl[i:0]
    wire [CL_W-1:0] c_nxt  = q_cl ^ {cx16[CL_W-2:0], 1'b1};
    wire            cx_unused = cx16[CL_W-1];
    wire            c_bnxt = (&q_line) | (|(c_nxt[LA_W-1:0] & AL_M[LA_W-1:0]));
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_lm_v (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fs_start | tr_use), .d_i(1'b1), .q_o(lm_v));
    arv_ipdff #(.WIDTH(LA_W), .ARST_EN(ASYNC_RST_EN)) u_lm_nx (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fs_start | tr_use), .d_i(c_nxt[LA_W-1:0]), .q_o(lm_nx));

    // dropped without a tag read
    wire c_drop = c_v & (~ctrl_en_i | ~fs_en_i | ~pf_en_i | all_locked | c_bad | pf_uc_i);
    wire c_live = c_v & ~c_drop & st_idle & ~m_busy & ~m_excl;
    // the tag read (an address phase or a commit takes the tag RAM instead)
    assign pf_rd    = c_live & ~chk_ok & ~chk_q & ~(dph_v & q_write);
    wire   c_res_any = |c_res;
    // a tag of the candidate's set written: read again
    wire   c_stale  = (fs_commit & (fb_idx == pf_idx)) | (fill_last & ~fb_fill & (q_idx == pf_idx));
    wire   ok_set   = chk_q & ~c_res_any & ~c_stale & ~h_ld & ~c_drop;
    wire   c_dirty  = |(pf_vic & cd_set);
    wire   q_on_c   = dph_v & (q_write | (q_line == c_line[LA_W-1:0]));
    assign pf_start = c_live & chk_ok & ~fb_v & go & ~clear_all & ~c_dirty & ~q_on_c;
    // an address phase in the start cycle: on the candidate's line, it is registered as on the buffered line (it
    // takes its word from the buffer, a store waits for the commit); on its set, a micro-tag hit (registered now,
    // it may name the victim) is dropped
    assign pf_on_a  = pf_start & (haddr_i[ADDR_W-1:OFF_W+2] == c_line[LA_W-1:0]) & ~uc_nxt;
    assign pf_on_s  = MTN & pf_start & (a_idx == pf_idx);
    wire   c_end    = c_drop | pf_start | (chk_q & c_res_any) | (c_live & chk_ok & ~fb_v & go & c_dirty);

    // candidates: the older one leaves (h_go), the next or a new one takes its place
    // (x + 1 == c as x == c - 1: the candidates' lines minus one come from flops, so the compare starts at q_addr)
    wire [CL_W-1:0] c_line_m1  = c_line  - {{(CL_W-1){1'b0}}, 1'b1};
    wire [CL_W-1:0] c1_line_m1 = c1_line - {{(CL_W-1){1'b0}}, 1'b1};
    wire   c_dup  = (c_v & (q_cl == c_line_m1)) | (c1_v & (q_cl == c1_line_m1));
    wire   c_new  = c_set & ~c_dup;
    wire   h_go   = ~c_v | c_end;
    assign h_ld   = h_go & (c1_v | c_new);
    wire   n_ld   = c_new & (~h_go | c1_v);           // the new one into entry 1
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_c_v (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(h_ld | c_end), .d_i(h_ld), .q_o(c_v));
    arv_ipdff #(.WIDTH(CL_W), .ARST_EN(ASYNC_RST_EN)) u_c_line (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(h_ld), .d_i(c1_v ? c1_line : c_nxt), .q_o(c_line));
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_c_bad (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(h_ld), .d_i(c1_v ? c1_bad : c_bnxt), .q_o(c_bad));
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_c1_v (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(n_ld | (h_ld & c1_v)), .d_i(n_ld), .q_o(c1_v));
    arv_ipdff #(.WIDTH(CL_W), .ARST_EN(ASYNC_RST_EN)) u_c1_line (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(n_ld), .d_i(c_nxt),  .q_o(c1_line));
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_c1_bad (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(n_ld), .d_i(c_bnxt), .q_o(c1_bad));
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_chk_q (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(pf_rd & ~aph & ~fs_commit & ~h_ld), .q_o(chk_q));
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_chk_ok (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(ok_set | h_ld | c_end | c_stale),
                .d_i(ok_set & ~c_end & ~h_ld), .q_o(chk_ok));
    arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_off_q (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(pf_start | (off_q & mreq_ready_i & ~hold_eff)), .d_i(pf_start), .q_o(off_q));

    assign pf_idx   = c_line[IDX_W-1:0];
    assign pf_tag   = c_line[LA_W-1:IDX_W];
    assign pf_idx_x = {{(32-IDX_W){1'b0}}, pf_idx};
    assign pf_addr_o = {c_line, {(OFF_W+2){1'b0}}};
    assign pf_offer = off_q & hrst_n_i;
    assign pf_addr  = {fb_tag, fb_idx, {OFF_W{1'b0}}}; // (the line the fill started with)
    assign pf_clk   = c_v | c1_v | chk_q | off_q;    // (chk_ok only with c_v)
    assign pf_ev_o  = {tr_use, pf_start};

    // candidate set: residency (the tags read in the previous cycle) and victim
    genvar gc;
    for (gc = 0; gc < WAYS; gc = gc + 1) begin : g_cset
        assign cv_set[gc] = valid[gc*SETS + pf_idx_x];
        assign cd_set[gc] = dirty_bits[gc*SETS + pf_idx_x];
        assign c_res[gc]  = cv_set[gc] & (tag_rdata[gc*TAG_W +: TAG_W] == pf_tag);
    end
    wire [PB-1:0]   cp_set = plru[pf_idx_x*PB +: PB];
    wire [WAYS-1:0] cf_w   = ~(cv_set | lock_i | cd_set);
    reg  [WAYS-1:0] cf_1st;
    always @(*) begin
        cf_1st = {WAYS{1'b0}};
        for (cw = WAYS - 1; cw >= 0; cw = cw - 1)
            if (cf_w[cw]) begin cf_1st = {WAYS{1'b0}}; cf_1st[cw] = 1'b1; end
    end
    if (WAYS == 1) begin : g_cv1
        assign pf_vic = 1'b1;
        wire   cv_unused = (|cp_set) | (|cf_1st);
    end else if (WAYS == 2) begin : g_cv2
        wire [1:0] lru_c = lock_i[0] ? 2'b10 : lock_i[1] ? 2'b01 : (cp_set[0] ? 2'b10 : 2'b01);
        assign pf_vic = (|cf_1st) ? cf_1st : lru_c;
    end else begin : g_cv4
        wire       lo_full = lock_i[0] & lock_i[1];
        wire       hi_full = lock_i[2] & lock_i[3];
        wire       go_hi   = lo_full | (~hi_full & cp_set[0]);
        wire [3:0] hi_c    = lock_i[2] ? 4'b1000 : lock_i[3] ? 4'b0100 : (cp_set[2] ? 4'b1000 : 4'b0100);
        wire [3:0] lo_c    = lock_i[0] ? 4'b0010 : lock_i[1] ? 4'b0001 : (cp_set[1] ? 4'b0010 : 4'b0001);
        assign pf_vic = (|cf_1st) ? cf_1st : (go_hi ? hi_c : lo_c);
    end

    // prefetch table: a started fill enters entry 0, entry 0 moves to 1 unless free
    // (a use in the same cycle frees its entry first)
    wire t_vu0  = t_v[0] & ~(tr_use & t_m[0]);
    wire t_push = pf_start & t_vu0;
    genvar gt2;
    for (gt2 = 0; gt2 < 2; gt2 = gt2 + 1) begin : g_tab
        wire ld = (gt2 == 0) ? pf_start : t_push;
        arv_ipdff #(.WIDTH(1),    .ARST_EN(ASYNC_RST_EN)) u_t_v (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(ld | (tr_use & t_m[gt2])),
                .d_i(ld ? ((gt2 == 0) ? 1'b1 : t_vu0) : 1'b0), .q_o(t_v[gt2]));
        arv_ipdff #(.WIDTH(LA_W), .ARST_EN(ASYNC_RST_EN)) u_t_line (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(ld),
                .d_i((gt2 == 0) ? c_line[LA_W-1:0] : t_line[0 +: LA_W]), .q_o(t_line[gt2*LA_W +: LA_W]));
    end
end else begin : g_no_pf
    assign pf_start  = 1'b0;
    assign pf_on_a   = 1'b0;
    assign pf_on_s   = 1'b0;
    assign pf_rd     = 1'b0;
    assign pf_clk    = 1'b0;
    assign pf_idx    = {IDX_W{1'b0}};
    assign pf_tag    = {TAG_W{1'b0}};
    assign pf_vic    = {WAYS{1'b0}};
    assign pf_idx_x  = 32'h0;
    assign pf_offer  = 1'b0;
    assign pf_addr   = {MAW{1'b0}};
    assign pf_addr_o = 32'h0;
    assign pf_ev_o   = 2'b00;
    wire   pf_unused  = pf_en_i | pf_uc_i;
end
endgenerate

//-----------------------------------------------------------------------------
// Maintenance walker.
//   Write-through build: invalidate (and flush: the lines are never dirty) one
//   set per cycle over the range, every way of the set, alongside the traffic;
//   the whole cache, or a range covering every set, in one cycle; clean leaves
//   the cache unchanged.
//   WB_EN build: with nothing dirty, the whole cache (or a range covering every
//   set) is invalidated in one cycle and a clean does nothing; otherwise every
//   operation walks the sets of its range (all sets for the whole cache) while
//   holding the AHB side; in each set the dirty lines are
//   copied to the write-back buffer one by one, then, for invalidate and flush,
//   every way of the set is cleared. INV_ALL, the FENCE.I clean (clean of the
//   whole cache, skipped when no line was made dirty since the last whole-cache
//   walk) and the write-back after a hart reset use the same walk.
//-----------------------------------------------------------------------------
wire                 m_left_last;
wire          [31:0] m_first_line = maint_addr_i >> (OFF_W + 2);
// the lines the range touches: (offset in the first line + size + line bytes - 1) / line bytes, one
// 33-bit add (a range crossing the top of the address space counts every line it touches)
wire      [OFF_W+2:0] m_off_r     = {1'b0, maint_addr_i[OFF_W+1:0]} + {1'b0, {(OFF_W+2){1'b1}}};
wire          [32:0] m_span       = {1'b0, maint_size_i} + {{(30-OFF_W){1'b0}}, m_off_r};
// (registered: MAINT_ADDR / MAINT_SIZE change only by APB writes, which end at least one cycle before the access
// phase of a MAINT_CMD; a waiting command starts at least one cycle after them, arv_cache_apb)
wire       [IDX_W:0] m_lines;
wire                 m_rng_ge;                             // the range covers every set
wire                 m_size_nz;                            // MAINT_SIZE is not 0
arv_ipdff #(.WIDTH(IDX_W+3), .RST_VAL({{IDX_W{1'b0}}, 3'b100}), .ARST_EN(ASYNC_RST_EN)) u_m_rng (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),
                .d_i({m_span[OFF_W+2+IDX_W:OFF_W+2], (maint_size_i != 32'h0) & (|m_span[32:OFF_W+2+IDX_W]),
                      (maint_size_i != 32'h0)}), .q_o({m_lines, m_rng_ge, m_size_nz}));
wire                 m_range_all  = maint_all_i | m_rng_ge;
wire                 m_unused     = (|m_first_line[31:IDX_W]) | (|m_span[OFF_W+1:0]);

generate
if (WBE) begin : g_walk_wb
    wire             m_inv;
    wire             m_all;
    wire       [IDX_W:0] m_left;
    wire             rs_pend;                            // hart reset: write back what may be dirty
    wire             inv_pend;                           // INV_ALL waiting for the walker
    wire             dirty_any;                          // a line made dirty since the last whole-cache walk
    wire             cl_done;
    wire  [WAYS-1:0] m_sd;                               // dirty ways of set m_idx
    wire  [WAYS-1:0] m_fd;                               // the first of them
    wire             m_step;
    wire             m_fin;

    // between lines the walk lets a held transfer through (it re-reads in S_RRD and runs as usual),
    // once the walk has made progress since the last such yield; the FENCE.I clean and the
    // sweep after a hart reset stay atomic
    wire             m_atom_q;                          // this walk is atomic
    wire             m_prog_q;                          // a set finished or a copy started since the last yield
    wire             yld_q;                             // a transfer let through, not yet complete
    wire             m_wd_q;                            // a write-back store made a line dirty during this walk
    wire             m_copy;                            // a dirty line of the walked set is copied out
    // (not with an INV_ALL or a hart-reset sweep waiting: those keep the AHB side held, the
    // transfer already let through excepted; nor to an uncached transfer: it bypasses the lines
    // the walk has still to write back)
    // (and, after copies only, not in a cycle the set could be finished: a store let through to it would
    // make it dirty again)
    wire             m_stp_q;                           // a set finished since the last yield
    wire   yld_go      = m_busy & ~m_atom_q & st_mhold & m_prog_q & ~cp_v & ~yld_q & ~inv_pend & ~rs_pend & ~q_uc &
                         ((|m_sd) | m_stp_q);
    assign m_excl      = (m_busy & ~yld_q & ~yld_go) | ((rs_pend | inv_pend) & ~yld_q);
    assign own         = (st_mhold | (st_idle & ~dph_v)) & ~yld_go & ~yld_q;

    // nothing dirty (no line made dirty since the last whole-cache walk, none now, no write-back
    // store decided and not complete): an invalidation of the whole cache clears it in one
    // cycle, a clean has nothing to do
    wire   none_dirty  = ~dirty_any & ~(dph_v & q_write & wbc);
    wire   fast_inv    = none_dirty & ~m_busy & ~rs_pend &
                         (inv_all_i | inv_pend | (maint_start_i & maint_op_i[0] & m_range_all));
    wire   ms_skip     = none_dirty & (maint_op_i[0] ? m_range_all : 1'b1);
    wire   rs_go       = rs_pend & ~m_busy;
    wire   ms_go       = maint_start_i & ~m_busy & ~rs_pend & (m_range_all | m_size_nz) & ~ms_skip;
    wire   inv_go      = (inv_all_i | inv_pend) & ~m_busy & ~rs_pend & ~maint_start_i & ~none_dirty;
    wire   cl_go       = clean_req_i & ~cl_done & dirty_any & ~m_busy & ~rs_pend & ~maint_start_i & ~inv_all_i & ~inv_pend;
    // while the core sleeps (FEAT.WC_EN): a whole-cache clean, stopped at a set boundary once it wakes
    wire   wc_on       = wfi_clean_i & wc_en_i;
    wire   wc_go       = wc_on & dirty_any & ~m_busy & ~rs_pend & ~maint_start_i & ~inv_all_i & ~inv_pend & ~clean_req_i &
                         ~maint_pend_i;
    wire   m_start     = (rs_go & dirty_any) | ms_go | inv_go | cl_go | wc_go;
    wire   m_start_all = rs_go | inv_go | cl_go | wc_go | m_range_all;
    wire   m_start_inv = rs_go | inv_go | (ms_go & maint_op_i[0]);

    assign m_step      = m_busy & own & ~cp_v & ~(|m_sd);              // the set is clean: finish it
    assign m_fin       = m_step & m_left_last;
    wire             m_wc_q;                            // this walk is a WFI clean
    // (stopped before its end, the lines left staying dirty: at the wake, or for a command written meanwhile)
    wire   m_stop      = m_step & m_wc_q & (~wc_on | maint_pend_i);
    assign wc_clk      = wc_on & dirty_any;
    assign m_left_last = (m_left == {{IDX_W{1'b0}}, 1'b1});

    wire       [IDX_W:0] m_left_nxt = m_start ? (m_start_all ? SETS_N : m_lines) : (m_left - {{IDX_W{1'b0}}, 1'b1});
    wire     [IDX_W-1:0] m_idx_nxt  = m_start ? (m_start_all ? {IDX_W{1'b0}} : m_first_line[IDX_W-1:0]) : (m_idx + {{(IDX_W-1){1'b0}}, 1'b1});

    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_busy (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start | m_fin | m_stop), .d_i(m_start), .q_o(m_busy));
    arv_ipdff #(.WIDTH(IDX_W),   .ARST_EN(ASYNC_RST_EN)) u_m_idx (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start | m_step), .d_i(m_idx_nxt),   .q_o(m_idx));
    arv_ipdff #(.WIDTH(IDX_W+1), .ARST_EN(ASYNC_RST_EN)) u_m_left (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start | m_step), .d_i(m_left_nxt),  .q_o(m_left));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_inv (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start),          .d_i(m_start_inv), .q_o(m_inv));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_all (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start),          .d_i(m_start_all), .q_o(m_all));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_wc (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start),          .d_i(wc_go),       .q_o(m_wc_q));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_atom (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start),          .d_i(rs_go | cl_go), .q_o(m_atom_q));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_prog (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start | m_step | m_copy | yld_go),
                .d_i(~m_start & ~yld_go), .q_o(m_prog_q));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_stp (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start | m_step | yld_go),
                .d_i(m_step & ~m_start & ~yld_go), .q_o(m_stp_q));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_yld (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(yld_go | (yld_q & (dph_done | ~dph_v | ~m_busy))),
                .d_i(yld_go), .q_o(yld_q));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_wd (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_start | (wb_dirty_set & m_busy)), .d_i(~m_start), .q_o(m_wd_q));
    arv_ipdff #(.WIDTH(1), .RST_VAL(1'b1), .ARST_EN(ASYNC_RST_EN)) u_rs_pend (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(rs_go),            .d_i(1'b0),        .q_o(rs_pend));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_inv_pend (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),             .d_i((inv_all_i | inv_pend) & ~inv_go & ~fast_inv), .q_o(inv_pend));
    // a whole-cache walk no write-back store interleaved with leaves nothing dirty
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_dirty_any (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(wb_dirty_set | (m_fin & m_all & ~m_wd_q)), .d_i(wb_dirty_set), .q_o(dirty_any));
    // FENCE.I clean: done once nothing is dirty and the write-back buffer is empty
    wire   cl_done_nxt = clean_req_i & (cl_done | (~m_busy & ~rs_pend & ~inv_pend & ~cl_go & ~dirty_any & ~wbb_v & ~cp_v &
                                                   ~(dph_v & q_write & wbc)));
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_cl_done (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),             .d_i(cl_done_nxt), .q_o(cl_done));
    assign clean_ack_o  = clean_req_i & cl_done;

    // dirty ways of the walked set; the first one is copied when the buffers allow
    genvar gm;
    for (gm = 0; gm < WAYS; gm = gm + 1) begin : g_msd
        wire [SETS-1:0] dw = dirty_bits[gm*SETS +: SETS];
        assign m_sd[gm] = dw[m_idx];
        if (gm == 0) begin : g_f0
            assign m_fd[gm] = m_sd[gm];
        end else begin : g_fn
            assign m_fd[gm] = m_sd[gm] & ~(|m_sd[gm-1:0]);
        end
    end
    assign mc_na        = m_busy & own & ~cp_v & (|m_sd) & ~park_v & wb_empty & ~wbb_v;
    assign m_copy       = mc_na & ~aph;
    assign m_clr        = m_step & m_inv;
    assign m_kill       = fb_v & m_clr & (m_idx == fb_idx);   // a walk alongside a buffered fill
    assign m_all_now    = fast_inv;
    // (busy until the walk's last line has left the write-back buffer: done means in memory)
    wire             m_tail_q;
    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_tail (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),             .d_i((m_fin | m_stop | m_tail_q) & wbb_v), .q_o(m_tail_q));
    assign maint_busy_o = m_busy | rs_pend | inv_pend | m_tail_q;
    assign maint_wc_o   = (m_busy | m_tail_q) & m_wc_q;
    assign m_walk       = m_busy | rs_pend | inv_pend;
    assign cp_ev        = st_wait & go & ~q_noalloc & ev_dirty & ~discard;
    assign cp_start     = m_copy | cp_ev;
    assign cp_idx_nxt   = m_copy ? m_idx : q_idx;
    assign cp_way_nxt   = m_copy ? m_fd  : vic_nxt;
    wire   wk_unused    = maint_op_i[1];
end else begin : g_walk_wt
    wire       [IDX_W:0] m_left;
    wire   m_inval_op   = maint_start_i & (maint_op_i[0]);
    assign m_all_now    = m_inval_op & m_range_all;
    wire   m_run_start  = m_inval_op & ~m_all_now & m_size_nz;
    wire       [IDX_W:0] m_left_nxt = m_run_start ? m_lines : (m_left - {{IDX_W{1'b0}}, 1'b1});
    wire     [IDX_W-1:0] m_idx_nxt  = m_run_start ? m_first_line[IDX_W-1:0] : (m_idx + {{(IDX_W-1){1'b0}}, 1'b1});
    assign m_left_last  = (m_left == {{IDX_W{1'b0}}, 1'b1});
    wire   m_busy_nxt   = m_run_start | (m_busy & ~m_left_last);

    arv_ipdff #(.WIDTH(1),       .ARST_EN(ASYNC_RST_EN)) u_m_busy (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),                 .d_i(m_busy_nxt), .q_o(m_busy));
    arv_ipdff #(.WIDTH(IDX_W),   .ARST_EN(ASYNC_RST_EN)) u_m_idx (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_run_start | m_busy), .d_i(m_idx_nxt),  .q_o(m_idx));
    arv_ipdff #(.WIDTH(IDX_W+1), .ARST_EN(ASYNC_RST_EN)) u_m_left (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(m_run_start | m_busy), .d_i(m_left_nxt), .q_o(m_left));
    assign m_clr        = m_busy;                                  // set m_idx, this cycle
    assign m_kill       = m_clr & (m_idx == fl_idx);
    assign maint_busy_o = m_busy;
    assign maint_wc_o   = 1'b0;
    assign m_walk       = 1'b0;
    assign m_excl       = 1'b0;
    assign own          = 1'b0;
    assign cp_start     = 1'b0;
    assign mc_na        = 1'b0;
    assign cp_ev        = 1'b0;
    assign cp_idx_nxt   = {IDX_W{1'b0}};
    assign cp_way_nxt   = {WAYS{1'b0}};
    assign clean_ack_o  = clean_req_i;
    assign wc_clk       = 1'b0;
    wire   wk_unused    = maint_op_i[1] | wb_dirty_set | maint_all_i | wfi_clean_i | wc_en_i | maint_pend_i;
end
endgenerate

wire   fill_ok_nb = fill_last & ~fill_err_nxt & ~fill_kill & ~clear_all & ~snoop_hit_fill & ~m_kill;   // (not through the buffer)
assign fill_ok = fb_v ? fs_commit : fill_ok_nb;
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_alloc_ok (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fill_last), .d_i(fill_ok), .q_o(alloc_ok));

// A commit validates its line in the next cycle, so the valid bits see no
// address-phase term (the commit waits for a cycle without one). Nothing reads the
// line's bit in that cycle: no data phase follows the commit cycle, a transfer on the
// line (a store, a word not yet arrived) reads the tags again after the buffer ends
// (S_FWAIT, S_RRD), and a miss held behind the buffer waits one more cycle (go). An
// invalidation of the line in the commit cycle cancels the set, one in the next cycle
// still clears the bit after it. A fill not through the buffer validates at its last word.
wire vp_nxt = fs_commit & ~clear_all & ~(snoop_clr & (snoop_idx == fb_idx)) & ~(m_clr & (m_idx == fb_idx));
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_vp (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(vp_nxt), .q_o(vp));
arv_ipdff #(.WIDTH(IDX_W+WAYS), .ARST_EN(ASYNC_RST_EN)) u_vp_line (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(fsc_na),    .d_i({fb_idx, vic}), .q_o({vp_idx, vp_way}));
wire fill_vs = ~fb_v & fill_ok_nb;

genvar gv;
generate
for (gv = 0; gv < WAYS; gv = gv + 1) begin : g_valid
    reg [SETS-1:0] vs;
    always @(*) begin
        vs = valid[gv*SETS +: SETS];
        if (freq_acc && vic[gv]) vs[q_idx]  = 1'b0;
        if (pf_start && pf_vic[gv]) vs[pf_idx] = 1'b0;
        if (fill_vs && vic[gv])  vs[fl_idx] = 1'b1;
        if (vp && vp_way[gv])    vs[vp_idx] = 1'b1;
        if (snoop_clr)           vs[snoop_idx] = 1'b0;
        if (m_clr)               vs[m_idx]  = 1'b0;
    end
    assign valid_nxt[gv*SETS +: SETS] = vs & {SETS{~clear_all}};
end
endgenerate
arv_ipdff #(.WIDTH(WAYS*SETS), .ARST_EN(ASYNC_RST_EN)) u_valid (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1), .d_i(valid_nxt), .q_o(valid));

//-----------------------------------------------------------------------------
// Victim and replacement state
//   2 ways: one bit per set naming the victim. 4 ways: tree pseudo-LRU, bit 0
//   the half (0: ways 0-1), bit 1 the way in 0-1, bit 2 the way in 2-3; a use
//   points every bit on its path away from the way used. An invalid unlocked
//   way is taken first; a locked way never; a fully locked side of the tree
//   sends the choice to the other side.
//-----------------------------------------------------------------------------
assign plru_set   = plru[q_idx_x*PB +: PB];
assign all_locked = &lock_i;

// invalid, unlocked ways first (lowest index)
wire [WAYS-1:0] free_w = ~(set_valid | lock_i | dirty_set);
wire [WAYS-1:0] free_1st;
genvar gf;
generate
for (gf = 0; gf < WAYS; gf = gf + 1) begin : g_free
    if (gf == 0) begin : g_f0
        assign free_1st[gf] = free_w[gf];
    end else begin : g_fn
        assign free_1st[gf] = free_w[gf] & ~(|free_w[gf-1:0]);
    end
end
endgenerate

// a use of way t of set q_idx (read hit, store hit or completed fill). The tag compare enters last:
// hreadyout = hr_base | (hr_use & hit), so a transfer completing with a hit is dph_v & (hr_base | hr_use)
// & hit; hr_use is 0 in S_DREG, on a micro-tag read and on a fill-buffer read
wire [WAYS-1:0] touch_hit = ({WAYS{dph_v & (hr_base | hr_use) & st_idle & ~mt_rd}}  & hit_w)    |
                            ({WAYS{dph_v & hr_base & st_dreg & hit_q}}              & hit_wq)   |
                            ({WAYS{dph_v & hr_base & st_idle & mt_rd & mt_hit_q}}   & mt_way_q) ;
wire            touch_vic = (dph_v & hr_base & st_idle & fbh_q & fb_arr_q) |   // read from the fill buffer
                            (fill_ok & ~fb_v) |
                            fs_start;                                         // through the buffer: the most recent at its start
always @(*) begin
    touch_w = touch_vic ? vic : touch_hit;
end

generate
if (WAYS == 1) begin : g_rep1
    assign vic_nxt = 1'b1;
    always @(*) plru_nxt = plru;
    assign plru = {(SETS*PB){1'b0}};
    wire   rep_unused = (|plru_nxt) | (|plru_set) | (|free_1st) | (|touch_w);
end else if (WAYS == 2) begin : g_rep2
    wire [1:0] lru_vic = lock_i[0] ? 2'b10 : lock_i[1] ? 2'b01 : (plru_set[0] ? 2'b10 : 2'b01);
    assign vic_nxt = (|free_1st) ? free_1st : lru_vic;
    always @(*) begin
        plru_nxt = plru;
        // (a prefetch fill first: a hit in the same cycle, in the same set, is the more recent use)
        if (pf_start) plru_nxt[pf_idx_x*PB] = pf_vic[0];      // a prefetch fill: its way
        if (|touch_w) plru_nxt[q_idx_x*PB] = touch_w[0];      // the victim is the other way
    end
    arv_ipdff #(.WIDTH(SETS*PB), .ARST_EN(ASYNC_RST_EN)) u_plru (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i((|touch_w) | pf_start), .d_i(plru_nxt), .q_o(plru));
end else begin : g_rep4
    wire       lo_full  = lock_i[0] & lock_i[1];
    wire       hi_full  = lock_i[2] & lock_i[3];
    wire       go_hi    = lo_full | (~hi_full & plru_set[0]);
    wire [3:0] hi_vic   = lock_i[2] ? 4'b1000 : lock_i[3] ? 4'b0100 : (plru_set[2] ? 4'b1000 : 4'b0100);
    wire [3:0] lo_vic   = lock_i[0] ? 4'b0010 : lock_i[1] ? 4'b0001 : (plru_set[1] ? 4'b0010 : 4'b0001);
    assign vic_nxt = (|free_1st) ? free_1st : (go_hi ? hi_vic : lo_vic);
    always @(*) begin
        plru_nxt = plru;
        // (a prefetch fill first: a hit in the same cycle, in the same set, is the more recent use)
        if (pf_start && (pf_vic[0] || pf_vic[1])) begin      // a prefetch fill: its way
            plru_nxt[pf_idx_x*PB + 0] = 1'b1;
            plru_nxt[pf_idx_x*PB + 1] = pf_vic[0];
        end
        if (pf_start && (pf_vic[2] || pf_vic[3])) begin
            plru_nxt[pf_idx_x*PB + 0] = 1'b0;
            plru_nxt[pf_idx_x*PB + 2] = pf_vic[2];
        end
        if (touch_w[0] | touch_w[1]) begin
            plru_nxt[q_idx_x*PB + 0] = 1'b1;                  // victim side: ways 2-3
            plru_nxt[q_idx_x*PB + 1] = touch_w[0];            // victim in 0-1: the other one
        end
        if (touch_w[2] | touch_w[3]) begin
            plru_nxt[q_idx_x*PB + 0] = 1'b0;
            plru_nxt[q_idx_x*PB + 2] = touch_w[2];
        end
    end
    arv_ipdff #(.WIDTH(SETS*PB), .ARST_EN(ASYNC_RST_EN)) u_plru (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i((|touch_w) | pf_start), .d_i(plru_nxt), .q_o(plru));
end
endgenerate

assign ev_dirty = |(vic_nxt & dirty_set);

arv_ipdff #(.WIDTH(WAYS), .ARST_EN(ASYNC_RST_EN)) u_vic (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i((st_wait & go) | pf_start), .d_i(pf_start ? pf_vic : vic_nxt), .q_o(vic));

// (the address phase is the latest input: each port value is formed for both of its values from the
// other terms, then selected by it)
assign tag_we    = {WAYS{(fill_last & ~fb_fill) | fs_commit}} & vic;
// (a fetch discarded in S_RRD completes: the RAMs read the next address phase instead)
assign rrd_ram   = st_rrd & ~discard;
wire             ta_q      = (fill_last & ~fb_fill) | rrd_ram;
// (PREFETCH: the candidate's tags read in a cycle without an address phase)
wire [IDX_W-1:0] tag_addr_na = fsc_na ? fb_idx : (ta_q ? q_idx : ((mc_na | cp_ev) ? (mc_na ? m_idx : q_idx) :
                               (pf_rd ? pf_idx : a_idx)));
wire [IDX_W-1:0] tag_addr_a  = (ta_q | cp_ev) ? q_idx : a_idx;
assign tag_addr  = ({IDX_W{aph}} & tag_addr_a) | ({IDX_W{~aph}} & tag_addr_na);
wire  [WAYS-1:0] tag_we_na = {WAYS{(fill_last & ~fb_fill) | fsc_na}} & vic;
wire  [WAYS-1:0] tag_we_a  = {WAYS{fill_last & ~fb_fill}} & vic;
wire             tag_en_na = (|tag_we_na) | st_rrd | mc_na | cp_ev | pf_rd;

//=============================================================================
// 6)  DATA RAM PORT
//=============================================================================

generate
if (IS_D) begin : g_park

    // write buffer: every store, in program order, on the power-on reset
    assign wb_push = dph_v & hr_base & q_write & (~wbc | (st_done & ~alloc_ok));

    arv_cache_wbuf #(.DEPTH(4), .AW(MAW), .ASYNC_RST_EN(ASYNC_RST_EN)) u_wbuf (
        .clk_i       ( hclk_i                  ),
        .rst_n_i     ( porst_n_i               ),
        .push_i      ( wb_push                 ),
        .push_addr_i ( q_maddr[ADDR_W-1:2]     ),
        .push_data_i ( hwdata_i                ),
        .push_strb_i ( q_strb                  ),
        .push_snp_i  ( q_snoop                 ),
        .pop_i       ( wb_pop                  ),
        .head_addr_o ( wb_head_addr            ),
        .head_data_o ( wb_head_data            ),
        .head_strb_o ( wb_head_strb            ),
        .head_snp_o  ( wb_head_snp             ),
        .full_o      ( wb_full                 ),
        .empty_o     ( wb_empty                )
    );

    // parked store-hit word: written in a cycle without an address-phase read
    // (a write-back store after its allocation: into the filled way)
    // (after a store-allocate the line is resident only if the fill validated it: the
    // held tag outputs are stale once a fill or a buffer commit has written a tag)
    assign park_load  = dph_done & q_write & (st_done ? alloc_ok : hit_eff);
    assign park_way_d = st_done ? vic : hit_w_eff;
    assign wb_dirty_set = park_load & wbc;
    // (REG_HIT: not in a load's data phase, whose RAM output must hold)
    // LATE: written in the first such cycle, taking the RAM from a load's
    // address-phase read if need be (that load reads again, rd_lost), so a
    // store's HREADYOUT never depends on the next transfer. PARK_YIELD (py_en_i):
    // the load keeps the RAM unless a store is in its data phase (it parks next);
    // a load of the parked word takes its bytes from it. REG_HIT: after any
    // address-phase read, the store waiting for it.
    // (park_go from flops, the address phase used once: park_wr only where its
    // write itself matters; with aph_rd the RAM is taken either way)
    assign park_go    = park_v & (st_idle | st_wait | st_mhold | (st_dreg & q_write)) & ~rd_first;
    assign park_defer = RH | (PY & py_en_i & ~(dph_v & q_write));
    assign park_wr    = park_go & ~(aph_rd & park_defer);
    wire   rd_lost_nxt = aph_rd & park_go & ~park_defer;
    arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_rd_lost (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph | st_rrd), .d_i(rd_lost_nxt), .q_o(rd_lost));
    assign park_v_nxt = park_load | (park_v & ~park_wr);

    // (power-on reset: a completed store still parked is written after a hart
    // reset, so a write-back line keeps it)
    arv_ipdff #(.WIDTH(1),   .ARST_EN(ASYNC_RST_EN)) u_park_v (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(1'b1),      .d_i(park_v_nxt),          .q_o(park_v));
    arv_ipdff #(.WIDTH(MAW), .ARST_EN(ASYNC_RST_EN)) u_park_waddr (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(park_load), .d_i(q_addr[ADDR_W-1:2]),  .q_o(park_waddr));
    arv_ipdff #(.WIDTH(32),  .ARST_EN(ASYNC_RST_EN)) u_park_data (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(park_load), .d_i(hwdata_i),            .q_o(park_data));
    arv_ipdff #(.WIDTH(4),   .ARST_EN(ASYNC_RST_EN)) u_park_strb (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(park_load), .d_i(q_strb),              .q_o(park_strb));
    arv_ipdff #(.WIDTH(WAYS), .ARST_EN(ASYNC_RST_EN)) u_park_way (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(park_load), .d_i(park_way_d),        .q_o(park_way));

    // a load to the parked word takes its bytes (the store completing now
    // becomes the parked word at this edge)
    assign fwd_mask_nxt = ~aph_rd ? 4'b0000 :
                          (park_load & (q_addr[ADDR_W-1:2] == haddr_i[ADDR_W-1:2])) ? q_strb :
                          ((park_v & ~park_load & (park_waddr == haddr_i[ADDR_W-1:2])) ? park_strb : 4'b0000);
    // loaded with each address phase, held through the whole data phase
    arv_ipdff #(.WIDTH(4), .ARST_EN(ASYNC_RST_EN)) u_fwd_mask (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(aph), .d_i(fwd_mask_nxt), .q_o(fwd_mask));

    wire   fwd_ok   = st_idle | st_dreg;
    assign fwd_lane = {{8{fwd_mask[3] & fwd_ok}}, {8{fwd_mask[2] & fwd_ok}},
                       {8{fwd_mask[1] & fwd_ok}}, {8{fwd_mask[0] & fwd_ok}}};
    assign ram_word = way_word | (park_data & fwd_lane & {32{~rd_fb & ~st_resp}});

    // memory port: buffer drain when no read request is offered
    assign drain_valid = ~wb_empty & ~st_freq & ~st_ureq & ~wbb_v & ~hold_eff & ~pf_offer;
    assign wb_pop      = drain_valid & mreq_ready_i;

    // snooped store: one-cycle notice to the I-cache when the memory port takes
    // it (a fill accepted later reads the new word; one in flight is not validated)
    wire        snoop_nxt = wb_pop & wb_head_snp;
    wire [31:0] snoop_a   = {{(32-ADDR_W){1'b0}}, wb_head_addr, 2'b00};
    arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_snoop_v (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(1'b1),      .d_i(snoop_nxt), .q_o(snoop_valid_o));
    arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_snoop_a (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(snoop_nxt), .d_i(snoop_a),   .q_o(snoop_addr_o));

end else begin : g_no_park

    assign wb_push      = 1'b0;
    assign wb_full      = 1'b0;
    assign wb_empty     = 1'b1;
    assign wb_head_addr = {MAW{1'b0}};
    assign wb_head_data = 32'h0;
    assign wb_head_strb = 4'h0;
    assign wb_head_snp  = 1'b0;
    assign wb_pop       = 1'b0;
    assign drain_valid  = 1'b0;
    assign park_load    = 1'b0;
    assign wb_dirty_set = 1'b0;
    assign park_wr      = 1'b0;
    assign park_go      = 1'b0;
    assign park_defer   = 1'b0;
    assign rd_lost      = 1'b0;
    assign park_v       = 1'b0;
    assign park_v_nxt   = 1'b0;
    assign park_waddr   = {MAW{1'b0}};
    assign park_data    = 32'h0;
    assign park_strb    = 4'h0;
    assign fwd_mask     = 4'h0;
    assign fwd_mask_nxt = 4'h0;
    assign fwd_lane     = 32'h0;
    assign ram_word     = way_word;
    assign park_way     = {WAYS{1'b0}};
    assign park_way_d   = {WAYS{1'b0}};
    assign snoop_valid_o = 1'b0;
    assign snoop_addr_o  = 32'h0;
    wire   d_side_unused = (|hwdata_i) | (|q_strb) | q_snoop | wb_push | wb_pop | park_v_nxt | park_load | wb_head_snp | park_wr |
                           (|park_waddr) | (|fwd_mask) | (|fwd_mask_nxt) | (|fwd_lane) | st_wait;

end
endgenerate

//-----------------------------------------------------------------------------
// Write-back (WB_EN): dirty bits, line copy, write-back buffer (power-on reset)
//   The copy reads the line's words from the data RAM, one per free cycle, into
//   the buffer; the tag is read in the start cycle and taken the cycle after.
//   The buffer then offers one incrementing LINE_WORDS write (its first word
//   with the request, the others on mwvalid / mwready), after any demand
//   request and before the write buffer drains (it is older than every entry:
//   a copy starts only with the write buffer empty).
//-----------------------------------------------------------------------------
generate
if (WBE) begin : g_wb
    reg  [WAYS*SETS-1:0] dirty_nxt;
    wire     [WAYS-1:0] cp_way;
    wire                cp_tcap;
    wire                cp_rq;
    wire    [OFF_W-1:0] cp_rk;
    wire    [TAG_W-1:0] cp_tag;
    reg     [TAG_W-1:0] cp_tag_sel;
    reg          [31:0] cp_word_sel;
    wire                wbb_acc;
    wire    [OFF_W-1:0] wbb_ptr;
    wire [LINE_WORDS*32-1:0] wbb_data;
    integer             dw, cw;

    assign cp_rd_na = cp_v & ~cp_k[OFF_W] & ~park_go & ~fill_wr_na & ~st_rpl & ~st_rrd;
    assign cp_rd    = cp_rd_na & ~aph_rd;
    assign cp_done = cp_rq & (cp_rk == {OFF_W{1'b1}});

    arv_ipdff #(.WIDTH(1),     .ARST_EN(ASYNC_RST_EN)) u_cp_v (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(cp_start | cp_done), .d_i(cp_start),   .q_o(cp_v));
    arv_ipdff #(.WIDTH(IDX_W), .ARST_EN(ASYNC_RST_EN)) u_cp_idx (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(cp_start),           .d_i(cp_idx_nxt), .q_o(cp_idx));
    arv_ipdff #(.WIDTH(WAYS),  .ARST_EN(ASYNC_RST_EN)) u_cp_way (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(cp_start),           .d_i(cp_way_nxt), .q_o(cp_way));
    arv_ipdff #(.WIDTH(OFF_W+1), .ARST_EN(ASYNC_RST_EN)) u_cp_k (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(cp_start | cp_rd),
                .d_i(cp_start ? {(OFF_W+1){1'b0}} : (cp_k + {{OFF_W{1'b0}}, 1'b1})), .q_o(cp_k));
    arv_ipdff #(.WIDTH(1),     .ARST_EN(ASYNC_RST_EN)) u_cp_tcap (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),               .d_i(cp_start),   .q_o(cp_tcap));
    arv_ipdff #(.WIDTH(1),     .ARST_EN(ASYNC_RST_EN)) u_cp_rq (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(1'b1),               .d_i(cp_rd),      .q_o(cp_rq));
    arv_ipdff #(.WIDTH(OFF_W), .ARST_EN(ASYNC_RST_EN)) u_cp_rk (
                .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(cp_rd),              .d_i(cp_k[OFF_W-1:0]), .q_o(cp_rk));

    always @(*) begin
        cp_tag_sel  = {TAG_W{1'b0}};
        cp_word_sel = 32'h0;
        for (cw = 0; cw < WAYS; cw = cw + 1) begin
            cp_tag_sel  = cp_tag_sel  | (tag_rdata[cw*TAG_W +: TAG_W] & {TAG_W{cp_way[cw]}});
            cp_word_sel = cp_word_sel | (data_rdata[cw*32 +: 32]      & {32{cp_way[cw]}});
        end
    end
    arv_ipdff #(.WIDTH(TAG_W), .ARST_EN(ASYNC_RST_EN)) u_cp_tag (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(cp_tcap), .d_i(cp_tag_sel), .q_o(cp_tag));

    // dirty bits: set by a write-back store, cleared by the copy of the line
    always @(*) begin
        dirty_nxt = dirty_bits;
        for (dw = 0; dw < WAYS; dw = dw + 1) begin
            if (cp_done && cp_way[dw])        dirty_nxt[dw*SETS + {{(32-IDX_W){1'b0}}, cp_idx}] = 1'b0;
            if (wb_dirty_set && park_way_d[dw]) dirty_nxt[dw*SETS + q_idx_x] = 1'b1;
        end
    end
    arv_ipdff #(.WIDTH(WAYS*SETS), .ARST_EN(ASYNC_RST_EN)) u_dirty (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(cp_done | wb_dirty_set), .d_i(dirty_nxt), .q_o(dirty_bits));

    // write-back buffer
    genvar gb;
    for (gb = 0; gb < LINE_WORDS; gb = gb + 1) begin : g_wbb
        arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_wbb_d (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(cp_rq & (cp_rk == gb)), .d_i(cp_word_sel), .q_o(wbb_data[gb*32 +: 32]));
    end
    wire wbb_last = wbb_acc & mwready_i & (wbb_ptr == {OFF_W{1'b1}});
    assign wbb_offer  = wbb_v & ~wbb_acc & ~st_freq & ~st_ureq & ~hold_eff & ~pf_offer;
    assign wbb_stream = wbb_acc;
    wire wbb_take = wbb_offer & mreq_ready_i;
    assign wb_ev_o = wbb_take;
    arv_ipdff #(.WIDTH(1),     .ARST_EN(ASYNC_RST_EN)) u_wbb_v (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(cp_done | wbb_last), .d_i(cp_done), .q_o(wbb_v));
    arv_ipdff #(.WIDTH(1),     .ARST_EN(ASYNC_RST_EN)) u_wbb_acc (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(wbb_take | wbb_last), .d_i(wbb_take), .q_o(wbb_acc));
    arv_ipdff #(.WIDTH(OFF_W), .ARST_EN(ASYNC_RST_EN)) u_wbb_ptr (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(wbb_take | (wbb_acc & mwready_i)),
                .d_i(wbb_take ? {{(OFF_W-1){1'b0}}, 1'b1} : (wbb_ptr + {{(OFF_W-1){1'b0}}, 1'b1})), .q_o(wbb_ptr));
    arv_ipdff #(.WIDTH(MAW),   .ARST_EN(ASYNC_RST_EN)) u_wbb_addr (
                .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(cp_done), .d_i({cp_tag, cp_idx, {OFF_W{1'b0}}}), .q_o(wbb_addr));
    // the word on the port: word 0 with the request, then the pointer's
    wire    [OFF_W-1:0] wbb_sel = wbb_acc ? wbb_ptr : {OFF_W{1'b0}};
    reg          [31:0] wbb_mux;
    integer             bw;
    always @(*) begin
        wbb_mux = 32'h0;
        for (bw = 0; bw < LINE_WORDS; bw = bw + 1)
            wbb_mux = wbb_mux | (wbb_data[bw*32 +: 32] & {32{({{(32-OFF_W){1'b0}}, wbb_sel} == bw)}});
    end
    assign wbb_word = wbb_mux;
end else begin : g_no_wb
    assign wb_ev_o = 1'b0;
    assign dirty_bits = {(WAYS*SETS){1'b0}};
    assign cp_v       = 1'b0;
    assign cp_rd      = 1'b0;
    assign cp_rd_na   = 1'b0;
    assign cp_idx     = {IDX_W{1'b0}};
    assign cp_k       = {(OFF_W+1){1'b0}};
    assign cp_done    = 1'b0;
    assign wbb_v      = 1'b0;
    assign wbb_offer  = 1'b0;
    assign wbb_stream = 1'b0;
    assign wbb_addr   = {MAW{1'b0}};
    assign wbb_word   = 32'h0;
    wire   wb_unused  = cp_start | (|cp_idx_nxt) | (|cp_way_nxt) | wb_mode_i | (|dirty_set) | ev_dirty | cp_rd;
end
endgenerate

wire   data_en_na = fill_wr_na | drain_na | st_rpl | park_go | cp_rd_na | st_rrd;
// (a fill word goes before the copy engine, which goes before the buffer's later writes;
// none while a REG_HIT / MICROTAG read still uses the RAM output: a write may change it)
assign ram_free_na = ~(park_go | st_rrd | st_rpl | ((RH | MT) & ((st_idle & dph_v & ~q_write) | st_dreg)));
wire [WAYS*4-1:0] data_we_na;
wire [WAYS*4-1:0] data_we_a;
genvar gd;
generate
for (gd = 0; gd < WAYS; gd = gd + 1) begin : g_dwe
    assign data_we_na[gd*4 +: 4] = ((fill_wr_na | drain_na) & vic[gd]) ? 4'b1111 :
                                   ((park_go & park_way[gd]) ? park_strb : 4'b0000);
    assign data_we_a[gd*4 +: 4]  = (blk_wr & vic[gd]) ? 4'b1111 :
                                   ((park_go & ~park_defer & park_way[gd]) ? park_strb : 4'b0000);
    assign data_we[gd*4 +: 4]    = aph_rd ? data_we_a[gd*4 +: 4] : data_we_na[gd*4 +: 4];
end
endgenerate

// read data: the way that hit, or the victim when the transfer ends after a fill
// (REG_HIT / MICROTAG: from flops only, the tag compare never reaches HRDATA)
assign rd_sel = st_done ? vic : ((RH || MT) ? (st_dreg ? hit_wq : mt_way_q) : hit_w_eff);
integer mw;
always @(*) begin
    way_word = 32'h0;
    for (mw = 0; mw < WAYS; mw = mw + 1)
        way_word = way_word | (data_rdata[mw*32 +: 32] & {32{(WAYS == 1) | rd_sel[mw]}} & ~fwd_lane &
                              {32{~rd_fb & ~st_resp}});
end
wire [DATA_AW-1:0] data_addr_na = (fill_wr_na | drain_na) ? {fl_idx, (drain_na ? drain_k : beat_word)} :
                                  (st_rpl | rrd_ram) ? {q_idx, q_word} :
                                  cp_rd_na ? {cp_idx, cp_k[OFF_W-1:0]} : park_waddr[DATA_AW-1:0];
wire [DATA_AW-1:0] data_addr_a  = blk_wr ? {fl_idx, beat_word} :
                                  (st_rpl | rrd_ram) ? {q_idx, q_word} :
                                  ~(park_go & ~park_defer) ? {a_idx, a_word} : park_waddr[DATA_AW-1:0];
assign data_addr  = ({DATA_AW{aph_rd}} & data_addr_a) | ({DATA_AW{~aph_rd}} & data_addr_na);
wire        [31:0] data_wdata_na = fill_wr_na ? mrdata_i : (drain_na ? drain_word : park_data);
wire        [31:0] data_wdata_a  = blk_wr ? mrdata_i : park_data;
assign data_wdata = ({32{aph_rd}} & data_wdata_a) | ({32{~aph_rd}} & data_wdata_na);

// a read enables every way, a write only the way(s) written (the others hold)
wire [WAYS-1:0] data_we_w_na;
wire [WAYS-1:0] data_we_w_a;
genvar ge;
generate
for (ge = 0; ge < WAYS; ge = ge + 1) begin : g_ram_en
    assign data_we_w_na[ge] = |data_we_na[ge*4 +: 4];
    assign data_we_w_a[ge]  = |data_we_a[ge*4 +: 4];
end
endgenerate
wire [WAYS-1:0] tag_en_w_na  = {WAYS{tag_en_na}} & ((|tag_we_na) ? tag_we_na : {WAYS{1'b1}});
wire [WAYS-1:0] tag_en_w_a   = (|tag_we_a) ? tag_we_a : {WAYS{1'b1}};
wire [WAYS-1:0] data_en_w_na = {WAYS{data_en_na}} & ((|data_we_w_na) ? data_we_w_na : {WAYS{1'b1}});
wire [WAYS-1:0] data_en_w_a  = (|data_we_w_a) ? data_we_w_a : {WAYS{1'b1}};
assign tag_en_o     = ({WAYS{aph}} & tag_en_w_a) | ({WAYS{~aph}} & tag_en_w_na);
assign tag_we_o     = tag_we;
assign tag_addr_o   = tag_addr;
assign tag_wdata_o  = (~aph & fsc_na) ? fb_tag : q_tag;
assign tag_rdata    = tag_rdata_i;
assign data_en_o    = ({WAYS{aph_rd}} & data_en_w_a) | ({WAYS{~aph_rd}} & data_en_w_na);
assign data_we_o    = data_we;
assign data_addr_o  = data_addr;
assign data_wdata_o = data_wdata;
assign data_rdata   = data_rdata_i;

// read data: the RAM (with any parked bytes), the uncached word or the first word of
// a buffered fill (from the memory port), or a word of the fill buffer
assign rd_fb   = st_idle & fbh_q;
assign hrdata_o = ram_word | (fb_word_q & {32{rd_fb}}) | (rsp_data & {32{st_resp}});

// the word (and its error) of a miss through the buffer or of an uncached read, captured as it arrives;
// the transfer completes from it in S_RESP: no port input reaches HREADYOUT / HRDATA / HRESP
wire rsp_cap = mrvalid_i & (st_uwait | (st_fill & fb_fill)) & ~discard;
arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_rsp_data (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(rsp_cap), .d_i(mrdata_i), .q_o(rsp_data));
arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_rsp_err (
            .clk_i(hclk_i), .rst_n_i(hrst_n_i), .en_i(rsp_cap), .d_i(mrerr_i),  .q_o(rsp_err));

//=============================================================================
// 7)  MEMORY PORT
//=============================================================================

// (a synchronous hart reset clears the state only at the next edge: no new
// demand request in its cycle)
localparam [4:0] LINE_LEN = (LINE_WORDS == 16) ? 5'd0 : LINE_WORDS[4:0];
assign rd_off       = ((st_freq | st_ureq) & ~req_withdraw & hrst_n_i) | pf_offer;
assign mreq_valid_o = hold_eff | rd_off | wbb_offer | drain_valid;
assign mreq_addr_o  = hold_eff ? hold_addr : ((st_freq | st_ureq) ? q_maddr[ADDR_W-1:2] :
                      (wbb_offer ? wbb_addr : (pf_offer ? pf_addr : wb_head_addr)));
assign mreq_len_o   = hold_eff ? hold_len  : ((wbb_offer | pf_offer) ? LINE_LEN : req_len);
assign mreq_write_o = (wbb_offer | drain_valid) & ~hold_eff;
assign mreq_wrap_o  = hold_eff ? hold_wrap : st_freq;
assign mwvalid_o    = wbb_offer | wbb_stream | drain_valid;
assign mwdata_o     = (wbb_offer | wbb_stream) ? wbb_word : wb_head_data;
assign mwstrb_o     = (wbb_offer | wbb_stream) ? 4'b1111  : wb_head_strb;

// (WB_EN: a walk in progress or pending still has lines to write back)
assign wbuf_empty_o = wb_empty & ~wbb_v & ~cp_v & ~m_walk;

// every edge the cache needs, so that its clock may be gated with this request: the invalidate and snoop
// pulses it receives (I), and the edge that clears the snoop pulse it sends (D)
assign hclk_en_o    = (hsel_i & htrans_i[1]) | dph_v | ~st_idle | fb_v | vp | park_v | ~wb_empty | (rd_owed != 5'd0) | hold_eff | m_busy |
                      m_excl | cp_v | wbb_v | (IS_D & clean_req_i) | wc_clk | maint_pend_i | pf_offer | pf_clk |
                      ((~IS_D) & (inval_i | snoop_valid_i)) | (IS_D & snoop_valid_o);

// the write word is taken with its request (the controller grants both together)
wire core_unused = mwready_i | py_en_i | (|pf_idx_x) | read_presented | st_fwait | st_evict | st_mhold | own | cp_k[OFF_W] | (|park_way_d) | hsize_i[2] | htrans_i[0] | st_done | st_err1 | st_err2 | (|q_maddr[1:0]) | (|q_maddr[31:ADDR_W-1]) | mt_hit_q | (|mt_way_q) | rd_lost | (|rd_sel) | discard_i | inval_i | snoop_valid_i | q_fetch | rd_first |
                   (|snoop_addr_i) | (|park_waddr[MAW-1:DATA_AW]);

endmodule
`default_nettype wire
