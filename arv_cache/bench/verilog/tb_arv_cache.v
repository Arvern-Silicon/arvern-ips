//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    tb_arv_cache
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : tb_arv_cache.v
// Module Description : Testbench for arv_icache and arv_dcache.
//                        + both caches on one back end: arv_sdram_controller
//                          (NR_PORTS = 2, I on port 0, D on port 1) with
//                          sdram_model, or mem_native_model (BACKEND_NATIVE)
//                        + hclk / clk_mem from one time base, SDRAM pins
//                          through transport delays (as the controller
//                          bench), power-on reset and a separate hart reset
//                          the tests pulse (the caches' hrst_n_i only)
//                        + one AHB-Lite manager per side, fed from a queue:
//                          I = word reads (fetch tag 0, sometimes another
//                          tag), random discard notice; D = byte / half /
//                          word reads and writes, hart tag 1 or SBA tag 9;
//                          both obey AHB-Lite (address held under wait
//                          states, pipelined data phases, ERROR: the next
//                          transfer randomly kept or cancelled)
//                        + a second subordinate on each bus (ahb_dummy_sub)
//                        + an APB4 driver per cache
//                        + a passive observer: shadow-memory scoreboard,
//                          residency model (hit / miss expectations),
//                          memory-port protocol monitor, write-buffer and
//                          snoop contract checks, discard contract checks
//                      Build knobs (defines, see sim/rtl_sim/bin/sim_configs.py):
//                      SIZE_KB (I_SIZE_KB, D_SIZE_KB), WAYS, LINE_WORDS,
//                      HIT_MICROTAG / HIT_REG_I (the I-cache HIT_MODE "REG" with MICROTAG_N micro-tags / none),
//                      MICROTAG_N, PREFETCH, D_HIT_MT / D_HIT_REG (the same for the D-cache, D_MICROTAG_N),
//                      WP_WT_WB (WRITE_BACK = 1), UC_WINDOWS, UC_ALIAS_BIT,
//                      SU_MODE_EN, ASYNC_RST_EN, CLK_RATIO, BACKEND_NATIVE,
//                      REGION_WB, DISCARD_MAX_LAT, FETCH_HMASTER, FS_ON (FEAT.FS_EN set before every test),
//                      PY_ON (FEAT.PY_EN set before every test, D HIT_MODE "LATE"),
//                      PREFETCH / D_PREFETCH (each cache's PREFETCH),
//                      DP_ON (D FEAT.PF_EN set before every test; the I
//                      side's follows pf_want), TM, SEED.
//                      The test file is `included as stimulus.v.
//----------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_arv_cache;

//=============================================================================
// Build knobs
//=============================================================================
`ifndef SIZE_KB
 `define SIZE_KB 16
`endif
`ifndef I_SIZE_KB
 `define I_SIZE_KB `SIZE_KB
`endif
`ifndef D_SIZE_KB
 `define D_SIZE_KB `SIZE_KB
`endif
`ifndef WAYS
 `define WAYS 1
`endif
`ifndef LINE_WORDS
 `define LINE_WORDS 8
`endif
`ifndef FS_ON
 `define FS_ON 1
`endif
`ifndef PY_ON
 `define PY_ON 1
`endif
`ifndef D_PREFETCH
 `define D_PREFETCH 0
`endif
`ifndef DP_ON
 `define DP_ON 0
`endif
`ifndef MICROTAG_N
 `define MICROTAG_N 8
`endif
`ifndef D_MICROTAG_N
 `define D_MICROTAG_N 8
`endif
`ifndef PREFETCH
 `define PREFETCH 0
`endif
`ifndef UC_WINDOWS
 `define UC_WINDOWS 0
`endif
`ifndef UC_ALIAS_BIT
 `define UC_ALIAS_BIT -1
`endif
`ifndef SU_MODE_EN
 `define SU_MODE_EN 1
`endif
`ifndef ASYNC_RST_EN
 `define ASYNC_RST_EN 1
`endif
`ifndef CLK_RATIO
 `define CLK_RATIO 3
`endif
`ifndef REGION_WB
 `define REGION_WB 14
`endif
`ifndef DISCARD_MAX_LAT
 `define DISCARD_MAX_LAT 1
`endif
`ifndef FETCH_HMASTER
 `define FETCH_HMASTER 0
`endif
`ifndef TM
 `define TM 9.846
`endif
`ifndef TIMEOUT_CYC
 `define TIMEOUT_CYC 4000000
`endif
`ifndef SEED
 `define SEED 1
`endif
`ifdef HIT_REG_I
 `define TB_HIT_MODE "REG"
 `define TB_MICROTAG_N 0
 `define I_HIT_FLOP
`elsif HIT_MICROTAG
 `define TB_HIT_MODE "REG"
 `define TB_MICROTAG_N `MICROTAG_N
 `define I_HIT_FLOP
`else
 `define TB_HIT_MODE "LATE"
 `define TB_MICROTAG_N 0
`endif
`ifdef D_HIT_MT
 `define TB_D_HIT_MODE "REG"
 `define TB_D_MICROTAG_N `D_MICROTAG_N
 `define D_HIT_FLOP
`elsif D_HIT_REG
 `define TB_D_HIT_MODE "REG"
 `define TB_D_MICROTAG_N 0
 `define D_HIT_FLOP
`else
 `define TB_D_HIT_MODE "LATE"
 `define TB_D_MICROTAG_N 0
`endif
`ifdef WP_WB
initial $fatal(1, "WP_WB is retired: use WP_WT_WB (WRITE_BACK = 1, the bench sets CTRL.WB)");
`endif
`ifdef PARK_YIELD
initial $fatal(1, "PARK_YIELD is retired: park yield is built in every LATE D-cache (PY_ON 0 / 1)");
`endif
`ifdef WP_WT_WB
 `define TB_WRITE_BACK 1
`else
 `define TB_WRITE_BACK 0
`endif

localparam integer R        = `CLK_RATIO;
localparam integer LW       = `LINE_WORDS;
localparam integer LWB      = (LW == 4) ? 2 : (LW == 8) ? 3 : 4;
localparam integer WAYS     = `WAYS;
localparam integer RWB      = `REGION_WB;               // region word-address bits (<= 17: SDRAM bank 0, rows 0..255)
localparam integer NW       = 1 << RWB;                 // words in the cached region
localparam integer NL       = NW / LW;                  // lines in the cached region
localparam integer I_SETS   = (`I_SIZE_KB * 1024) / (4 * LW * WAYS);
localparam integer D_SETS   = (`D_SIZE_KB * 1024) / (4 * LW * WAYS);
localparam integer UCB      = `UC_ALIAS_BIT;
localparam [31:0]  UC_MASK  = (UCB >= 0) ? (32'h1 << (UCB & 31)) : 32'h0;
`ifdef REGION_HI
localparam [31:0]  BASE     = 32'hFFFF_0000;            // cached region at the top of the map (native back end)
`else
localparam [31:0]  BASE     = 32'h4000_0000;            // cached region (its alias: BASE | UC_MASK)
`endif
localparam [31:0]  DMY_BASE = 32'h1000_0000;            // the other subordinate
localparam [3:0]   FETCH    = `FETCH_HMASTER;
localparam [3:0]   HART_D   = 4'h1;
localparam [3:0]   SBA      = 4'h9;
localparam [3:0]   SNOOP_HM = 4'h9;
localparam [3:0]   SNOOP_MK = 4'hF;
`ifdef NOALLOC_HM                                   // the D-cache's second class (never allocates, not snooped)
localparam [3:0]   NA_HM    = `NOALLOC_HM;
localparam [3:0]   NA_MK    = 4'hF;
`else
localparam [3:0]   NA_HM    = 4'h0;
localparam [3:0]   NA_MK    = 4'h0;
`endif
function na_class;                                  // the manager is in a class that never allocates
    input [3:0] mst;
    begin
        na_class = ((mst & SNOOP_MK) == (SNOOP_HM & SNOOP_MK)) || ((NA_MK != 4'h0) && ((mst & NA_MK) == (NA_HM & NA_MK)));
    end
endfunction
localparam integer DISC_LAT = `DISCARD_MAX_LAT;
`ifdef I_HIT_FLOP
localparam integer I_HIT_MAXW = 1;
`else
localparam integer I_HIT_MAXW = 0;
`endif
`ifdef D_HIT_FLOP
localparam integer D_HIT_MAXW = 1;
`else
localparam integer D_HIT_MAXW = 0;
`endif
`ifdef WP_WT_WB
localparam         WB_POSSIBLE = 1'b1;
`else
localparam         WB_POSSIBLE = 1'b0;
`endif
localparam real    TM       = `TM;

// SDRAM controller / model geometry (as the controller bench)
localparam integer ROW_W    = 13;
localparam integer COL_W    = 10;
localparam integer SD_AW    = 2 + ROW_W + COL_W - 1;    // 24
localparam integer MROWB    = 8;                        // row bits stored by the model
localparam integer MEM_AW   = 2 + MROWB + COL_W;        // model halfwords
localparam integer INIT_W   = 100;
localparam integer T_REFI   = 793;
localparam real    PH       = 0.0;
localparam real    TCO      = 1.5;
localparam real    TBRD     = 1.0;

//=============================================================================
// Error reporting
//=============================================================================
integer errors;
initial errors = 0;
`define TB_ERR(msg) begin errors = errors + 1; if (errors <= 60) $display msg; end

//=============================================================================
// Clocks and resets
//=============================================================================
reg             clk_mem;
reg             hclk;
initial begin clk_mem = 1'b0; hclk = 1'b0; end
always #(TM / 2.0)       clk_mem = ~clk_mem;
always #(TM * R / 2.0)   hclk    = ~hclk;

reg             por_n;                              // power-on reset, asynchronous
reg             porst_n;                            // ... synchronised to hclk (caches porst_n_i, controller)
reg             mrst_n;                             // ... synchronised to clk_mem
reg             hart_n;                             // hart / system reset request (tests pulse it)
initial begin
    por_n = 1'b0; hart_n = 1'b1; porst_n = 1'b0; mrst_n = 1'b0;
    #(TM * R * 5.3) por_n = 1'b1;
end
always @(posedge hclk)    porst_n <= por_n;
always @(posedge clk_mem) mrst_n  <= por_n;
wire            c_hrst_n = porst_n & hart_n;        // the caches' hrst_n_i

integer         hcyc;
integer         hrst_cnt;                           // falling edges of the hart reset
initial begin hcyc = 0; hrst_cnt = 0; end
always @(negedge c_hrst_n) hrst_cnt = hrst_cnt + 1;

//=============================================================================
// Address helpers
//=============================================================================
function in_region;                                 // a cached-region address (or its alias)
    input [31:0] a;
    begin
        in_region = (((a & ~UC_MASK) >> (RWB + 2)) == (BASE >> (RWB + 2)));
    end
endfunction

function [31:0] A;                                  // byte address of region word w
    input integer w;
    begin
        A = BASE | ((w % NW) << 2);
    end
endfunction

function [31:0] AU;                                 // its uncached alias
    input integer w;
    begin
        AU = A(w) | UC_MASK;
    end
endfunction

function integer wofs;                              // region word of an address
    input [31:0] a;
    begin
        wofs = (a >> 2) & (NW - 1);
    end
endfunction

function integer lofs;                              // region line of an address
    input [31:0] a;
    begin
        lofs = (a >> (LWB + 2)) & (NL - 1);
    end
endfunction

function [3:0] lanes;
    input [1:0] a;
    input [2:0] sz;
    begin
        lanes = (sz == 3'd2) ? 4'hf : (sz == 3'd1) ? (a[1] ? 4'hc : 4'h3) : (4'h1 << a);
    end
endfunction

function lanes_eq;                                  // equal on the active byte lanes
    input [31:0] x;
    input [31:0] y;
    input  [3:0] ln;
    integer      k;
    begin
        lanes_eq = 1'b1;
        for (k = 0; k < 4; k = k + 1)
            if (ln[k] && (x[k*8 +: 8] !== y[k*8 +: 8])) lanes_eq = 1'b0;
    end
endfunction

function [31:0] pat;                                // preload pattern
    input integer w;
    reg   [31:0]  x;
    begin
        x   = w;
        pat = (x * 32'h9E37_79B1) ^ 32'hA5C3_0F96 ^ (x << 20);
    end
endfunction

//=============================================================================
// AHB buses (bench interconnect: the cache and a dummy subordinate)
//=============================================================================
// I side
reg      [31:0] i_haddr;
reg       [1:0] i_htrans;
reg       [3:0] i_hprot;
reg       [2:0] i_hsize;
reg             i_hwrite;
reg      [31:0] i_hwdata;
reg       [3:0] i_hmaster;
reg             i_discard;                          // cache_inst_discard_i
reg             i_inval;                            // cache_inst_inval_i
integer         i_tag;                              // bench sideband: queue slot of the address phase
wire            ic_hreadyout, ic_hresp;
wire     [31:0] ic_hrdata;
wire            i_dm_hreadyout, i_dm_hresp;
wire     [31:0] i_dm_hrdata;
reg       [1:0] i_own;                              // data-phase owner: 0 none, 1 cache, 2 dummy
wire            i_hsel_c = in_region(i_haddr);
wire            i_hsel_d = ~i_hsel_c;
wire            i_hready = (i_own == 2'd1) ? ic_hreadyout : (i_own == 2'd2) ? i_dm_hreadyout : 1'b1;
wire            i_hresp  = (i_own == 2'd1) ? ic_hresp : 1'b0;
wire     [31:0] i_hrdata = (i_own == 2'd2) ? i_dm_hrdata : ic_hrdata;
always @(posedge hclk or negedge c_hrst_n)
    if (!c_hrst_n)            i_own <= 2'd0;
    else if (i_hready === 1'b1) i_own <= i_hsel_c ? 2'd1 : (i_htrans[1] ? 2'd2 : 2'd0);

// D side
reg      [31:0] d_haddr;
reg       [1:0] d_htrans;
reg       [2:0] d_hsize;
reg             d_hwrite;
reg       [3:0] d_hprot;
reg       [3:0] d_hmaster;
reg      [31:0] d_hwdata;
integer         d_tag;
wire            dc_hreadyout, dc_hresp;
wire     [31:0] dc_hrdata;
wire            d_dm_hreadyout, d_dm_hresp;
wire     [31:0] d_dm_hrdata;
reg       [1:0] d_own;
wire            d_hsel_c = in_region(d_haddr);
wire            d_hsel_d = ~d_hsel_c;
wire            d_hready = (d_own == 2'd1) ? dc_hreadyout : (d_own == 2'd2) ? d_dm_hreadyout : 1'b1;
wire            d_hresp  = (d_own == 2'd1) ? dc_hresp : 1'b0;
wire     [31:0] d_hrdata = (d_own == 2'd2) ? d_dm_hrdata : dc_hrdata;
always @(posedge hclk or negedge c_hrst_n)
    if (!c_hrst_n)            d_own <= 2'd0;
    else if (d_hready === 1'b1) d_own <= d_hsel_c ? 2'd1 : (d_htrans[1] ? 2'd2 : 2'd0);

initial begin
    i_haddr = DMY_BASE; i_htrans = 2'b00; i_hprot = 4'b0010; i_hmaster = FETCH; i_hsize = 3'd2; i_hwrite = 1'b0; i_hwdata = 32'h0; i_discard = 1'b0; i_inval = 1'b0; i_tag = 0;
    d_haddr = DMY_BASE; d_htrans = 2'b00; d_hsize = 3'd2; d_hwrite = 1'b0; d_hprot = 4'b0011; d_hmaster = HART_D;
    d_hwdata = 32'h0; d_tag = 0;
end

ahb_dummy_sub #(.SEED0(`SEED ^ 32'h0000_1001)) u_i_dummy (
    .hclk_i (hclk), .rst_n_i (c_hrst_n), .hsel_i (i_hsel_d), .haddr_i (i_haddr), .htrans_i (i_htrans),
    .hready_i (i_hready), .hreadyout_o (i_dm_hreadyout), .hrdata_o (i_dm_hrdata), .hresp_o (i_dm_hresp));
ahb_dummy_sub #(.SEED0(`SEED ^ 32'h0000_2002)) u_d_dummy (
    .hclk_i (hclk), .rst_n_i (c_hrst_n), .hsel_i (d_hsel_d), .haddr_i (d_haddr), .htrans_i (d_htrans),
    .hready_i (d_hready), .hreadyout_o (d_dm_hreadyout), .hrdata_o (d_dm_hrdata), .hresp_o (d_dm_hresp));

ahb_lite_checker #(.NAME("I")) u_i_chk (
    .hclk_i (hclk), .rst_n_i (c_hrst_n), .hsel_i (i_hsel_c), .haddr_i (i_haddr), .htrans_i (i_htrans),
    .hsize_i (i_hsize), .hready_i (i_hready), .hreadyout_i (ic_hreadyout), .hresp_i (ic_hresp));
ahb_lite_checker #(.NAME("D")) u_d_chk (
    .hclk_i (hclk), .rst_n_i (c_hrst_n), .hsel_i (d_hsel_c), .haddr_i (d_haddr), .htrans_i (d_htrans),
    .hsize_i (d_hsize), .hready_i (d_hready), .hreadyout_i (dc_hreadyout), .hresp_i (dc_hresp));

//=============================================================================
// APB buses
//=============================================================================
reg             i_psel, i_penable, i_pwrite, i_psmode;
reg       [7:0] i_paddr;
reg      [31:0] i_pwdata;
reg       [3:0] i_pstrb;
reg       [2:0] i_pprot;
wire            ic_pready, ic_pslverr;
wire     [31:0] ic_prdata;
reg             d_psel, d_penable, d_pwrite, d_psmode;
reg       [7:0] d_paddr;
reg      [31:0] d_pwdata;
reg       [3:0] d_pstrb;
reg       [2:0] d_pprot;
wire            dc_pready, dc_pslverr;
wire     [31:0] dc_prdata;
initial begin
    i_psel = 1'b0; i_penable = 1'b0; i_pwrite = 1'b0; i_psmode = 1'b0; i_paddr = 8'h0; i_pwdata = 32'h0; i_pstrb = 4'h0; i_pprot = 3'b001;
    d_psel = 1'b0; d_penable = 1'b0; d_pwrite = 1'b0; d_psmode = 1'b0; d_paddr = 8'h0; d_pwdata = 32'h0; d_pstrb = 4'h0; d_pprot = 3'b001;
end

//=============================================================================
// Caches
//=============================================================================
wire            ic_hclk_en, dc_hclk_en;
// GATED_HCLK: each cache and its RAMs run on hclk gated by the cache's own hclk_en_o (a
// latch clock gate), open while a reset is asserted (a synchronous-reset build resets on
// clock edges); otherwise both run on hclk
`ifdef GATED_HCLK
reg             ic_gate, dc_gate;
always @(*) if (!hclk) begin
    ic_gate = (ic_hclk_en !== 1'b0) | ~c_hrst_n | ~porst_n;
    dc_gate = (dc_hclk_en !== 1'b0) | ~c_hrst_n | ~porst_n;
end
wire            ic_hclk = hclk & ic_gate;
wire            dc_hclk = hclk & dc_gate;
`else
wire            ic_gate = 1'b1;
wire            dc_gate = 1'b1;
wire            ic_hclk = hclk;
wire            dc_hclk = hclk;
`endif
// memory ports
wire            ic_mreq_valid, ic_mreq_ready, ic_mreq_write, ic_mreq_wrap;
wire     [29:0] ic_mreq_addr;
wire      [4:0] ic_mreq_len;
wire            ic_mwvalid, ic_mwready;
wire     [31:0] ic_mwdata;
wire      [3:0] ic_mwstrb;
wire            ic_mrvalid, ic_mrlast, ic_mrerr, ic_mrtrunc;
wire     [31:0] ic_mrdata;
wire            dc_mreq_valid, dc_mreq_ready, dc_mreq_write, dc_mreq_wrap;
wire     [29:0] dc_mreq_addr;
wire      [4:0] dc_mreq_len;
wire            dc_mwvalid, dc_mwready;
wire     [31:0] dc_mwdata;
wire      [3:0] dc_mwstrb;
wire            dc_mrvalid, dc_mrlast, dc_mrerr, dc_mrtrunc;
wire     [31:0] dc_mrdata;
// D-side sideband
wire            dc_wbuf_empty;
wire            dc_clean_ack;
reg             d_clean_req;
initial d_clean_req = 1'b0;
reg             d_wfi_clean;                        // the core's cache_data_wfi_clean_o (tests drive it)
initial d_wfi_clean = 1'b0;
wire            dc_snoop_valid;
wire            ic_hpm_ev;
wire            dc_hpm_ev;
integer         n_hpm [0:1];                        // hpm_event_o cycles counted
// GATED_HCLK: an edge the gate withholds must not find a one-cycle pulse output high (it
// would hold) nor an APB access (it would not be clocked)
always @(posedge hclk) if ((c_hrst_n === 1'b1) && (porst_n === 1'b1)) begin
    if ((ic_gate === 1'b0) && (ic_hpm_ev === 1'b1))      `TB_ERR(("ERROR I @%0t: hpm_event_o high with the clock request low", $realtime))
    if ((dc_gate === 1'b0) && (dc_hpm_ev === 1'b1))      `TB_ERR(("ERROR D @%0t: hpm_event_o high with the clock request low", $realtime))
    if ((dc_gate === 1'b0) && (dc_snoop_valid === 1'b1)) `TB_ERR(("ERROR D @%0t: snoop_valid_o high with the clock request low", $realtime))
    if ((ic_gate === 1'b0) && (i_psel === 1'b1))         `TB_ERR(("ERROR I @%0t: APB access with the clock request low", $realtime))
    if ((dc_gate === 1'b0) && (d_psel === 1'b1))         `TB_ERR(("ERROR D @%0t: APB access with the clock request low", $realtime))
end
initial begin n_hpm[0] = 0; n_hpm[1] = 0; end
always @(posedge hclk) begin
    if (ic_hpm_ev === 1'b1) n_hpm[0] = n_hpm[0] + 1;
    if (dc_hpm_ev === 1'b1) n_hpm[1] = n_hpm[1] + 1;
end
wire     [31:0] dc_snoop_addr;
wire            dc_late_err;

// IC-cache memories (the RAM model next to the cache)
localparam integer IC_AW  = $clog2(I_SETS);
localparam integer IC_TW  = 32 - IC_AW - LWB - 2;
wire          [WAYS-1:0] ic_tag_en;
wire          [WAYS-1:0] ic_tag_we;
wire    [IC_AW-1:0] ic_tag_addr;
wire    [IC_TW-1:0] ic_tag_wdata;
wire [WAYS*IC_TW-1:0] ic_tag_rdata;
wire          [WAYS-1:0] ic_data_en;
wire        [WAYS*4-1:0] ic_data_we;
wire [IC_AW+LWB-1:0] ic_data_addr;
wire              [31:0] ic_data_wdata;
wire       [WAYS*32-1:0] ic_data_rdata;

arv_cache_ram #(.WAYS(WAYS), .TAG_W(IC_TW), .SET_AW(IC_AW), .DATA_AW(IC_AW+LWB)) u_icram (
    .clk_i        ( ic_hclk        ),
    .tag_en_i     ( ic_tag_en      ),
    .tag_we_i     ( ic_tag_we      ),
    .tag_addr_i   ( ic_tag_addr    ),
    .tag_wdata_i  ( ic_tag_wdata   ),
    .tag_rdata_o  ( ic_tag_rdata   ),
    .data_en_i    ( ic_data_en     ),
    .data_we_i    ( ic_data_we     ),
    .data_addr_i  ( ic_data_addr   ),
    .data_wdata_i ( ic_data_wdata  ),
    .data_rdata_o ( ic_data_rdata  )
);

// DC-cache memories (the RAM model next to the cache)
localparam integer DC_AW  = $clog2(D_SETS);
localparam integer DC_TW  = 32 - DC_AW - LWB - 2;
wire          [WAYS-1:0] dc_tag_en;
wire          [WAYS-1:0] dc_tag_we;
wire    [DC_AW-1:0] dc_tag_addr;
wire    [DC_TW-1:0] dc_tag_wdata;
wire [WAYS*DC_TW-1:0] dc_tag_rdata;
wire          [WAYS-1:0] dc_data_en;
wire        [WAYS*4-1:0] dc_data_we;
wire [DC_AW+LWB-1:0] dc_data_addr;
wire              [31:0] dc_data_wdata;
wire       [WAYS*32-1:0] dc_data_rdata;

arv_cache_ram #(.WAYS(WAYS), .TAG_W(DC_TW), .SET_AW(DC_AW), .DATA_AW(DC_AW+LWB)) u_dcram (
    .clk_i        ( dc_hclk        ),
    .tag_en_i     ( dc_tag_en      ),
    .tag_we_i     ( dc_tag_we      ),
    .tag_addr_i   ( dc_tag_addr    ),
    .tag_wdata_i  ( dc_tag_wdata   ),
    .tag_rdata_o  ( dc_tag_rdata   ),
    .data_en_i    ( dc_data_en     ),
    .data_we_i    ( dc_data_we     ),
    .data_addr_i  ( dc_data_addr   ),
    .data_wdata_i ( dc_data_wdata  ),
    .data_rdata_o ( dc_data_rdata  )
);

`ifdef VERILATOR
// Coverage builds: the RAM models start at zero (a technology RAM starts with
// some value; the caches never use it, their valid bits are flops)
genvar gzr;
generate
for (gzr = 0; gzr < WAYS; gzr = gzr + 1) begin : g_ram_zero
    integer k;
    initial begin
        for (k = 0; k < I_SETS;      k = k + 1) u_icram.g_way[gzr].tag_mem[k]  = {IC_TW{1'b0}};
        for (k = 0; k < D_SETS;      k = k + 1) u_dcram.g_way[gzr].tag_mem[k]  = {DC_TW{1'b0}};
        for (k = 0; k < I_SETS * LW; k = k + 1) u_icram.g_way[gzr].data_mem[k] = 32'h0;
        for (k = 0; k < D_SETS * LW; k = k + 1) u_dcram.g_way[gzr].data_mem[k] = 32'h0;
        u_icram.g_way[gzr].tag_q = {IC_TW{1'b0}}; u_dcram.g_way[gzr].tag_q = {DC_TW{1'b0}};
        u_icram.g_way[gzr].data_q = 32'h0;        u_dcram.g_way[gzr].data_q = 32'h0;
    end
end
endgenerate
`endif

arv_icache #(
    .SIZE_KB            (`I_SIZE_KB),
    .WAYS               (WAYS),
    .LINE_WORDS         (LW),
    .ADDR_W             (32),
    .HIT_MODE           (`TB_HIT_MODE),
    .MICROTAG_N         (`TB_MICROTAG_N),
    .PREFETCH           (`PREFETCH),
    .UC_ALIAS_BIT       (UCB),
    .FETCH_HMASTER      (FETCH),
    .SU_MODE_EN         (`SU_MODE_EN),
    .ASYNC_RST_EN       (`ASYNC_RST_EN)
) u_icache (
    .hclk_i               (ic_hclk),
    .hrst_n_i             (c_hrst_n),
    .porst_n_i            (porst_n),
    .hclk_en_o            (ic_hclk_en),
    .hsel_i               (i_hsel_c),
    .haddr_i              (i_haddr),
    .htrans_i             (i_htrans),
    .hsize_i              (i_hsize),
    .hwrite_i             (i_hwrite),
    .hprot_i              (i_hprot),
    .hmaster_i            (i_hmaster),
    .hwdata_i             (i_hwdata),
    .hready_i             (i_hready),
    .hreadyout_o          (ic_hreadyout),
    .hrdata_o             (ic_hrdata),
    .hresp_o              (ic_hresp),
    .mreq_valid_o         (ic_mreq_valid),
    .mreq_ready_i         (ic_mreq_ready),
    .mreq_addr_o          (ic_mreq_addr),
    .mreq_len_o           (ic_mreq_len),
    .mreq_write_o         (ic_mreq_write),
    .mreq_wrap_o          (ic_mreq_wrap),
    .mwvalid_o            (ic_mwvalid),
    .mwready_i            (ic_mwready),
    .mwdata_o             (ic_mwdata),
    .mwstrb_o             (ic_mwstrb),
    .mrvalid_i            (ic_mrvalid),
    .mrdata_i             (ic_mrdata),
    .mrlast_i             (ic_mrlast),
    .mrerr_i              (ic_mrerr),
    .mrtrunc_o            (ic_mrtrunc),
    .tag_en_o              (ic_tag_en),
    .tag_we_o              (ic_tag_we),
    .tag_addr_o            (ic_tag_addr),
    .tag_wdata_o           (ic_tag_wdata),
    .tag_rdata_i           (ic_tag_rdata),
    .data_en_o             (ic_data_en),
    .data_we_o             (ic_data_we),
    .data_addr_o           (ic_data_addr),
    .data_wdata_o          (ic_data_wdata),
    .data_rdata_i          (ic_data_rdata),
    .psel_i               (i_psel),
    .penable_i            (i_penable),
    .paddr_i              (i_paddr),
    .pwrite_i             (i_pwrite),
    .pwdata_i             (i_pwdata),
    .pstrb_i              (i_pstrb),
    .pprot_i              (i_pprot),
    .psmode_i             (i_psmode),
    .pready_o             (ic_pready),
    .prdata_o             (ic_prdata),
    .pslverr_o            (ic_pslverr),
    .cache_inst_discard_i (i_discard),
    .cache_inst_inval_i   (i_inval),
    .snoop_valid_i        (dc_snoop_valid),
    .snoop_addr_i         (dc_snoop_addr),
    .hpm_event_o          (ic_hpm_ev)
);

arv_dcache #(
    .SIZE_KB            (`D_SIZE_KB),
    .WAYS               (WAYS),
    .LINE_WORDS         (LW),
    .ADDR_W             (32),
    .HIT_MODE           (`TB_D_HIT_MODE),
    .MICROTAG_N         (`TB_D_MICROTAG_N),
    .WRITE_BACK         (`TB_WRITE_BACK),
    .UC_WINDOWS         (`UC_WINDOWS),
    .UC_ALIAS_BIT       (UCB),
    .SNOOP_HMASTER      (SNOOP_HM),
    .SNOOP_HMASTER_MASK (SNOOP_MK),
    .NOALLOC_HMASTER    (NA_HM),
    .NOALLOC_HMASTER_MASK (NA_MK),
    .SU_MODE_EN         (`SU_MODE_EN),
    .PREFETCH           (`D_PREFETCH),
    .ASYNC_RST_EN       (`ASYNC_RST_EN)
) u_dcache (
    .hclk_i               (dc_hclk),
    .hrst_n_i             (c_hrst_n),
    .porst_n_i            (porst_n),
    .hclk_en_o            (dc_hclk_en),
    .hsel_i               (d_hsel_c),
    .haddr_i              (d_haddr),
    .htrans_i             (d_htrans),
    .hsize_i              (d_hsize),
    .hwrite_i             (d_hwrite),
    .hprot_i              (d_hprot),
    .hmaster_i            (d_hmaster),
    .hwdata_i             (d_hwdata),
    .hready_i             (d_hready),
    .hreadyout_o          (dc_hreadyout),
    .hrdata_o             (dc_hrdata),
    .hresp_o              (dc_hresp),
    .mreq_valid_o         (dc_mreq_valid),
    .mreq_ready_i         (dc_mreq_ready),
    .mreq_addr_o          (dc_mreq_addr),
    .mreq_len_o           (dc_mreq_len),
    .mreq_write_o         (dc_mreq_write),
    .mreq_wrap_o          (dc_mreq_wrap),
    .mwvalid_o            (dc_mwvalid),
    .mwready_i            (dc_mwready),
    .mwdata_o             (dc_mwdata),
    .mwstrb_o             (dc_mwstrb),
    .mrvalid_i            (dc_mrvalid),
    .mrdata_i             (dc_mrdata),
    .mrlast_i             (dc_mrlast),
    .mrerr_i              (dc_mrerr),
    .mrtrunc_o            (dc_mrtrunc),
    .tag_en_o              (dc_tag_en),
    .tag_we_o              (dc_tag_we),
    .tag_addr_o            (dc_tag_addr),
    .tag_wdata_o           (dc_tag_wdata),
    .tag_rdata_i           (dc_tag_rdata),
    .data_en_o             (dc_data_en),
    .data_we_o             (dc_data_we),
    .data_addr_o           (dc_data_addr),
    .data_wdata_o          (dc_data_wdata),
    .data_rdata_i          (dc_data_rdata),
    .psel_i               (d_psel),
    .penable_i            (d_penable),
    .paddr_i              (d_paddr),
    .pwrite_i             (d_pwrite),
    .pwdata_i             (d_pwdata),
    .pstrb_i              (d_pstrb),
    .pprot_i              (d_pprot),
    .psmode_i             (d_psmode),
    .pready_o             (dc_pready),
    .prdata_o             (dc_prdata),
    .pslverr_o            (dc_pslverr),
    .wbuf_empty_o         (dc_wbuf_empty),
    .snoop_valid_o        (dc_snoop_valid),
    .snoop_addr_o         (dc_snoop_addr),
    .late_err_o           (dc_late_err),
    .clean_req_i          (d_clean_req),
    .wfi_clean_i          (d_wfi_clean),
    .clean_ack_o          (dc_clean_ack),
    .hpm_event_o          (dc_hpm_ev)
);

//=============================================================================
// Back end: port 0 = I-cache, port 1 = D-cache
//=============================================================================
wire      [1:0] be_req_valid = {dc_mreq_valid, ic_mreq_valid};
wire      [1:0] be_req_write = {dc_mreq_write, ic_mreq_write};
wire      [1:0] be_req_wrap  = {dc_mreq_wrap,  ic_mreq_wrap};
wire      [9:0] be_req_len   = {dc_mreq_len,   ic_mreq_len};
wire      [1:0] be_wvalid    = {dc_mwvalid,    ic_mwvalid};
wire     [63:0] be_wdata     = {dc_mwdata,     ic_mwdata};
wire      [7:0] be_wstrb     = {dc_mwstrb,     ic_mwstrb};
wire      [1:0] be_req_ready;
wire      [1:0] be_wready;
wire      [1:0] be_rvalid;
wire     [63:0] be_rdata;
wire      [1:0] be_rlast;
wire      [1:0] be_rerr;
wire            init_done;
assign ic_mreq_ready = be_req_ready[0];
assign dc_mreq_ready = be_req_ready[1];
assign ic_mwready    = be_wready[0];
assign dc_mwready    = be_wready[1];
assign ic_mrvalid    = be_rvalid[0];
assign dc_mrvalid    = be_rvalid[1];
assign ic_mrdata     = be_rdata[31:0];
assign dc_mrdata     = be_rdata[63:32];
assign ic_mrlast     = be_rlast[0];
assign dc_mrlast     = be_rlast[1];
assign ic_mrerr      = be_rerr[0];
assign dc_mrerr      = be_rerr[1];

`ifdef BACKEND_NATIVE
mem_native_model #(
    .NP     (2),
    .QW     (30),
    .MEM_AW (RWB),
    .SEED0  (`SEED ^ 32'h0000_3003)
) u_nat (
    .clk_i       (hclk),
    .rst_n_i     (porst_n),
    .req_valid_i (be_req_valid),
    .req_ready_o (be_req_ready),
    .req_addr_i  ({dc_mreq_addr, ic_mreq_addr}),
    .req_len_i   (be_req_len),
    .req_write_i (be_req_write),
    .req_wrap_i  (be_req_wrap),
    .wvalid_i    (be_wvalid),
    .wready_o    (be_wready),
    .wdata_i     (be_wdata),
    .wstrb_i     (be_wstrb),
    .rvalid_o    (be_rvalid),
    .rdata_o     (be_rdata),
    .rlast_o     (be_rlast),
    .rerr_o      (be_rerr),
    .rtrunc_i    ({dc_mrtrunc, ic_mrtrunc})
);
assign init_done = 1'b1;
function integer backend_errors;
    input dummy;
    begin
        backend_errors = u_nat.errors;
    end
endfunction
`else
wire              cke_o;
wire              cs_n_o;
wire              ras_n_o, cas_n_o, we_n_o;
wire        [1:0] ba_o;
wire  [ROW_W-1:0] a_o;
wire        [1:0] dqm_o;
wire       [15:0] dq_o;
wire       [15:0] dq_oe_o;
wire       [15:0] dq_in;

arv_sdram_controller #(
    .NR_PORTS     (2),
    .CLK_RATIO    (R),
    .NR_CS        (1),
    .ROW_W        (ROW_W),
    .COL_W        (COL_W),
    .T_REFI       (T_REFI),
    .INIT_WAIT    (INIT_W),
    .ASYNC_RST_EN (`ASYNC_RST_EN)
) u_sdram (
    .hclk_i        (hclk),
    .hrst_n_i      (porst_n),
    .clk_mem_i     (clk_mem),
    .mrst_n_i      (mrst_n),
    .init_done_o   (init_done),
    .req_valid_i   (be_req_valid),
    .req_ready_o   (be_req_ready),
    .req_addr_i    ({dc_mreq_addr[SD_AW-1:0], ic_mreq_addr[SD_AW-1:0]}),
    .req_len_i     (be_req_len),
    .req_write_i   (be_req_write),
    .req_wrap_i    (be_req_wrap),
    .wvalid_i      (be_wvalid),
    .wready_o      (be_wready),
    .wdata_i       (be_wdata),
    .wstrb_i       (be_wstrb),
    .rvalid_o      (be_rvalid),
    .rdata_o       (be_rdata),
    .rlast_o       (be_rlast),
    .rerr_o        (be_rerr),
    .rtrunc_i      ({dc_mrtrunc, ic_mrtrunc}),
    .psel_i        (1'b0),                      // (configuration registers unused: the reset values)
    .penable_i     (1'b0),
    .paddr_i       (8'h0),
    .pwrite_i      (1'b0),
    .pwdata_i      (32'h0),
    .pstrb_i       (4'h0),
    .pprot_i       (3'h0),
    .pready_o      (),
    .prdata_o      (),
    .pslverr_o     (),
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

// board: pin delays, DRAM_CLK, model (as tb_arv_sdram_controller)
reg               dram_clk;
reg               p_cke, p_cs_n, p_ras_n, p_cas_n, p_we_n;
reg         [1:0] p_ba;
reg   [ROW_W-1:0] p_a;
reg         [1:0] p_dqm;
reg        [15:0] p_dq_o;
reg        [15:0] p_dq_oe;
wire       [15:0] dq;
reg        [15:0] dq_in_r;
initial begin
    dram_clk = 1'b0; p_cke = 1'b0; p_cs_n = 1'b1; p_ras_n = 1'b1; p_cas_n = 1'b1; p_we_n = 1'b1;
    p_ba = 2'b00; p_a = {ROW_W{1'b0}}; p_dqm = 2'b00; p_dq_o = 16'h0; p_dq_oe = 16'h0; dq_in_r = 16'hzzzz;
end
initial begin #(PH); forever #(TM / 2.0) dram_clk = ~dram_clk; end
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
    assign dq[gdq] = p_dq_oe[gdq] ? p_dq_o[gdq] : 1'bz;
end endgenerate
assign dq_in = dq_in_r;

sdram_model #(
    .ROW_W    (ROW_W),
    .COL_W    (COL_W),
    .MEM_AW   (MEM_AW),
    .INIT_MIN (INIT_W),
    .REFI_MAX (T_REFI + 40)
) u_chip (
    .clk_i    (dram_clk),
    .cke_i    (p_cke),
    .cs_n_i   (p_cs_n),
    .ras_n_i  (p_ras_n),
    .cas_n_i  (p_cas_n),
    .we_n_i   (p_we_n),
    .ba_i     (p_ba),
    .a_i      (p_a),
    .dqm_i    (p_dqm),
    .dq_io    (dq),
    .ctl_oe_i (p_dq_oe[0])
);
function integer backend_errors;
    input dummy;
    begin
        backend_errors = u_chip.errors;
    end
endfunction
`endif

//=============================================================================
// Memory: shadows, preload, back-door access
//=============================================================================
reg      [31:0] shadow  [0:NW-1];                   // program-order value (AHB stores, data phase done)
reg      [31:0] mshadow [0:NW-1];                   // memory value (write words accepted by the back end)
integer         wcnt    [0:NW-1];                   // stores (and pokes) ever made to the word
integer         ep_e    [0:NW-1];                   // I-side epoch the word was first stored in
reg      [31:0] ep_val  [0:NW-1];                   // ... its value at that epoch's start
integer         ep_cnt  [0:NW-1];                   // ... and wcnt then
reg             amb     [0:NW-1];                   // a store cut by a hart reset: written or not
reg      [31:0] amb_old [0:NW-1];                   // ... the value if it was not
reg             dirty   [0:NW-1];                   // a completed buffered store not yet in mshadow
integer         dirty_cnt;
reg             cdirty  [0:NW-1];                   // a write-back store held in a dirty line, not yet in mshadow
integer         cdirty_cnt;
integer         amb_cnt;
integer         fepoch;                             // I-side epoch (incremented at each I invalidate-all with memory up to date)
integer         poke_gen;
integer         wi;

// SDRAM model halfword index of region word w (bank 0, row w[RWB-1:COL_W-1], low half at column {word,0})
function integer sd_idx;
    input integer w;
    input         hi;
    reg   [2+ROW_W+COL_W-1:0] full;
    begin
        full   = {2'b00, {ROW_W{1'b0}}, {COL_W{1'b0}}};
        full[COL_W +: ROW_W] = w >> (COL_W - 1);
        full[COL_W-1:0]      = {w[COL_W-2:0], hi};
        sd_idx = {full[2+ROW_W+COL_W-1 -: 2], full[COL_W +: (MEM_AW-2-COL_W)], full[COL_W-1:0]};
    end
endfunction

task be_write;                                      // back-door write of the memory array
    input integer w;
    input [31:0]  v;
    begin
`ifdef BACKEND_NATIVE
        u_nat.mem[w] = v;
`else
        u_chip.mem[sd_idx(w, 1'b0)] = v[15:0];
        u_chip.mem[sd_idx(w, 1'b1)] = v[31:16];
`endif
    end
endtask

function [31:0] be_read;                            // back-door read of the memory array
    input integer w;
    begin
`ifdef BACKEND_NATIVE
        be_read = u_nat.mem[w];
`else
        be_read = {u_chip.mem[sd_idx(w, 1'b1)], u_chip.mem[sd_idx(w, 1'b0)]};
`endif
    end
endfunction

initial begin
    dirty_cnt = 0; cdirty_cnt = 0; amb_cnt = 0; fepoch = 0; poke_gen = 0;
    for (wi = 0; wi < NW; wi = wi + 1) begin
        shadow[wi]  = pat(wi);
        mshadow[wi] = pat(wi);
        wcnt[wi]    = 0;
        ep_e[wi]    = -1;
        ep_val[wi]  = 32'h0;
        ep_cnt[wi]  = 0;
        amb[wi]     = 1'b0;
        amb_old[wi] = 32'h0;
        dirty[wi]   = 1'b0;
        cdirty[wi]  = 1'b0;
        be_write(wi, pat(wi));
    end
end

//=============================================================================
// Counters
//=============================================================================
integer n_stream [0:1];                             // reads served from the line being filled
initial begin n_stream[0] = 0; n_stream[1] = 0; end
integer n_i_xfer, n_i_strict, n_i_loose, n_i_unchk, n_i_hit, n_i_disc, n_i_disc_miss, n_i_errresp, n_i_wr;
reg     attr_rand;                                  // random HSIZE / HPROT / HWDATA on the I side, HPROT on the D side
initial attr_rand = 1'b0;
integer n_d_ld, n_d_st, n_d_strict, n_d_unchk, n_d_hit, n_d_errresp, n_d_sba_st;
integer n_fill [0:1];
integer n_single [0:1];
integer n_drop;                                     // fills whose remaining words were dropped (discard)
integer n_kill;                                     // fills in flight at an invalidate or a reset
integer n_wr_req, n_wr_words, n_beats, n_beat_err;
integer n_wbl;                                      // line write-backs accepted
initial n_wbl = 0;
integer n_d_hit0;                                   // D read hits with no wait state
initial n_d_hit0 = 0;
// PREFETCH (per side, D through D_PREFETCH): prefetch fills, their requests, first uses
localparam PF_I = (`PREFETCH != 0);
localparam PF_D = (`D_PREFETCH != 0);
integer n_ipf, n_ipf_req, n_ipf_use;                // I side
integer n_dpf;                                      // D side: prefetch fills started
integer n_dpf_req;                                  // ... their requests accepted
integer n_dpf_use;                                  // ... first uses of a prefetched line (CNT_PF_USE)
reg     dpf_out  [0:1];                             // the prefetch fill in progress is past the region's end
reg     fl_pf    [0:1];                             // the fill in progress is a prefetch fill
reg     fl_pfacc [0:1];                             // ... whose request was accepted
integer dpt_line [0:3];                             // per side s, the prefetch table (entry 2s+1 the older):
reg     dpt_v    [0:3];                             // the last two lines prefetched, each until its first use
initial begin n_ipf = 0; n_ipf_req = 0; n_ipf_use = 0; n_dpf = 0; n_dpf_req = 0; n_dpf_use = 0;
               dpf_out[0] = 1'b0; dpf_out[1] = 1'b0; fl_pf[0] = 1'b0; fl_pf[1] = 1'b0; fl_pfacc[0] = 1'b0; fl_pfacc[1] = 1'b0;
               dpt_v[0] = 1'b0; dpt_v[1] = 1'b0; dpt_v[2] = 1'b0; dpt_v[3] = 1'b0;
               dpt_line[0] = -1; dpt_line[1] = -1; dpt_line[2] = -1; dpt_line[3] = -1; end

function pf_side;                                   // the side has the prefetch
    input integer s;
    begin
        pf_side = s ? PF_D : PF_I;
    end
endfunction

// a cached transfer completing this cycle on a table line is its first use
// (before a prefetch starting in the same cycle enters the table)
task dpt_obs;
    input integer s;
    integer l, k;
    reg     hr, u;
    begin
        hr = s ? dc_hreadyout : ic_hreadyout;
        // (a transfer that issued its own fill is a miss, not a use; an I-side write answers ERROR)
        if (dv[s] && (hr === 1'b1) && !(dwr[s] && (s == 0)) && !dunc[s] && in_region(da[s]) && (dreq[s] == 0)) begin
            l = lofs(da[s]);
            u = 1'b0;
            // (a line prefetched twice holds both entries: one use, both freed)
            for (k = 2*s; k < 2*s + 2; k = k + 1)
                if (dpt_v[k] && (dpt_line[k] == l)) begin dpt_v[k] = 1'b0; u = 1'b1; end
            if (u) begin
                if (s) n_dpf_use = n_dpf_use + 1; else n_ipf_use = n_ipf_use + 1;
            end
        end
    end
endtask

// D FEAT as the tests set it: FS_EN at its build default, PY_EN / PF_EN as PY_ON / DP_ON ask
// (bits of absent features are written too: they read 0)
function [31:0] feat_on;
    input dummy;
    begin
        feat_on = {29'h0, (`DP_ON != 0), (`PY_ON != 0), (`FS_ON != 0)} & {31'h7fff_ffff, dummy};
    end
endfunction
integer n_snoop, n_hrst, n_fencei, n_fence, n_invall, n_inval_midfill, n_amb, n_explicit;
initial begin
    n_i_xfer = 0; n_i_strict = 0; n_i_loose = 0; n_i_unchk = 0; n_i_hit = 0; n_i_disc = 0; n_i_disc_miss = 0; n_i_errresp = 0; n_i_wr = 0;
    n_d_ld = 0; n_d_st = 0; n_d_strict = 0; n_d_unchk = 0; n_d_hit = 0; n_d_errresp = 0; n_d_sba_st = 0;
    n_fill[0] = 0; n_fill[1] = 0; n_single[0] = 0; n_single[1] = 0; n_drop = 0; n_kill = 0;
    n_wr_req = 0; n_wr_words = 0; n_beats = 0; n_beat_err = 0;
    n_snoop = 0; n_hrst = 0; n_fencei = 0; n_fence = 0; n_invall = 0; n_inval_midfill = 0; n_amb = 0; n_explicit = 0;
end

//=============================================================================
// Manager queues (filled by the tests, read by the managers and the observer)
//=============================================================================
localparam integer QN = 64;
// I
reg      [31:0] iq_addr [0:QN-1];
reg       [3:0] iq_mst  [0:QN-1];
integer         iq_disc [0:QN-1];                   // discard: >= 0 data-phase cycle, -1 never,
                                                    //   -2 after the first fill word, -3 once the request is accepted
reg             iq_expv [0:QN-1];                   // explicit data expectation
reg      [31:0] iq_exp  [0:QN-1];
integer         iq_resp [0:QN-1];                   // expected response: 0 any, 1 OKAY, 2 ERROR
integer         iq_note [0:QN-1];                   // message tag (1: snoop-vs-drain)
reg             iq_wr   [0:QN-1];                   // a write (answered ERROR: the I-cache takes no writes)
integer         iq_wp, iq_rp;
// D
reg      [31:0] dq_addr [0:QN-1];
reg             dq_wr   [0:QN-1];
reg       [2:0] dq_size [0:QN-1];
reg      [31:0] dq_data [0:QN-1];
reg       [3:0] dq_mst  [0:QN-1];
reg             dq_expv [0:QN-1];
reg      [31:0] dq_exp  [0:QN-1];
integer         dq_resp [0:QN-1];
integer         dq_wp, dq_rp;
initial begin iq_wp = 0; iq_rp = 0; dq_wp = 0; dq_rp = 0; end

//=============================================================================
// Observer: scoreboard, residency model, port monitors
//=============================================================================
localparam [1:0] L_INV = 2'd0, L_VAL = 2'd1, L_UNK = 2'd2;
reg       [1:0] lst    [0:2*NL-1];                  // residency per side and line: [s*NL + line]
reg             dstale [0:NL-1];                    // D line may hold data older than memory (uncached store to it)
reg             en_m   [0:1];                       // CTRL.EN as written
integer         evt    [0:1];                       // invalidate / enable events (hit-miss checks skip a straddling transfer)
integer         li;
initial begin
    for (li = 0; li < 2*NL; li = li + 1) lst[li] = L_INV;
    for (li = 0; li < NL; li = li + 1) dstale[li] = 1'b0;
    en_m[0] = 1'b0; en_m[1] = 1'b0; evt[0] = 0; evt[1] = 0;
end

// memory-port state per side
integer         rd_owed [0:1];
integer         wr_owed [0:1];
integer         wr_w    [0:1];
reg       [4:0] wr_len  [0:1];
reg             wr_wrap [0:1];
reg             pv_v    [0:1];                      // previous edge: request offered
reg             pv_acc  [0:1];                      // ... and accepted
reg             pv_wr   [0:1];
reg             pv_wrap [0:1];
reg      [29:0] pv_addr [0:1];
reg       [4:0] pv_len  [0:1];
reg             pw_v    [0:1];
reg             pw_acc  [0:1];
reg      [31:0] pw_d    [0:1];
reg       [3:0] pw_s    [0:1];
reg             pcond   [0:1];                      // hclk_en_o condition at the previous edge
reg             rq_ctx  [0:1];                      // the offered read request belongs to the current data phase
integer         rq_hrst [0:1];                      // hrst_cnt when the offered read request rose
reg             drop_pend [0:1];                    // the offered request belongs to a discarded fetch
// line fill / single read in flight
reg             fl_v    [0:1];
reg             fl_fs   [0:1];                       // a fill through the buffer (FS_EN, a read, from memory)
reg      [15:0] fl_am   [0:1];                       // streaming: words of the fill arrived without error
integer         fl_w0t  [0:1];                       // ... the cycle its requested word arrived
integer         fl_w0   [0:1];                       // its first (requested) word
integer         fl_line [0:1];
integer         fl_left [0:1];
integer         fl_n    [0:1];
reg             fl_bad  [0:1];
reg             fl_kill [0:1];
reg             fl_drop [0:1];
reg             fl_unk  [0:1];
integer         fl_hc   [0:1];                      // hart resets counted when its request was offered
reg             fl_ctx  [0:1];
integer         fin_t   [0:1];                      // last fill end: cycle, line, owner
integer         fin_line[0:1];
reg             fin_ctx [0:1];
reg             sg_v    [0:1];
reg             sg_ctx  [0:1];
// expected read words (back-end check)
localparam integer QE = 64;
integer         eq_w  [0:2*QE-1];
reg      [31:0] eq_d  [0:2*QE-1];
integer         eq_g  [0:2*QE-1];
reg             eq_l  [0:2*QE-1];
integer         eq_wp [0:1];
integer         eq_rp [0:1];
// data-phase contexts per side
reg             dv    [0:1];
reg      [31:0] da    [0:1];
reg       [3:0] dm    [0:1];
reg             dwr   [0:1];
reg       [2:0] dsz   [0:1];
reg             dunc  [0:1];
reg       [1:0] dst   [0:1];
integer         drrd  [0:1];                       // re-reads (S_RRD) in the current data phase
integer         devt  [0:1];
reg      [31:0] dbval [0:1];
integer         dbcnt [0:1];
integer         dwait [0:1];
integer         dreq  [0:1];                        // 0 none, 1 line fill, 2 single word
reg             ddisc [0:1];
integer         ddisc_t [0:1];
integer         ddisc_first [0:1];
integer         dtag  [0:1];
reg             derr1 [0:1];
reg             dcrit [0:1];
reg             dany  [0:1];
reg             dbeat [0:1];
reg             dfl   [0:1];                       // the transfer is on the line being filled (no fill of its own)
reg             dfl_ok [0:1];                      // ... and its word has arrived
reg             disc_late_rep;
// snoop queue (SBA stores waiting for their snoop pulse)
localparam integer SQ = 64;
reg      [31:0] sq_a [0:SQ-1];
integer         sq_t [0:SQ-1];
integer         sq_wp, sq_rp;
integer         sq_opt_lo, sq_opt_hi;               // entries made optional by a hart reset
integer         last_store_t;
integer         obs_hrst_seen;
reg             rst_prev;
reg             late_err_rep;
integer         hclk_en_rep;
reg             fencei_active;                      // bench FENCE.I sequence in progress
integer         s_i;

initial begin
    for (s_i = 0; s_i < 2; s_i = s_i + 1) begin
        rd_owed[s_i] = 0; wr_owed[s_i] = 0; wr_w[s_i] = 0; wr_len[s_i] = 5'd0; wr_wrap[s_i] = 1'b0;
        pv_v[s_i] = 1'b0; pv_acc[s_i] = 1'b0; pv_wr[s_i] = 1'b0; pv_wrap[s_i] = 1'b0; pv_addr[s_i] = 30'h0; pv_len[s_i] = 5'h0;
        pw_v[s_i] = 1'b0; pw_acc[s_i] = 1'b0; pw_d[s_i] = 32'h0; pw_s[s_i] = 4'h0; pcond[s_i] = 1'b0;
        rq_ctx[s_i] = 1'b0; rq_hrst[s_i] = 0; drop_pend[s_i] = 1'b0;
        fl_v[s_i] = 1'b0; fl_line[s_i] = 0; fl_left[s_i] = 0; fl_n[s_i] = 0; fl_bad[s_i] = 1'b0; fl_kill[s_i] = 1'b0;
        fl_drop[s_i] = 1'b0; fl_unk[s_i] = 1'b0; fl_ctx[s_i] = 1'b0; fin_t[s_i] = -10; fin_line[s_i] = 0; fin_ctx[s_i] = 1'b0;
        sg_v[s_i] = 1'b0; sg_ctx[s_i] = 1'b0; eq_wp[s_i] = 0; eq_rp[s_i] = 0;
        dv[s_i] = 1'b0; da[s_i] = 32'h0; dm[s_i] = 4'h0; dwr[s_i] = 1'b0; dsz[s_i] = 3'd2; dunc[s_i] = 1'b0; dst[s_i] = L_UNK;
        devt[s_i] = 0; dbval[s_i] = 32'h0; dbcnt[s_i] = 0; dwait[s_i] = 0; drrd[s_i] = 0; dreq[s_i] = 0; ddisc[s_i] = 1'b0;
        ddisc_t[s_i] = 0; ddisc_first[s_i] = 0; dtag[s_i] = 0; derr1[s_i] = 1'b0; dcrit[s_i] = 1'b0; dany[s_i] = 1'b0; dbeat[s_i] = 1'b0;
    end
    sq_wp = 0; sq_rp = 0; sq_opt_lo = 0; sq_opt_hi = 0; last_store_t = -10; obs_hrst_seen = 0; rst_prev = 1'b0; late_err_rep = 1'b0;
    hclk_en_rep = 0; fencei_active = 1'b0; disc_late_rep = 1'b0;
end

// per-side views of the memory ports
wire      [1:0] M_valid = {dc_mreq_valid, ic_mreq_valid};
wire      [1:0] M_ready = {dc_mreq_ready, ic_mreq_ready};
wire     [59:0] M_addr  = {dc_mreq_addr,  ic_mreq_addr};
wire      [9:0] M_len   = {dc_mreq_len,   ic_mreq_len};
wire      [1:0] M_write = {dc_mreq_write, ic_mreq_write};
wire      [1:0] M_wrap  = {dc_mreq_wrap,  ic_mreq_wrap};
wire      [1:0] M_wv    = {dc_mwvalid,    ic_mwvalid};
wire      [1:0] M_wr    = {dc_mwready,    ic_mwready};
wire     [63:0] M_wd    = {dc_mwdata,     ic_mwdata};
wire      [7:0] M_ws    = {dc_mwstrb,     ic_mwstrb};
wire      [1:0] M_rv    = {dc_mrvalid,    ic_mrvalid};
wire     [63:0] M_rd    = {dc_mrdata,     ic_mrdata};
wire      [1:0] M_rl    = {dc_mrlast,     ic_mrlast};
wire      [1:0] M_re    = {dc_mrerr,      ic_mrerr};
wire      [1:0] M_tr    = {dc_mrtrunc,    ic_mrtrunc};
reg       [1:0] tr_seen = 2'b00;                // the side's truncate hint seen during its read
integer         n_trunc = 0;                    // reads the back end ended early
wire      [1:0] M_hen   = {dc_hclk_en,    ic_hclk_en};

function mq_in_region;                              // a memory-port word address inside the region, alias bit cleared
    input [29:0] q;
    begin
        mq_in_region = ((q >> RWB) == (BASE >> (RWB + 2)));
    end
endfunction

function integer sets_of;
    input integer s;
    begin
        sets_of = s ? D_SETS : I_SETS;
    end
endfunction

function integer nxt_w;                             // next word of a request (controller rule)
    input integer a;
    input         wrap;
    input [4:0]   len;
    reg   [3:0]   m;
    reg  [31:0]   av, inc;
    begin
        m   = len - 5'd1;
        av  = a;
        inc = av + 1;
        nxt_w = (wrap ? {av[31:4], (av[3:0] & ~m) | (inc[3:0] & m)} : inc) & (NW - 1);
    end
endfunction

// I-side epoch bookkeeping: called before a word's value changes
task note_store;
    input integer w;
    begin
        if (ep_e[w] != fepoch) begin
            ep_e[w]   = fepoch;
            ep_val[w] = shadow[w];
            ep_cnt[w] = wcnt[w];
        end
        wcnt[w] = wcnt[w] + 1;
    end
endtask

task try_clean;                                     // a buffered store (or a written-back line) reached the memory side
    input integer w;
    begin
        // (a word also in a dirty line: its buffered bytes are written, the rest
        // stays with the line, which holds them too)
        if (dirty[w] && ((mshadow[w] === shadow[w]) || (amb[w] && (mshadow[w] === amb_old[w])) || cdirty[w])) begin
            dirty[w]  = 1'b0;
            dirty_cnt = dirty_cnt - 1;
        end
        // (a reset-cut store never enters a line: a written-back line holding the value
        // from before it is clean too)
        if (cdirty[w] && ((mshadow[w] === shadow[w]) || (amb[w] && (mshadow[w] === amb_old[w])))) begin
            cdirty[w]  = 1'b0;
            cdirty_cnt = cdirty_cnt - 1;
        end
    end
endtask

// write-back mode (spec 6.4): WRITE_BACK = 1 with CTRL.WB
reg  wbm_m;                                         // CTRL.WB mirror (WT_WB)
initial wbm_m = 1'b0;
function wb_active;
    input dummy;
    begin
`ifdef WP_WT_WB
        wb_active = wbm_m;
`else
        wb_active = 1'b0;
`endif
    end
endfunction

// a D store the write-back policy keeps in the line (cached, not snooped, a way to allocate)
function wb_store;
    input  [3:0] mst;
    input        unc;
    begin
        wb_store = wb_active(1'b0) && !unc && !na_class(mst) &&
                   !((WAYS > 1) && (lockm[1][WAYS-1:0] == {WAYS{1'b1}}));
    end
endfunction

task lines_inv_all;
    input integer s;
    integer       k;
    begin
        for (k = 0; k < NL; k = k + 1) lst[s*NL + k] = L_INV;
        if (s == 1) for (k = 0; k < NL; k = k + 1) dstale[k] = 1'b0;
        if (WAYS > 1) rm_all_clear(s, 1'b0);
        inv_cyc[s] = hcyc;
        if (fl_v[s] && (fl_t0[s] == hcyc)) fl_unk[s] = 1'b1;            // accepted in this very cycle: either outcome
        else if (fl_v[s] && !fl_kill[s]) begin fl_kill[s] = 1'b1; n_kill = n_kill + 1; if (s == 0) n_inval_midfill = n_inval_midfill + 1; end
        if (fin_t[s] == hcyc) lst[s*NL + fin_line[s]] = L_UNK;   // the last word and the invalidate in the same cycle
        evt[s] = evt[s] + 1;
        if ((s == 0) && (dirty_cnt == 0) && (cdirty_cnt == 0) && (amb_cnt == 0)) fepoch = fepoch + 1;
    end
endtask

task lines_val_to_unk;
    input integer s;
    integer       k;
    begin
        for (k = 0; k < NL; k = k + 1) if (lst[s*NL + k] == L_VAL) lst[s*NL + k] = L_UNK;
        if (fl_v[s]) fl_unk[s] = 1'b1;
        if (WAYS > 1) for (k = 0; k < sets_of(s); k = k + 1)
            if ((wyv[s*SMAX + k] != 4'h0) || ou[s*SMAX + k]) rm_set_unknown(s, k);   // an empty set stays known
        evt[s] = evt[s] + 1;
    end
endtask

integer inv_cyc [0:1];                             // cycle of the last invalidate-all / FENCE.I invalidate, per side
integer snp_cyc, snp_set;                           // cycle and I-set of the last snoop pulse
integer fl_t0  [0:1];                               // cycle a fill's request was accepted
initial begin inv_cyc[0] = -10; inv_cyc[1] = -10; snp_cyc = -10; snp_set = -1; fl_t0[0] = -10; fl_t0[1] = -10; end

//-----------------------------------------------------------------------------
// Maintenance (spec 7): mirror of MAINT_ADDR / MAINT_SIZE
//-----------------------------------------------------------------------------
reg  [31:0] mt_addr [0:1];
reg  [31:0] mt_size [0:1];
initial begin mt_addr[0] = 0; mt_addr[1] = 0; mt_size[0] = 0; mt_size[1] = 0; end

function mt_busy_seen;                              // STATUS.MAINT_BUSY of side s now
    input integer s;
    begin
        mt_busy_seen = s ? u_dcache.maint_busy : u_icache.maint_busy;
    end
endfunction

task maint_observe;
    input integer s;
    input         all;
    reg    [31:0] first;
    reg    [32:0] n;                                // the lines the range touches (a range may cross 2^32)
    integer       k, st_;
    begin
        first = mt_addr[s] >> (LWB + 2);
        n     = ({1'b0, mt_size[s]} + (mt_addr[s] % (4 * LW)) + (4 * LW - 1)) / (4 * LW);
        if (all || (n >= sets_of(s))) begin
            if ((s == 1) && WB_POSSIBLE && wb_will_walk(1'b0)) walk_inv_start; else lines_inv_all(s);
        end
        else if (mt_size[s] != 0) begin
            for (k = 0; k < n; k = k + 1) begin
                st_ = (first + k) % sets_of(s);
                // the set is cleared within n cycles: until then either state
                lines_set_unknown(s, st_);
            end
        end
    end
endtask

// a write-back D-cache's whole-cache invalidation walks when a line may be dirty, letting
// transfers through between lines (with nothing dirty it clears at once, as write-through): from the command, lines not walked yet may still hit (unknown); once MAINT_BUSY is low,
// a line not filled since is invalid, one filled meanwhile unknown (its set may have been
// walked after the fill)
reg     wk_pend;                                    // such a walk may be running
reg     wk_m [0:NL-1];                              // the line was unknown at the command, not refilled since
integer wk_t0;
initial begin wk_pend = 1'b0; wk_t0 = 0; end
function wb_will_walk;                              // the D-cache walks for a whole-cache invalidation now
    input dummy;
    begin
`ifdef WP_WT_WB
        wb_will_walk = (u_dcache.u_core.g_walk_wb.none_dirty !== 1'b1);
`else
        wb_will_walk = 1'b0;
`endif
    end
endfunction
task walk_inv_start;
    integer k;
    begin
        lines_val_to_unk(1);
        for (k = 0; k < NL; k = k + 1) if (lst[NL + k] == L_UNK) wk_m[k] = 1'b1; else wk_m[k] = 1'b0;
        wk_pend = 1'b1; wk_t0 = hcyc;
        inv_cyc[1] = hcyc;
    end
endtask
task walk_inv_obs;                                  // every cycle
    integer k;
    begin
        if (wk_pend && (hcyc > wk_t0 + 1) && !mt_busy_seen(1)) begin
            for (k = 0; k < NL; k = k + 1) begin
                if (lst[NL + k] == L_UNK && wk_m[k]) lst[NL + k] = L_INV;
                else if (lst[NL + k] == L_VAL) lst[NL + k] = L_UNK;
            end
            if (WAYS > 1) for (k = 0; k < D_SETS; k = k + 1) rm_set_unknown(1, k);
            evt[1] = evt[1] + 1;
            wk_pend = 1'b0;
        end
    end
endtask
task lines_set_unknown;
    input integer s;
    input integer st_;
    integer       k;
    begin
        for (k = st_; k < NL; k = k + sets_of(s)) if (lst[s*NL + k] == L_VAL) lst[s*NL + k] = L_UNK;
        if (WAYS > 1) begin ou[s*SMAX + st_] = 1'b1; pk[s*SMAX + st_] = 3'h0; end
        if (fl_v[s] && ((fl_line[s] % sets_of(s)) == st_)) fl_unk[s] = 1'b1;
        evt[s] = evt[s] + 1;
    end
endtask

//-----------------------------------------------------------------------------
// Uncached windows (D-side, spec 6.5): mirror of WIN[n].BASE / CFG
//-----------------------------------------------------------------------------
reg  [31:0] wbase [0:3];
reg   [4:0] wsize [0:3];
reg   [3:0] wen;
integer     wmi;
initial begin for (wmi = 0; wmi < 4; wmi = wmi + 1) begin wbase[wmi] = 32'h0; wsize[wmi] = 5'd2; end wen = 4'h0; end

function win_hit;
    input [31:0] a;
    integer      n;
    reg   [31:0] m;
    begin
        win_hit = 1'b0;
        for (n = 0; n < `UC_WINDOWS; n = n + 1) begin
            m = (32'h1 << wsize[n]) - 32'h1;
            if (wen[n] && (((a ^ wbase[n]) & ~m) == 32'h0)) win_hit = 1'b1;
        end
    end
endfunction

//-----------------------------------------------------------------------------
// Replacement model (WAYS > 1), from spec 4.4: per set, the line in each way,
// the replacement bits (and which of them are known) and the per-side locks.
// Invalid unlocked ways are filled first (lowest index); 2 ways: one bit
// naming the victim; 4 ways: tree pseudo-LRU (bit 0: the half, 0 = ways 0-1;
// bit 1: the way in 0-1; bit 2: the way in 2-3; a use points every bit on its
// path away from the way used); a locked way is never a victim, a fully
// locked half sends the choice to the other one. A set whose content or bits
// cannot be predicted (ou) falls back to "unknown" until it is cleared.
//-----------------------------------------------------------------------------
localparam integer SMAX = (I_SETS > D_SETS) ? I_SETS : D_SETS;
reg     [3:0] wyv  [0:2*SMAX-1];                    // way valid
integer       wyl  [0:2*SMAX*4-1];                  // line held by a way
reg     [2:0] pl   [0:2*SMAX-1];                    // replacement bits
reg     [2:0] pk   [0:2*SMAX-1];                    // which bits are known
reg           ou   [0:2*SMAX-1];                    // content unknown
reg     [3:0] lockm [0:1];
integer       fl_way [0:1];
integer       rmi;
initial begin
    for (rmi = 0; rmi < 2*SMAX; rmi = rmi + 1) begin wyv[rmi] = 4'h0; pl[rmi] = 3'h0; pk[rmi] = 3'h7; ou[rmi] = 1'b0; end
    for (rmi = 0; rmi < 8*SMAX; rmi = rmi + 1) wyl[rmi] = -1;
    lockm[0] = 4'h0; lockm[1] = 4'h0; fl_way[0] = -1; fl_way[1] = -1;
end

task rm_set_unknown;                                // content and bits of a set unknown
    input integer s;
    input integer st_;
    integer       k;
    begin
        if (WAYS > 1) begin
            ou[s*SMAX + st_] = 1'b1; pk[s*SMAX + st_] = 3'h0;
            for (k = st_; k < NL; k = k + sets_of(s)) if (lst[s*NL + k] == L_VAL) lst[s*NL + k] = L_UNK;
        end
    end
endtask

task rm_set_clear;                                  // every way of the set invalid (bits kept)
    input integer s;
    input integer st_;
    begin
        wyv[s*SMAX + st_] = 4'h0; ou[s*SMAX + st_] = 1'b0;
    end
endtask

task rm_all_clear;
    input integer s;
    input         rst;                              // hart reset: the bits are reset too
    integer       k;
    begin
        for (k = 0; k < sets_of(s); k = k + 1) begin
            rm_set_clear(s, k);
            if (rst) begin pl[s*SMAX + k] = 3'h0; pk[s*SMAX + k] = 3'h7; end
        end
        if (rst) lockm[s] = 4'h0;
    end
endtask

task rm_touch;
    input integer s;
    input integer st_;
    input integer w;
    integer       i;
    begin
        i = s*SMAX + st_;
        if (WAYS == 2) begin
            pl[i][0] = (w == 0); pk[i][0] = 1'b1;
        end else if (WAYS == 4) begin
            pk[i][0] = 1'b1;
            if (w < 2) begin pl[i][0] = 1'b1; pl[i][1] = (w == 0); pk[i][1] = 1'b1; end
            else       begin pl[i][0] = 1'b0; pl[i][2] = (w == 2); pk[i][2] = 1'b1; end
        end
    end
endtask

function integer rm_way_of;                         // way holding line l, or -1
    input integer s;
    input integer l;
    integer       st_, w;
    begin
        st_ = l % sets_of(s); rm_way_of = -1;
        for (w = 0; w < WAYS; w = w + 1)
            if (wyv[s*SMAX + st_][w] && (wyl[(s*SMAX + st_)*4 + w] == l)) rm_way_of = w;
    end
endfunction

function integer rm_victim;                         // way to replace, -1 if unpredictable
    input integer s;
    input integer st_;
    integer       i, w;
    reg     [3:0] fr, lk;
    reg           lo_full, hi_full, go_hi;
    begin
        i = s*SMAX + st_; lk = lockm[s]; rm_victim = -1;
        fr = ~wyv[i] & ~lk;
        if (!ou[i]) begin
            for (w = WAYS - 1; w >= 0; w = w - 1) if (fr[w]) rm_victim = w;
            if (rm_victim < 0) begin
                if (WAYS == 2) begin
                    if (lk[0])           rm_victim = 1;
                    else if (lk[1])      rm_victim = 0;
                    else if (pk[i][0])   rm_victim = pl[i][0] ? 1 : 0;
                end else if (WAYS == 4) begin
                    lo_full = lk[0] & lk[1]; hi_full = lk[2] & lk[3];
                    if (lo_full || hi_full || pk[i][0]) begin
                        go_hi = lo_full | (~hi_full & pl[i][0]);
                        if (go_hi) begin
                            if (lk[2])         rm_victim = 3;
                            else if (lk[3])    rm_victim = 2;
                            else if (pk[i][2]) rm_victim = pl[i][2] ? 3 : 2;
                        end else begin
                            if (lk[0])         rm_victim = 1;
                            else if (lk[1])    rm_victim = 0;
                            else if (pk[i][1]) rm_victim = pl[i][1] ? 1 : 0;
                        end
                    end
                end
            end
        end
    end
endfunction

task rm_used;                                       // a hit of line l by a completed access
    input integer s;
    input integer l;
    integer       w;
    begin
        if (WAYS > 1) begin
            w = rm_way_of(s, l);
            if (w >= 0) rm_touch(s, l % sets_of(s), w);
            else        rm_set_unknown(s, l % sets_of(s));
        end
    end
endtask

task fill_start;
    input integer s;
    input integer w;
    integer       l, k;
    begin
        l = w >> LWB;
        fl_v[s] = 1'b1; fl_line[s] = l; fl_left[s] = LW; fl_n[s] = 0; fl_bad[s] = 1'b0; fl_kill[s] = 1'b0; fl_pf[s] = 1'b0;
        fl_am[s] = 16'h0; fl_w0[s] = w % LW;
        // (FEAT.FS_EN as the core sees it when the fill request is accepted)
        fl_fs[s] = (s ? (u_dcache.u_core.fs_en_i === 1'b1) : (u_icache.u_core.fs_en_i === 1'b1)) &&
                   !(dv[s] && dwr[s] && rq_ctx[s]);
        fl_drop[s] = drop_pend[s]; fl_ctx[s] = rq_ctx[s]; fl_t0[s] = hcyc; fl_hc[s] = rq_hrst[s];
        // an invalidation in the acceptance cycle itself: the cache may or may not keep the line
        fl_unk[s] = (inv_cyc[s] == hcyc) || ((s == 0) && (snp_cyc == hcyc) && ((l % I_SETS) == snp_set)) ||
                    mt_busy_seen(s);              // a maintenance walk still running may clear the set as it is accepted
        drop_pend[s] = 1'b0;
        fl_way[s] = -1;
        if (fl_drop[s]) begin
            // a request whose transfer was discarded before it was accepted: the
            // cache drops its words and evicts nothing (spec 5.4)
        end else if (WAYS == 1) begin
            for (k = l % sets_of(s); k < NL; k = k + sets_of(s)) if (k != l) lst[s*NL + k] = L_INV;
        end else begin
            // the victim was chosen when the miss started: an invalidation since
            // then may have moved it
            if (devt[s] == evt[s]) fl_way[s] = rm_victim(s, l % sets_of(s));
            if (fl_way[s] >= 0) begin
                k = (s*SMAX + (l % sets_of(s)))*4 + fl_way[s];
                if (wyv[s*SMAX + (l % sets_of(s))][fl_way[s]] && (wyl[k] != l)) lst[s*NL + wyl[k]] = L_INV;
                wyv[s*SMAX + (l % sets_of(s))][fl_way[s]] = 1'b0;
                if (fl_fs[s] && !fl_unk[s]) begin           // through the buffer: the way is the line's from now on
                    wyv[s*SMAX + (l % sets_of(s))][fl_way[s]] = 1'b1;
                    wyl[k] = l;
                    rm_touch(s, l % sets_of(s), fl_way[s]);
                end
            end else
                rm_set_unknown(s, l % sets_of(s));
        end
        lst[s*NL + l] = L_INV;
        if (s == 1) begin dstale[l] = 1'b0; wk_m[l] = 1'b0; end
        n_fill[s] = n_fill[s] + 1;
    end
endtask

task fill_finish;
    input integer s;
    begin
      if (dpf_out[s]) begin
        // a prefetch past the region's end: its way holds a line no transfer uses
        if (WAYS > 1) rm_set_unknown(s, fl_line[s] % sets_of(s));
        dpf_out[s] = 1'b0;
        fl_v[s] = 1'b0; fl_pf[s] = 1'b0;
        fin_t[s] = hcyc; fin_line[s] = fl_line[s]; fin_ctx[s] = 1'b0;
      end else begin
        lst[s*NL + fl_line[s]] = fl_unk[s] ? L_UNK : (fl_bad[s] | fl_kill[s] | fl_drop[s]) ? L_INV : L_VAL;
        if (WAYS > 1) begin
            if ((fl_way[s] >= 0) && (lst[s*NL + fl_line[s]] == L_VAL)) begin
                wyv[s*SMAX + (fl_line[s] % sets_of(s))][fl_way[s]] = 1'b1;
                wyl[(s*SMAX + (fl_line[s] % sets_of(s)))*4 + fl_way[s]] = fl_line[s];
                if (!fl_fs[s]) rm_touch(s, fl_line[s] % sets_of(s), fl_way[s]);
            end else if ((fl_way[s] >= 0) && fl_fs[s] && (lst[s*NL + fl_line[s]] == L_INV)) begin
                wyv[s*SMAX + (fl_line[s] % sets_of(s))][fl_way[s]] = 1'b0;   // not committed: the way is empty
            end else if (lst[s*NL + fl_line[s]] == L_UNK)
                rm_set_unknown(s, fl_line[s] % sets_of(s));
        end
        if (fl_drop[s]) n_drop = n_drop + 1;
        fin_t[s] = hcyc; fin_line[s] = fl_line[s]; fin_ctx[s] = fl_ctx[s];
        fl_v[s] = 1'b0; fl_pf[s] = 1'b0;
      end
    end
endtask

// PREFETCH: a prefetch fill starts on side s (u_core.pf_start, pre-edge): line a through
// the buffer, its victim chosen and invalidated now, its request offered from the next
// cycle (a line past the region's end: fl_line = NL + its set, never a transfer's line)
task dpf_start;
    input integer s;
    input [31:0]  a;
    integer       l, st_, k, ns;
    begin
        ns  = sets_of(s);
        st_ = (a >> (LWB + 2)) % ns;
        dpf_out[s] = !mq_in_region(a[31:2]);
        l = dpf_out[s] ? (NL + st_) : ((a[31:2] & (NW - 1)) >> LWB);
        if (fl_v[s]) `TB_ERR(("ERROR %0s @%0t: prefetch fill started while a fill is in progress", s ? "D" : "I", $realtime))
        // (a line the model holds unknown may or may not be resident: the RTL read its tags)
        if (!dpf_out[s] && (lst[s*NL + l] == L_VAL))
            `TB_ERR(("ERROR %0s @%0t: prefetch fill of line %0d, which the model holds resident", s ? "D" : "I", $realtime, l))
        if (s) n_dpf = n_dpf + 1; else n_ipf = n_ipf + 1;
        if (dpt_v[2*s]) begin dpt_v[2*s+1] = 1'b1; dpt_line[2*s+1] = dpt_line[2*s]; end
        dpt_v[2*s] = 1'b1; dpt_line[2*s] = dpf_out[s] ? -1 : l;
        fl_v[s] = 1'b1; fl_line[s] = l; fl_left[s] = LW; fl_n[s] = 0; fl_bad[s] = 1'b0; fl_kill[s] = 1'b0;
        fl_am[s] = 16'h0; fl_w0[s] = 0; fl_fs[s] = 1'b1; fl_drop[s] = 1'b0; fl_ctx[s] = 1'b0; fl_t0[s] = hcyc; fl_hc[s] = rq_hrst[s];
        fl_unk[s] = 1'b0; fl_way[s] = -1; fl_pf[s] = 1'b1; fl_pfacc[s] = 1'b0;
        if (WAYS == 1) begin
            for (k = st_; k < NL; k = k + ns) if (k != l) lst[s*NL + k] = L_INV;
        end else begin
            fl_way[s] = rm_victim(s, st_);
            if ((fl_way[s] >= 0) && !dpf_out[s]) begin
                k = (s*SMAX + st_)*4 + fl_way[s];
                if (wyv[s*SMAX + st_][fl_way[s]] && (wyl[k] != l)) lst[s*NL + wyl[k]] = L_INV;
                wyv[s*SMAX + st_][fl_way[s]] = 1'b1;
                wyl[k] = l;
                rm_touch(s, st_, fl_way[s]);
            end else begin
                if (fl_way[s] >= 0) begin
                    k = (s*SMAX + st_)*4 + fl_way[s];
                    if (wyv[s*SMAX + st_][fl_way[s]]) lst[s*NL + wyl[k]] = L_INV;
                end
                rm_set_unknown(s, st_);
            end
        end
        if (!dpf_out[s]) begin lst[s*NL + l] = L_INV; if (s) begin dstale[l] = 1'b0; wk_m[l] = 1'b0; end end
    end
endtask

task mark_amb;                                      // a store cut in its data phase by the hart reset
    input [31:0] a;
    input  [2:0] sz;
    input [31:0] d;
    integer      w, k;
    reg    [3:0] ln;
    begin
        w  = wofs(a);
        ln = lanes(a[1:0], sz);
        if (!amb[w]) begin amb[w] = 1'b1; amb_old[w] = shadow[w]; amb_cnt = amb_cnt + 1; end
        note_store(w);
        for (k = 0; k < 4; k = k + 1) if (ln[k]) shadow[w][k*8 +: 8] = d[k*8 +: 8];
        n_amb = n_amb + 1;
    end
endtask

task resolve_amb;                                   // the buffer is empty: memory tells which value won
    integer w;
    begin
        if (amb_cnt != 0)
            for (w = 0; w < NW; w = w + 1)
                if (amb[w]) begin
                    if ((mshadow[w] !== shadow[w]) && (mshadow[w] !== amb_old[w]))
                        `TB_ERR(("ERROR @%0t: word %0d after a reset-cut store holds %h, neither %h nor %h", $realtime, w, mshadow[w], amb_old[w], shadow[w]))
                    if (shadow[w] !== mshadow[w]) begin note_store(w); shadow[w] = mshadow[w]; end
                    amb[w] = 1'b0;
                    if (dirty[w]) begin dirty[w] = 1'b0; dirty_cnt = dirty_cnt - 1; end
                end
        amb_cnt = 0;
    end
endtask

task d_store_commit;
    input [31:0] a;
    input  [2:0] sz;
    input [31:0] d;
    input  [3:0] mst;
    input        unc;
    integer      w, k;
    reg    [3:0] ln;
    begin
        w  = wofs(a);
        ln = lanes(a[1:0], sz);
        note_store(w);
        for (k = 0; k < 4; k = k + 1)
            if (ln[k]) begin
                shadow[w][k*8 +: 8] = d[k*8 +: 8];
                if (amb[w]) amb_old[w][k*8 +: 8] = d[k*8 +: 8];
            end
        if (wb_store(mst, unc)) begin
            if (!cdirty[w]) begin cdirty[w] = 1'b1; cdirty_cnt = cdirty_cnt + 1; end
        end else begin
            if (!dirty[w]) begin dirty[w] = 1'b1; dirty_cnt = dirty_cnt + 1; end
            last_store_t = hcyc;
        end
        // (a line filling now may take the word from memory before the uncached store reaches it)
        if (unc && ((lst[NL + lofs(a)] != L_INV) || (fl_v[1] && (fl_line[1] == lofs(a))))) dstale[lofs(a)] = 1'b1;
        if (!unc && (WAYS > 1)) begin
            if (lst[NL + lofs(a)] == L_VAL)      rm_used(1, lofs(a));
            else if (lst[NL + lofs(a)] == L_UNK) rm_set_unknown(1, lofs(a) % D_SETS);
        end
        if ((mst & SNOOP_MK) == (SNOOP_HM & SNOOP_MK)) begin
            sq_a[sq_wp % SQ] = a; sq_t[sq_wp % SQ] = hcyc; sq_wp = sq_wp + 1;
            n_d_sba_st = n_d_sba_st + 1;
        end
        n_d_st = n_d_st + 1;
    end
endtask

task obs_hart_reset;
    integer s;
    begin
        wen = 4'h0;                                 // the window registers reset with the hart
        wbm_m = 1'b0;                               // CTRL.WB as well
        if (dv[1] && dwr[1]) begin
            mark_amb(da[1], dsz[1], d_hwdata);
            // a snooped store cut by the reset may still be buffered: its pulse is optional
            if ((dm[1] & SNOOP_MK) == (SNOOP_HM & SNOOP_MK)) begin
                sq_a[sq_wp % SQ] = da[1]; sq_t[sq_wp % SQ] = hcyc; sq_wp = sq_wp + 1;
            end
        end
        for (s = 0; s < 2; s = s + 1) begin
            // a prefetch fill ends uncommitted; one whose request was not accepted is gone
            // (the cache withdraws it: no words come)
            if (fl_v[s] && fl_pf[s]) begin
                fl_kill[s] = 1'b1;
                if (!fl_pfacc[s]) fill_finish(s);
            end
            dv[s] = 1'b0; rq_ctx[s] = 1'b0; drop_pend[s] = 1'b0; sg_ctx[s] = 1'b0; fl_ctx[s] = 1'b0;
            if (en_m[s]) en_m[s] = 1'b0;
            lines_inv_all(s);
            if (WAYS > 1) rm_all_clear(s, 1'b1);
        end
        // snoop pulses of earlier stores may be lost with the AHB-side state, or
        // still come (from the drain): they become optional
        if (sq_rp != sq_wp) begin
            if (sq_opt_lo == sq_opt_hi) sq_opt_lo = sq_rp;
            sq_opt_hi = sq_wp;
            sq_rp     = sq_wp;
        end
    end
endtask

//-----------------------------------------------------------------------------
// Memory port of side s
//-----------------------------------------------------------------------------
task obs_mport;
    input integer s;
    input         rst_win;                          // a hart reset in this or the previous cycle
    reg           v, rdy, wr, wrap, wv, wrd, rv, rl, re, acc, rise, ctx, is_pf, pf_out;
    reg    [29:0] q;
    reg     [4:0] len;
    reg    [31:0] wd, rd, dw;
    reg     [3:0] ws;
    integer       n, w, k, owed0, ix;
    begin
        v = M_valid[s]; rdy = M_ready[s]; q = M_addr[s*30 +: 30]; len = M_len[s*5 +: 5];
        wr = M_write[s]; wrap = M_wrap[s]; wv = M_wv[s]; wrd = M_wr[s]; wd = M_wd[s*32 +: 32]; ws = M_ws[s*4 +: 4];
        rv = M_rv[s]; rd = M_rd[s*32 +: 32]; rl = M_rl[s]; re = M_re[s];
        if (M_tr[s] === 1'b1) tr_seen[s] = 1'b1;
        n  = (len == 5'd0) ? 16 : len;

        if ((v !== 1'b0 && v !== 1'b1) || (wv !== 1'b0 && wv !== 1'b1))
            `TB_ERR(("ERROR %0s mem port @%0t: X on mreq_valid_o / mwvalid_o", s ? "D" : "I", $realtime))
        // an offered request is held, unchanged, until ready (the controller's rule),
        // across a hart reset too
        if (pv_v[s] && !pv_acc[s]) begin
            if (v !== 1'b1) begin
                `TB_ERR(("ERROR %0s mem port @%0t: request withdrawn before mreq_ready_i", s ? "D" : "I", $realtime))
            end else if ((q !== pv_addr[s]) || (len !== pv_len[s]) || (wr !== pv_wr[s]) || (wrap !== pv_wrap[s]))
                `TB_ERR(("ERROR %0s mem port @%0t: request fields changed while waiting for mreq_ready_i", s ? "D" : "I", $realtime))
        end
        if (pw_v[s] && !pw_acc[s]) begin
            if (wv !== 1'b1)
                `TB_ERR(("ERROR %0s mem port @%0t: write word withdrawn before mwready_i", s ? "D" : "I", $realtime))
            else if ((wd !== pw_d[s]) || (ws !== pw_s[s]))
                `TB_ERR(("ERROR %0s mem port @%0t: write word changed while waiting for mwready_i", s ? "D" : "I", $realtime))
        end
        if ((wv === 1'b1) && !((wr_owed[s] > 0) || ((v === 1'b1) && (wr === 1'b1))))
            `TB_ERR(("ERROR %0s mem port @%0t: write word offered without a write request", s ? "D" : "I", $realtime))

        acc = (v === 1'b1) && (rdy === 1'b1);

        // write request (its first word goes with it)
        if (acc && (wr === 1'b1)) begin
            if (s == 0) `TB_ERR(("ERROR I mem port @%0t: the I-cache issued a write", $realtime))
            if (!mq_in_region(q)) `TB_ERR(("ERROR D mem port @%0t: write address %h outside the region / alias bit set", $realtime, q))
            if (wr_owed[s] != 0) `TB_ERR(("ERROR D mem port @%0t: write request accepted while write words are owed", $realtime))
            if (!(((n == 1) && !wrap) || (WB_POSSIBLE && (n == LW) && !wrap && ((q % LW) == 0))))
                `TB_ERR(("ERROR D mem port @%0t: write request len %0d wrap %b (write-through: single words)", $realtime, n, wrap))
            wr_owed[s] = n; wr_w[s] = q & (NW - 1); wr_len[s] = len; wr_wrap[s] = wrap;
            n_wr_req = n_wr_req + 1;
            if (n == LW) n_wbl = n_wbl + 1;              // a line written back (CNT_WB)
        end
        // write words
        if ((wv === 1'b1) && (wrd === 1'b1)) begin
            if (wr_owed[s] == 0)
                `TB_ERR(("ERROR %0s mem port @%0t: write word taken with none owed", s ? "D" : "I", $realtime))
            else begin
                w  = wr_w[s];
                dw = mshadow[w];
                for (k = 0; k < 4; k = k + 1) if (ws[k]) dw[k*8 +: 8] = wd[k*8 +: 8];
                mshadow[w] = dw;
                try_clean(w);
                wr_w[s]    = nxt_w(w, wr_wrap[s], wr_len[s]);
                wr_owed[s] = wr_owed[s] - 1;
                n_wr_words = n_wr_words + 1;
            end
        end
        // read words
        if (rv === 1'b1) begin
            if (rd_owed[s] == 0)
                `TB_ERR(("ERROR %0s mem port @%0t: back end returned a read word with none owed", s ? "D" : "I", $realtime))
            else begin
                ix = s*QE + (eq_rp[s] % QE);
                if ((re !== 1'b1) && (eq_g[ix] == poke_gen) && (rd !== eq_d[ix]))
                    `TB_ERR(("ERROR %0s mem port @%0t: back end word %0d = %h, expected %h", s ? "D" : "I", $realtime, eq_w[ix], rd, eq_d[ix]))
                if ((rl === 1'b1) && !eq_l[ix] && tr_seen[s]) begin
                    // truncated: the read's other words are not coming (a fill killed, dropped, cut by a hart reset or of unknown outcome only)
                    n_trunc = n_trunc + 1;
                    if (fl_v[s] && (fl_hc[s] == hrst_cnt) && !(fl_kill[s] | fl_drop[s] | fl_bad[s] | dpf_out[s] | fl_unk[s]))
                        `TB_ERR(("ERROR %0s mem port @%0t: a fill still in use was truncated", s ? "D" : "I", $realtime))
                    while (!eq_l[s*QE + (eq_rp[s] % QE)]) begin eq_rp[s] = eq_rp[s] + 1; rd_owed[s] = rd_owed[s] - 1; if (fl_v[s]) fl_left[s] = fl_left[s] - 1; end
                end else if (rl !== eq_l[ix])
                    `TB_ERR(("ERROR %0s mem port @%0t: mrlast_i %b, expected %b", s ? "D" : "I", $realtime, rl, eq_l[ix]))
                if (rl === 1'b1) tr_seen[s] = 1'b0;
                eq_rp[s]   = eq_rp[s] + 1;
                rd_owed[s] = rd_owed[s] - 1;
                n_beats    = n_beats + 1;
                if (re === 1'b1) n_beat_err = n_beat_err + 1;
                if (fl_v[s]) begin
                    if (re === 1'b1) begin
                        fl_bad[s] = 1'b1;
                        if (fl_ctx[s] && dv[s]) begin dany[s] = 1'b1; if (fl_n[s] == 0) dcrit[s] = 1'b1; end
                    end
                    if ((fl_n[s] == 0) && fl_ctx[s] && dv[s]) dbeat[s] = 1'b1;
                    if (re !== 1'b1) begin
                        fl_am[s][(fl_w0[s] + fl_n[s]) % LW] = 1'b1;
                        if (fl_n[s] == 0) fl_w0t[s] = hcyc;
                        if (dv[s] && dfl[s] && (wofs(da[s]) % LW == (fl_w0[s] + fl_n[s]) % LW)) dfl_ok[s] = 1'b1;
                    end
                    fl_n[s]    = fl_n[s] + 1;
                    fl_left[s] = fl_left[s] - 1;
                    if (fl_left[s] == 0) fill_finish(s);
                end else if (sg_v[s]) begin
                    if (sg_ctx[s] && dv[s]) begin
                        dbeat[s] = 1'b1;
                        if (re === 1'b1) begin dany[s] = 1'b1; dcrit[s] = 1'b1; end
                    end
                    sg_v[s] = 1'b0;
                end
            end
        end
        owed0 = rd_owed[s];
        // a new read request (not the continuation of one waiting for ready)
        rise = (v === 1'b1) && (wr !== 1'b1) && !(pv_v[s] && !pv_acc[s]);
        if (rise) begin
            if (owed0 > 0)
                `TB_ERR(("ERROR %0s mem port @%0t: read request issued while %0d words of an earlier read are owed", s ? "D" : "I", $realtime, owed0))
            ctx = dv[s] && (!dwr[s] || ((s == 1) && wb_store(dm[s], dunc[s]))) && (dreq[s] == 0) && mq_in_region(q) && ((q & (NW - 1)) == wofs(da[s])) &&
                  !((s == 0) && (dm[s] == FETCH) && (ddisc[s] || (i_discard === 1'b1)));
            // PREFETCH: the line whose prefetch fill started, incrementing from its first word
            is_pf = 1'b0;
            if (pf_side(s) && (n == LW) && (wrap !== 1'b1) && ((q % LW) == 0) && !ctx) begin
                if (!(fl_v[s] && !fl_ctx[s] && (fl_n[s] == 0) &&
                      (dpf_out[s] ? !mq_in_region(q) : (mq_in_region(q) && (((q & (NW - 1)) >> LWB) == fl_line[s])))))
                    `TB_ERR(("ERROR %0s mem port @%0t: prefetch read %h without its prefetch fill", s ? "D" : "I", $realtime, q))
                is_pf = 1'b1;
            end
            if (!ctx && !is_pf)
                `TB_ERR(("ERROR %0s mem port @%0t: read request %h without a matching demand data phase (or after its discard notice)", s ? "D" : "I", $realtime, q))
            rq_ctx[s] = ctx && !is_pf;
            rq_hrst[s] = hrst_cnt;
        end
        // read request accepted
        if (acc && (wr !== 1'b1)) begin
            // a prefetch of the line just past the region's end (the next line of its
            // last one): legal, its words never used (no fetch reaches that line)
            // (a 30-bit word address: past the top of the address space it wraps to 0)
            pf_out = pf_side(s) && (n == LW) && (wrap !== 1'b1) && dpf_out[s] && fl_v[s] && !fl_ctx[s];
            if (!mq_in_region(q) && !pf_out) `TB_ERR(("ERROR %0s mem port @%0t: read address %h outside the region / alias bit set", s ? "D" : "I", $realtime, q))
            // (a read held across a hart reset is the abandoned one: its words are
            // dropped, the stores buffered after the reset are younger)
            // (a D prefetch: no buffered store to its own line; the others are younger than its start)
            if ((s == 1) && PF_D && (n == LW) && (wrap !== 1'b1) && fl_v[1] && !fl_ctx[1]) begin
                w = q & (NW - 1);
                for (k = 0; k < n; k = k + 1) begin
                    if (dirty[w] && !pf_out) `TB_ERR(("ERROR D mem port @%0t: prefetch read of word %0d with a store to it not yet written", $realtime, w))
                    w = nxt_w(w, 1'b0, len);
                end
            end else if ((s == 1) && (dirty_cnt > 0) && (rq_hrst[1] == hrst_cnt))
                `TB_ERR(("ERROR D mem port @%0t: read request accepted with %0d buffered store words not yet written (spec 6.3)", $realtime, dirty_cnt))
            w = q & (NW - 1);
            // write-back: the words read are not held in a dirty line or the write-back buffer
            // (a prefetch past the region's end wraps to word 0 here: not a read of the region)
            for (k = 0; k < n; k = k + 1) begin
                if ((s == 1) && cdirty[w] && !pf_out)
                    `TB_ERR(("ERROR D mem port @%0t: read of word %0d whose latest store is still in a dirty line", $realtime, w))
                w = nxt_w(w, wrap, len);
            end
            w = q & (NW - 1);
            for (k = 0; k < n; k = k + 1) begin
                ix = s*QE + (eq_wp[s] % QE);
                eq_w[ix] = w; eq_d[ix] = mshadow[w]; eq_g[ix] = pf_out ? -1 : poke_gen; eq_l[ix] = (k == n - 1);
                eq_wp[s] = eq_wp[s] + 1;
                w = nxt_w(w, wrap, len);
            end
            rd_owed[s] = rd_owed[s] + n;
            // a discard in the acceptance cycle itself: the words are dropped, nothing evicted
            if ((s == 0) && rq_ctx[0] && dv[0] && (dm[0] == FETCH) && (i_discard === 1'b1)) drop_pend[0] = 1'b1;
            if ((n == LW) && wrap) fill_start(s, q & (NW - 1));
            else if ((s == 0) && PF_I && (n == LW) && !wrap && ((q % LW) == 0)) begin n_ipf_req = n_ipf_req + 1; fl_pfacc[0] = 1'b1; end
            else if ((s == 1) && PF_D && (n == LW) && !wrap && ((q % LW) == 0)) begin n_dpf_req = n_dpf_req + 1; fl_pfacc[1] = 1'b1; end
            else if ((n == 1) && !wrap) begin
                sg_v[s] = 1'b1; sg_ctx[s] = rq_ctx[s]; n_single[s] = n_single[s] + 1;
                drop_pend[s] = 1'b0;                // a discarded single read: its word is simply not used
            end else
                `TB_ERR(("ERROR %0s mem port @%0t: read request len %0d wrap %b (expected a %0d-word wrapping fill or one word)", s ? "D" : "I", $realtime, n, wrap, LW))
            // (a prefetch request accepted while a transfer waits: the transfer's address phase came in the
            // prefetch's start cycle, on its line; it waits on the buffered line, the request is not its own)
            if (rq_ctx[s] && dv[s] && (n == LW) && !wrap && ((q % LW) == 0) && ((s == 0) ? PF_I : PF_D)) rq_ctx[s] = 1'b0;
            if (rq_ctx[s] && dv[s]) begin
                // a debug (snooped-manager) load miss is served uncached: no allocation (spec 6.6)
                if (dunc[s] && (n != 1))
                    `TB_ERR(("ERROR %0s @%0t: uncached read (EN=0 or alias) issued a %0d-word request", s ? "D" : "I", $realtime, n))
                if (!dunc[s] && !((s == 1) && na_class(dm[s])) &&
                    !((WAYS > 1) && (lockm[s][WAYS-1:0] == {WAYS{1'b1}})) && !((n == LW) && wrap))
                    `TB_ERR(("ERROR %0s @%0t: cached read miss issued len %0d wrap %b, expected a wrapping line fill", s ? "D" : "I", $realtime, n, wrap))
                dreq[s] = (n == 1) ? 2 : 1;
            end
            rq_ctx[s] = 1'b0;
        end
        // previous-edge state
        pv_v[s] = (v === 1'b1); pv_acc[s] = acc; pv_wr[s] = wr; pv_wrap[s] = wrap; pv_addr[s] = q; pv_len[s] = len;
        pw_v[s] = (wv === 1'b1); pw_acc[s] = (wv === 1'b1) && (wrd === 1'b1); pw_d[s] = wd; pw_s[s] = ws;
    end
endtask

//-----------------------------------------------------------------------------
// AHB data phases
//-----------------------------------------------------------------------------
task check_read_data;                               // s = 0: I (epoch rule), 1: D (strict)
    input integer s;
    input [31:0]  rdata;
    integer       w, n;
    reg     [3:0] ln;
    reg    [31:0] cur;
    begin
        w   = wofs(da[s]);
        cur = shadow[w];
        ln  = (s == 0) ? 4'hf : lanes(da[s][1:0], dsz[s]);
        if (s == 0) begin
            n = wcnt[w] - dbcnt[s];
            if (n == 0) begin
                n_i_strict = n_i_strict + 1;
                if (rdata !== cur)
                    `TB_ERR(("ERROR I @%0t: fetch %h (master %h) returned %h, expected %h", $realtime, da[s], dm[s], rdata, cur))
            end else if (n == 1) begin
                n_i_loose = n_i_loose + 1;
                if ((rdata !== cur) && (rdata !== dbval[s]))
                    `TB_ERR(("ERROR I @%0t: fetch %h returned %h, expected %h or (stale, before FENCE.I) %h", $realtime, da[s], rdata, cur, dbval[s]))
            end else
                n_i_unchk = n_i_unchk + 1;
        end else begin
            if (!dunc[s] && dstale[lofs(da[s])] && !amb[w])
                n_d_unchk = n_d_unchk + 1;
            else if (amb[w]) begin
                n_d_unchk = n_d_unchk + 1;
                if (!lanes_eq(rdata, cur, ln) && !lanes_eq(rdata, amb_old[w], ln))
                    `TB_ERR(("ERROR D @%0t: load %h returned %h, expected %h or %h (reset-cut store)", $realtime, da[s], rdata, cur, amb_old[w]))
            end else begin
                n_d_strict = n_d_strict + 1;
                if (!lanes_eq(rdata, cur, ln))
                    `TB_ERR(("ERROR D @%0t: load %h size %0d (master %h) returned %h, expected %h (lanes %b)", $realtime, da[s], dsz[s], dm[s], rdata, cur, ln))
            end
        end
    end
endtask

task check_residency;                               // hit / miss expectations of a completed read
    input integer s;
    begin
        // a hit the model could not predict leaves the set's bits unknown
        if (!dunc[s] && (dreq[s] == 0) && ((devt[s] != evt[s]) || (dst[s] != L_VAL)) && (WAYS > 1))
            rm_set_unknown(s, lofs(da[s]) % sets_of(s));
        if (dbeat[s] == 1'b0 && dreq[s] != 0)
            `TB_ERR(("ERROR %0s @%0t: read %h completed before its word arrived from memory", s ? "D" : "I", $realtime, da[s]))
        if (dunc[s]) begin
            if (dreq[s] != 2)
                `TB_ERR(("ERROR %0s @%0t: uncached read %h completed without its single-word memory read", s ? "D" : "I", $realtime, da[s]))
        end else if (devt[s] == evt[s]) begin
            if (dfl[s] && (dreq[s] == 0)) begin
                // streaming: served from the line being filled, once its word arrived
                if (!dfl_ok[s])
                    `TB_ERR(("ERROR %0s @%0t: read %h of the line being filled completed before its word arrived", s ? "D" : "I", $realtime, da[s]))
                n_stream[s] = n_stream[s] + 1;
                if (WAYS > 1) rm_used(s, lofs(da[s]));
            end else if (dst[s] == L_VAL) begin
                if (dreq[s] != 0)
                    `TB_ERR(("ERROR %0s @%0t: read %h of a resident line issued a fill", s ? "D" : "I", $realtime, da[s]))
                // (a LATE load whose RAM read gave way to a parked store, or held by
                // a walk, reads its word again: two more wait states each time)
                if (dwait[s] > (s ? D_HIT_MAXW : I_HIT_MAXW) + 2 * drrd[s])
                    `TB_ERR(("ERROR %0s @%0t: hit %h took %0d wait states", s ? "D" : "I", $realtime, da[s], dwait[s]))
                if (s) n_d_hit = n_d_hit + 1; else n_i_hit = n_i_hit + 1;
                if (s && (dwait[1] == 0)) n_d_hit0 = n_d_hit0 + 1;
                if (dreq[s] == 0) rm_used(s, lofs(da[s]));
            end else if ((dst[s] == L_INV) && (dreq[s] == 0))
                `TB_ERR(("ERROR %0s @%0t: read %h of an invalid line completed without a fill", s ? "D" : "I", $realtime, da[s]))
        end
    end
endtask

task check_explicit;
    input integer s;
    input [31:0]  rdata;
    input         resp;
    integer       t;
    reg           ev;
    reg    [31:0] ex;
    integer       er, nt;
    reg     [3:0] ln;
    begin
        t  = dtag[s];
        ev = s ? dq_expv[t] : iq_expv[t];
        ex = s ? dq_exp[t]  : iq_exp[t];
        er = s ? dq_resp[t] : iq_resp[t];
        nt = s ? 0 : iq_note[t];
        ln = (s == 0) ? 4'hf : lanes(da[s][1:0], dsz[s]);
        if ((er == 1) && (resp === 1'b1))
            `TB_ERR(("ERROR %0s @%0t: read %h answered ERROR, the test expects OKAY", s ? "D" : "I", $realtime, da[s]))
        if ((er == 2) && (resp !== 1'b1))
            `TB_ERR(("ERROR %0s @%0t: read %h answered OKAY, the test expects ERROR", s ? "D" : "I", $realtime, da[s]))
        if (ev && (resp !== 1'b1)) begin
            n_explicit = n_explicit + 1;
            if (!lanes_eq(rdata, ex, ln)) begin
                if (nt == 1)
                    `TB_ERR(("ERROR I @%0t: [snoop-vs-drain] fetch %h returned %h, expected the SBA-written %h (a fill started before the store reached memory validated stale data)", $realtime, da[s], rdata, ex))
                else
                    `TB_ERR(("ERROR %0s @%0t: read %h returned %h, the test expects %h", s ? "D" : "I", $realtime, da[s], rdata, ex))
            end
        end
    end
endtask

task obs_dph_start;
    input integer s;
    input [31:0]  a;
    input  [3:0]  mst;
    input         wr;
    input  [2:0]  sz;
    input integer tag;
    integer       w;
    begin
        w = wofs(a);
        dv[s] = 1'b1; da[s] = a; dm[s] = mst; dwr[s] = wr; dsz[s] = sz;
        dunc[s] = !en_m[s] || ((a & UC_MASK) != 0) || ((s == 1) && win_hit(a));
        dst[s] = lst[s*NL + lofs(a)]; devt[s] = evt[s];
        if (ep_e[w] == fepoch) begin dbval[s] = ep_val[w]; dbcnt[s] = ep_cnt[w]; end
        else                   begin dbval[s] = shadow[w]; dbcnt[s] = wcnt[w];   end
        dwait[s] = 0; dreq[s] = 0; ddisc[s] = 1'b0; ddisc_t[s] = 0; ddisc_first[s] = 0; dtag[s] = tag; drrd[s] = 0;
        derr1[s] = 1'b0; dcrit[s] = 1'b0; dany[s] = 1'b0; dbeat[s] = 1'b0;
        // (the line being filled, or one whose fill ended this very cycle: the address
        // phase saw the buffer still valid)
        dfl[s]    = (fl_v[s] ? (fl_line[s] == lofs(a)) : (fl_fs[s] && (fin_t[s] == hcyc) && (fin_line[s] == lofs(a)))) &&
                    !wr && !dunc[s];
        dfl_ok[s] = dfl[s] && fl_am[s][w % LW];
        rq_ctx[s] = 1'b0;
    end
endtask

task obs_d_ahb;
    reg hr, hp;
    begin
        if (dv[1]) begin
            hr = dc_hreadyout; hp = dc_hresp;
            if (hr === 1'b1) begin
                if (dwr[1]) begin
                    if (hp === 1'b1) `TB_ERR(("ERROR D @%0t: store %h answered ERROR (stores are buffered, spec 6.1)", $realtime, da[1]))
                    d_store_commit(da[1], dsz[1], d_hwdata, dm[1], dunc[1]);
                end else begin
                    n_d_ld = n_d_ld + 1;
                    if (hp === 1'b1) begin
                        n_d_errresp = n_d_errresp + 1;
                        if (!dany[1]) `TB_ERR(("ERROR D @%0t: load %h answered ERROR without a memory read error", $realtime, da[1]))
                    end else begin
                        if (dcrit[1]) `TB_ERR(("ERROR D @%0t: load %h completed OKAY although its word came back with mrerr_i", $realtime, da[1]))
                        check_read_data(1, dc_hrdata);
                        check_residency(1);
                    end
                    check_explicit(1, dc_hrdata, hp);
                end
                dv[1] = 1'b0;
            end else begin
                dwait[1] = dwait[1] + 1;
                if (u_dcache.u_core.st_rrd === 1'b1) drrd[1] = drrd[1] + 1;
                if (hp === 1'b1) derr1[1] = 1'b1;
            end
        end
        // snoop pulses (after the stores of this edge)
        if (dc_snoop_valid === 1'b1) begin
            n_snoop = n_snoop + 1;
            begin : snoop_match
                integer k;
                reg     opt;
                opt = 1'b0;
                // the oldest mandatory entry first: an optional one (from before a hart
                // reset) to the same address must not take its pulse
                if ((sq_rp != sq_wp) && (((dc_snoop_addr & ~UC_MASK) >> 2) === ((sq_a[sq_rp % SQ] & ~UC_MASK) >> 2)))
                    opt = 1'b0;
                else
                for (k = sq_opt_lo; k < sq_opt_hi; k = k + 1)
                    if (!opt && (((dc_snoop_addr & ~UC_MASK) >> 2) === ((sq_a[k % SQ] & ~UC_MASK) >> 2))) begin
                        opt = 1'b1; sq_a[k % SQ] = 32'hffff_fffc;
                    end
                if (!opt) begin
                    if (sq_rp == sq_wp)
                        `TB_ERR(("ERROR D @%0t: snoop_valid_o (%h) without a store from a snooped manager", $realtime, dc_snoop_addr))
                    else begin
                        if (((dc_snoop_addr & ~UC_MASK) >> 2) !== ((sq_a[sq_rp % SQ] & ~UC_MASK) >> 2))
                            `TB_ERR(("ERROR D @%0t: snoop_addr_o %h, expected %h", $realtime, dc_snoop_addr, sq_a[sq_rp % SQ]))
                        sq_rp = sq_rp + 1;
                    end
                end
            end
            // I side: the snooped line (and, conservatively, its set) may be gone
            begin : snoop_i
                integer l, k;
                l = lofs(dc_snoop_addr);
                snp_cyc = hcyc; snp_set = l % I_SETS;
                for (k = l % I_SETS; k < NL; k = k + I_SETS) if (lst[k] == L_VAL) lst[k] = (WAYS > 1) ? L_INV : L_UNK;
                if (WAYS > 1) rm_set_clear(0, l % I_SETS);
                if (fl_v[0] && ((fl_line[0] % I_SETS) == (l % I_SETS))) fl_unk[0] = 1'b1;
                evt[0] = evt[0] + 1;
            end
        end else if (dc_snoop_valid !== 1'b0)
            `TB_ERR(("ERROR D @%0t: snoop_valid_o is X", $realtime))
        if ((dc_wbuf_empty === 1'b1) && (sq_rp != sq_wp) && (sq_t[sq_rp % SQ] <= hcyc - 2))
            `TB_ERR(("ERROR D @%0t: a snooped store (%h) drained without its snoop_valid_o pulse", $realtime, sq_a[sq_rp % SQ]))
        // address phase
        if ((d_hready === 1'b1) && d_hsel_c && (d_htrans[1] === 1'b1))
            obs_dph_start(1, d_haddr, d_hmaster, d_hwrite, d_hsize, d_tag);
    end
endtask

task obs_i_ahb;
    reg hr, hp;
    begin
        if (i_inval === 1'b1) begin
            if (fencei_active && ((dirty_cnt != 0) || (cdirty_cnt != 0) || (amb_cnt != 0)))
                `TB_ERR(("ERROR bench @%0t: FENCE.I model pulsed cache_inst_inval_i with stores still buffered", $realtime))
            lines_inv_all(0);
        end
        if (dv[0]) begin
            hr = ic_hreadyout; hp = ic_hresp;
            if ((dm[0] == FETCH) && (i_discard === 1'b1)) begin
                if (!ddisc[0]) begin ddisc[0] = 1'b1; ddisc_first[0] = hcyc; ddisc_t[0] = 0; end
                else ddisc_t[0] = ddisc_t[0] + 1;
            end
            if ((hr === 1'b1) && dwr[0]) begin
                n_i_xfer = n_i_xfer + 1; n_i_wr = n_i_wr + 1;
                if ((hp !== 1'b1) || !derr1[0])
                    `TB_ERR(("ERROR I @%0t: write %h not answered with a two-cycle ERROR (the I-cache takes no writes)", $realtime, da[0]))
                dv[0] = 1'b0;
            end else if (hr === 1'b1) begin
                n_i_xfer = n_i_xfer + 1;
                if (ddisc[0]) begin
                    n_i_disc = n_i_disc + 1;
                    if (dreq[0] == 0) n_i_disc_miss = n_i_disc_miss + 1;
                    // a discarded fetch of a resident line updates the replacement state
                    // as any hit, except with micro-tags when it completes at once: then
                    // only if it hit a micro-tag (unknown here: the set is left unknown)
                    if ((WAYS > 1) && !dunc[0] && (dreq[0] == 0)) begin
                        if ((devt[0] == evt[0]) && (dst[0] == L_VAL) && ((I_HIT_MAXW == 0) || (dwait[0] > 0))) rm_used(0, lofs(da[0]));
                        else if ((devt[0] != evt[0]) || (dst[0] != L_INV)) rm_set_unknown(0, lofs(da[0]) % I_SETS);
                    end
                    // (a streaming fill whose requested word arrived in an earlier cycle no longer
                    // belongs to the transfer: a discard while it completes from S_RESP keeps it;
                    // one in the arrival cycle itself still ends it)
                    if (fl_v[0] && fl_ctx[0] && !(fl_fs[0] && fl_am[0][fl_w0[0]] && (fl_w0t[0] < hcyc))) fl_drop[0] = 1'b1;
                    else if (fin_ctx[0] && (fin_t[0] >= ddisc_first[0])) begin
                        // (the fill ended with the discard: kept or dropped, so its way and bits are unknown too)
                        lst[fin_line[0]] = L_UNK;
                        rm_set_unknown(0, fin_line[0] % I_SETS);
                    end
                    if (rq_ctx[0] && (dreq[0] == 0)) drop_pend[0] = 1'b1;
                    if (sg_v[0] && sg_ctx[0]) sg_ctx[0] = 1'b0;
                    if (fl_v[0]) fl_ctx[0] = 1'b0;
                    rq_ctx[0] = 1'b0;
                end else begin
                    if (hp === 1'b1) begin
                        n_i_errresp = n_i_errresp + 1;
                        if (!dany[0]) `TB_ERR(("ERROR I @%0t: fetch %h answered ERROR without a memory read error", $realtime, da[0]))
                    end else begin
                        if (dcrit[0]) `TB_ERR(("ERROR I @%0t: fetch %h completed OKAY although its word came back with mrerr_i", $realtime, da[0]))
                        check_read_data(0, ic_hrdata);
                        check_residency(0);
                    end
                    check_explicit(0, ic_hrdata, hp);
                    if (fl_v[0]) fl_ctx[0] = 1'b0;
                end
                dv[0] = 1'b0;
            end else begin
                dwait[0] = dwait[0] + 1;
                if ((hp === 1'b1) && !derr1[0]) begin
                    derr1[0] = 1'b1;
                    if (ddisc[0] && (ddisc_first[0] < hcyc))
                        `TB_ERR(("ERROR I @%0t: discarded fetch %h answered with ERROR (spec 5.4: completes at once, OKAY)", $realtime, da[0]))
                end
                if (ddisc[0] && (ddisc_t[0] >= DISC_LAT) && (hp !== 1'b1) && !disc_late_rep) begin
                    disc_late_rep = 1'b1;
                    `TB_ERR(("ERROR I @%0t: fetch %h not completed %0d cycle(s) after cache_inst_discard_i (DISCARD_MAX_LAT=%0d)", $realtime, da[0], ddisc_t[0], DISC_LAT))
                end
            end
        end
        if ((i_hready === 1'b1) && i_hsel_c && (i_htrans[1] === 1'b1))
            obs_dph_start(0, i_haddr, i_hmaster, i_hwrite, i_hsize, i_tag);
    end
endtask

//-----------------------------------------------------------------------------
// APB writes to CTRL
//-----------------------------------------------------------------------------
reg     [1:0] md_wr_m [0:1];                        // MDELEG.WR_PRIV mirror
initial begin md_wr_m[0] = 2'd3; md_wr_m[1] = 2'd3; end

task obs_apb;
    input integer s;
    reg           sel, en, rdy, wr, inv, newen, mach;
    reg     [1:0] pv;
    reg     [7:0] ad;
    reg    [31:0] wd;
    reg     [3:0] st;
    begin
        sel = s ? d_psel : i_psel; en = s ? d_penable : i_penable; rdy = s ? dc_pready : ic_pready;
        wr  = s ? d_pwrite : i_pwrite; ad = s ? d_paddr : i_paddr; wd = s ? d_pwdata : i_pwdata;
        st  = s ? d_pstrb : i_pstrb;
        // MDELEG: a denied write changes nothing (spec 7)
        mach = (`SU_MODE_EN == 0) || ((s ? d_pprot[0] : i_pprot[0]) && !(s ? d_psmode : i_psmode));
        pv   = mach ? 2'd3 : ((s ? d_pprot[0] : i_pprot[0]) ? 2'd1 : 2'd0);
        if (sel && en && (rdy === 1'b1) && wr && (ad == 8'h0C) && mach && st[0] && (`SU_MODE_EN != 0))
            md_wr_m[s] = (wd[1:0] == 2'b10) ? 2'b11 : wd[1:0];
        if ((ad == 8'h0C) ? !mach : (pv < md_wr_m[s])) sel = 1'b0;
        if (sel && en && (rdy === 1'b1) && wr && (ad == 8'h00) && st[0]) begin
            newen = wd[0];
            inv   = wd[1];
`ifdef WP_WT_WB
            if (s == 1) wbm_m = wd[2];
`endif
            if (newen != en_m[s]) begin
                en_m[s] = newen;
                lines_val_to_unk(s);                // whether disabling keeps lines is not specified
            end
            if (inv) begin
                if ((s == 1) && WB_POSSIBLE && wb_will_walk(1'b0)) walk_inv_start; else lines_inv_all(s);
                n_invall = n_invall + 1;
            end
        end
        if (sel && en && (rdy === 1'b1) && wr && (ad == 8'h1C) && st[0] && (WAYS > 1))
            lockm[s] = wd[3:0] & ((4'h1 << WAYS) - 4'h1);
        // MAINT_ADDR / MAINT_SIZE / MAINT_CMD (spec 7): invalidate / flush of a
        // range clears whole sets, one per cycle: those sets become unknown
        if (sel && en && (rdy === 1'b1) && wr && (ad == 8'h10)) mt_addr[s] = wd;
        if (sel && en && (rdy === 1'b1) && wr && (ad == 8'h14)) mt_size[s] = wd;
        if (sel && en && (rdy === 1'b1) && wr && (ad == 8'h18) && st[0] && wd[0] && !mt_busy_seen(s))
            maint_observe(s, wd[2]);
        // (a command written during a WFI clean waits, then starts: observed when it starts)
        if ((s == 1) && (u_dcache.u_apb.mp_q === 1'b1) && (u_dcache.maint_start === 1'b1) && (u_dcache.maint_op[0] === 1'b1))
            maint_observe(1, u_dcache.maint_all);
        // WIN[n] (D-side): 0x40 + 8n BASE, 0x44 + 8n CFG
        if (sel && en && (rdy === 1'b1) && wr && (s == 1) && (ad >= 8'h40) && (ad < 8'h40 + 8*`UC_WINDOWS)) begin
            if (ad[2] == 1'b0) wbase[(ad - 8'h40) >> 3] = wd;
            else begin
                wen[(ad - 8'h40) >> 3]   = wd[0];
                wsize[(ad - 8'h40) >> 3] = (wd[12:8] < 5'd2) ? 5'd2 : wd[12:8];
            end
        end
    end
endtask

//-----------------------------------------------------------------------------
// The observer, every hclk edge
//-----------------------------------------------------------------------------
reg     obs_rst_now;
reg     cond_s;
integer os;
always @(posedge hclk) begin
    hcyc = hcyc + 1;                                // the observer owns the cycle count (no race with another block)
    if (porst_n === 1'b1) begin
        obs_rst_now = (c_hrst_n !== 1'b1) || (hrst_cnt != obs_hrst_seen);
        obs_hrst_seen = hrst_cnt;
        if (obs_rst_now && !rst_prev) n_hrst = n_hrst + 1;
        if (obs_rst_now) obs_hart_reset;

        // write-buffer status (flop output, pre-edge value) against the stores seen so far
        if ((dc_wbuf_empty !== 1'b0) && (dc_wbuf_empty !== 1'b1))
            `TB_ERR(("ERROR D @%0t: wbuf_empty_o is X", $realtime))
        if ((last_store_t == hcyc - 1) && (dc_wbuf_empty === 1'b1))
            `TB_ERR(("ERROR D @%0t: wbuf_empty_o is 1 in the cycle after a store's data phase (spec 6.3)", $realtime))
        else if ((dc_wbuf_empty === 1'b1) && (dirty_cnt > 0))
            `TB_ERR(("ERROR D @%0t: wbuf_empty_o is 1 with %0d stored words not yet written to memory", $realtime, dirty_cnt))
        if ((dc_late_err !== 1'b0) && !late_err_rep) begin
            late_err_rep = 1'b1;
            `TB_ERR(("ERROR D @%0t: late_err_o = %b (no back end here can fail a write)", $realtime, dc_late_err))
        end
        // clock request: a memory operation in progress for two edges in a row
        for (os = 0; os < 2; os = os + 1) begin
            cond_s = (M_valid[os] === 1'b1) || (rd_owed[os] > 0) || (wr_owed[os] > 0) || ((os == 1) && (dirty_cnt > 0));
            if (cond_s && pcond[os] && !obs_rst_now && !rst_prev && (M_hen[os] !== 1'b1) && (hclk_en_rep < 5)) begin
                hclk_en_rep = hclk_en_rep + 1;
                `TB_ERR(("ERROR %0s @%0t: hclk_en_o low while a fill / drain is in progress", os ? "D" : "I", $realtime))
            end
            pcond[os] = cond_s;
        end

        if (obs_rst_now) begin dpt_v[0] = 1'b0; dpt_v[1] = 1'b0; dpt_v[2] = 1'b0; dpt_v[3] = 1'b0; end
        if (!obs_rst_now && WB_POSSIBLE) walk_inv_obs;
        if (!obs_rst_now && PF_I) dpt_obs(0);
        if (!obs_rst_now && PF_D) dpt_obs(1);
        if (!obs_rst_now && PF_I && (u_icache.u_core.pf_start === 1'b1)) dpf_start(0, u_icache.u_core.pf_addr_o);
        if (!obs_rst_now && PF_D && (u_dcache.u_core.pf_start === 1'b1)) dpf_start(1, u_dcache.u_core.pf_addr_o);
        obs_mport(0, obs_rst_now || rst_prev);
        obs_mport(1, obs_rst_now || rst_prev);
        if (!obs_rst_now) begin
            obs_d_ahb;
            obs_i_ahb;
        end
        obs_apb(0);
        obs_apb(1);
        rst_prev = obs_rst_now;
    end
end

//=============================================================================
// AHB managers
//=============================================================================
integer i_idle_pct;                                 // % of cycles an address phase is not issued
integer i_cancel_pct;                               // % of first ERROR cycles in which the next transfer is cancelled
reg     i_pause;
integer d_idle_pct;
integer d_cancel_pct;
reg     d_pause;
integer i_n_done, i_n_abort, d_n_done, d_n_abort, i_n_dmy, d_n_dmy;
initial begin
    i_idle_pct = 20; i_cancel_pct = 50; i_pause = 1'b0;
    d_idle_pct = 20; d_cancel_pct = 50; d_pause = 1'b0;
    i_n_done = 0; i_n_abort = 0; d_n_done = 0; d_n_abort = 0; i_n_dmy = 0; d_n_dmy = 0;
end

// I manager
reg     im_aph_v, im_aph_bus, im_dph_v, im_cancel;
integer im_aph_slot, im_dph_slot, im_dph_cyc, im_seen_rst, im_seed, im_req, im_beats, im_d;
reg     im_disc_on;
reg  [31:0] im_r;
initial begin
    im_aph_v = 1'b0; im_aph_bus = 1'b0; im_dph_v = 1'b0; im_seen_rst = 0; im_seed = `SEED ^ 32'h5a5a_1111;
    im_aph_slot = 0; im_dph_slot = 0; im_dph_cyc = 0; im_req = 0; im_beats = 0; im_disc_on = 1'b0;
    forever begin
        @(posedge hclk);
        if ((c_hrst_n !== 1'b1) || (hrst_cnt != im_seen_rst)) begin
            im_seen_rst = hrst_cnt;
            if (im_dph_v) i_n_abort = i_n_abort + 1;
            if (im_aph_bus) i_n_abort = i_n_abort + 1;
            im_aph_v = 1'b0; im_aph_bus = 1'b0; im_dph_v = 1'b0;
            #1;
            i_htrans = 2'b00; i_haddr = DMY_BASE; i_discard = 1'b0;
        end else begin
            im_cancel = 1'b0;
            if (im_dph_v) begin
                if ((ic_mreq_valid === 1'b1) && (ic_mreq_ready === 1'b1) && (ic_mreq_write !== 1'b1)) im_req = 1;
                if (ic_mrvalid === 1'b1) im_beats = im_beats + 1;
                if (i_hready === 1'b1) begin
                    im_dph_v = 1'b0;
                    i_n_done = i_n_done + 1;
                    if (!in_region(iq_addr[im_dph_slot])) begin
                        i_n_dmy = i_n_dmy + 1;
                        if (i_hrdata !== ~iq_addr[im_dph_slot])
                            `TB_ERR(("ERROR bench @%0t: I dummy subordinate returned %h for %h", $realtime, i_hrdata, iq_addr[im_dph_slot]))
                    end
                end else begin
                    im_dph_cyc = im_dph_cyc + 1;
                    if ((i_hresp === 1'b1) && im_aph_bus) begin
                        im_r = $random(im_seed);
                        if ((im_r[15:0] % 100) < i_cancel_pct) im_cancel = 1'b1;
                    end
                end
            end
            if ((i_hready === 1'b1) && im_aph_bus) begin
                im_dph_v = 1'b1; im_dph_slot = im_aph_slot; im_dph_cyc = 0; im_req = 0; im_beats = 0; im_disc_on = 1'b0;
                im_aph_v = 1'b0; im_aph_bus = 1'b0;
            end
            #1;
            if (im_cancel) begin
                i_htrans = 2'b00;                    // cancel the next transfer in the first ERROR cycle
                im_aph_bus = 1'b0;                   // (reissued later)
            end else if (!im_aph_bus) begin
                if (!im_aph_v && (iq_rp != iq_wp) && !i_pause) begin
                    im_aph_slot = iq_rp % QN; iq_rp = iq_rp + 1; im_aph_v = 1'b1;
                end
                im_r = $random(im_seed);
                if (im_aph_v && ((im_r[15:0] % 100) >= i_idle_pct)) begin
                    i_haddr = iq_addr[im_aph_slot]; i_htrans = (attr_rand && im_r[24]) ? 2'b11 : 2'b10; i_hmaster = iq_mst[im_aph_slot];
                    i_hprot = attr_rand ? im_r[19:16] : {im_r[17:16], 2'b10}; i_tag = im_aph_slot; im_aph_bus = 1'b1;
                    i_hwrite = iq_wr[im_aph_slot];
                    i_hsize  = !attr_rand ? 3'd2 :                       // a random size the address allows
                               iq_addr[im_aph_slot][0] ? 3'd0 :
                               iq_addr[im_aph_slot][1] ? {2'b00, im_r[22]} :
                               ((im_r[23:22] == 2'd3) ? 3'd2 : {1'b0, im_r[23:22]});
                end else begin
                    i_htrans = 2'b00;                // IDLE, with HSEL on the cache or not
                    i_haddr  = im_r[20] ? A(im_r[31:21]) : DMY_BASE;
                end
            end
            if (attr_rand) i_hwdata = $random(im_seed);
            // discard notice: from the chosen cycle of the data phase to its end
            if (im_dph_v) begin
                im_d = iq_disc[im_dph_slot];
                if ((im_d >= 0) && (im_dph_cyc >= im_d)) im_disc_on = 1'b1;
                if ((im_d == -2) && (im_beats > 0))      im_disc_on = 1'b1;
                if ((im_d == -3) && (im_req != 0))       im_disc_on = 1'b1;
                i_discard = im_disc_on;
            end else
                i_discard = 1'b0;
        end
    end
end

// D manager
reg     dmg_aph_v, dmg_aph_bus, dmg_dph_v, dmg_cancel;
integer dmg_aph_slot, dmg_dph_slot, dmg_seen_rst, dmg_seed;
reg  [31:0] dmg_r;
initial begin
    dmg_aph_v = 1'b0; dmg_aph_bus = 1'b0; dmg_dph_v = 1'b0; dmg_seen_rst = 0; dmg_seed = `SEED ^ 32'h3c3c_2222;
    dmg_aph_slot = 0; dmg_dph_slot = 0;
    forever begin
        @(posedge hclk);
        if ((c_hrst_n !== 1'b1) || (hrst_cnt != dmg_seen_rst)) begin
            dmg_seen_rst = hrst_cnt;
            if (dmg_dph_v) d_n_abort = d_n_abort + 1;
            if (dmg_aph_bus) d_n_abort = d_n_abort + 1;
            dmg_aph_v = 1'b0; dmg_aph_bus = 1'b0; dmg_dph_v = 1'b0;
            #1;
            d_htrans = 2'b00; d_haddr = DMY_BASE; d_hwrite = 1'b0;
        end else begin
            dmg_cancel = 1'b0;
            if (dmg_dph_v) begin
                if (d_hready === 1'b1) begin
                    dmg_dph_v = 1'b0;
                    d_n_done = d_n_done + 1;
                    if (!in_region(dq_addr[dmg_dph_slot])) begin
                        d_n_dmy = d_n_dmy + 1;
                        if (!dq_wr[dmg_dph_slot] && (d_hrdata !== ~dq_addr[dmg_dph_slot]))
                            `TB_ERR(("ERROR bench @%0t: D dummy subordinate returned %h for %h", $realtime, d_hrdata, dq_addr[dmg_dph_slot]))
                    end
                end else if ((d_hresp === 1'b1) && dmg_aph_bus) begin
                    dmg_r = $random(dmg_seed);
                    if ((dmg_r[15:0] % 100) < d_cancel_pct) dmg_cancel = 1'b1;
                end
            end
            if ((d_hready === 1'b1) && dmg_aph_bus) begin
                dmg_dph_v = 1'b1; dmg_dph_slot = dmg_aph_slot;
                dmg_aph_v = 1'b0; dmg_aph_bus = 1'b0;
            end
            #1;
            if (dmg_dph_v && dq_wr[dmg_dph_slot]) d_hwdata = dq_data[dmg_dph_slot];
            if (dmg_cancel) begin
                d_htrans = 2'b00;
                dmg_aph_bus = 1'b0;
            end else if (!dmg_aph_bus) begin
                if (!dmg_aph_v && (dq_rp != dq_wp) && !d_pause) begin
                    dmg_aph_slot = dq_rp % QN; dq_rp = dq_rp + 1; dmg_aph_v = 1'b1;
                end
                dmg_r = $random(dmg_seed);
                if (dmg_aph_v && ((dmg_r[15:0] % 100) >= d_idle_pct)) begin
                    d_haddr = dq_addr[dmg_aph_slot]; d_htrans = (attr_rand && dmg_r[24]) ? 2'b11 : 2'b10; d_hwrite = dq_wr[dmg_aph_slot];
                    d_hsize = dq_size[dmg_aph_slot]; d_hmaster = dq_mst[dmg_aph_slot];
                    d_hprot = attr_rand ? dmg_r[19:16] : {dmg_r[17:16], 2'b11}; d_tag = dmg_aph_slot; dmg_aph_bus = 1'b1;
                end else begin
                    d_htrans = 2'b00;
                    d_haddr  = dmg_r[20] ? A(dmg_r[31:21]) : DMY_BASE;
                    d_hwrite = dmg_r[19];
                end
            end
        end
    end
end

//=============================================================================
// Test helpers
//=============================================================================
integer tseed;
initial tseed = `SEED;
reg     stimulus_done = 1'b0;
reg     test_skipped = 1'b0;                     // declaration initialisers: a test may set these at time 0
reg     feat_rst_chk = 1'b0;                     // wait_ready checks the FEAT reset values first

task tick;                                          // one edge, then past the managers' updates
    begin
        @(posedge hclk); #2;
    end
endtask

task wait_ready;
    begin
        while ((porst_n !== 1'b1) || (c_hrst_n !== 1'b1) || (mrst_n !== 1'b1)) tick;
        while (init_done !== 1'b1) tick;
        repeat (2) tick;
        // FEAT at reset: every present feature on; then as the config asks
        if (feat_rst_chk) begin
            apb_rd_check(0, R_FEAT, {29'h0, PF_I, 1'b0, 1'b1}, 32'hffff_ffff);
            apb_rd_check(1, R_FEAT, {29'h0, PF_D, (D_HIT_MAXW == 0), 1'b1}, 32'hffff_ffff);
        end
        apb_wr(1, R_FEAT, feat_on(1'b1));
        i_pf_set(pf_want);
    end
endtask

// I queue
task i_push_x;
    input [31:0]  a;
    input [3:0]   mst;
    input integer disc;
    input         expv;
    input [31:0]  ex;
    input integer resp;
    input integer note;
    integer       k;
    begin
        while ((iq_wp - iq_rp) >= (QN - 4)) tick;
        k = iq_wp % QN;
        iq_addr[k] = a; iq_mst[k] = mst; iq_disc[k] = disc; iq_expv[k] = expv; iq_exp[k] = ex;
        iq_resp[k] = resp; iq_note[k] = note; iq_wr[k] = 1'b0;
        iq_wp = iq_wp + 1;
    end
endtask

task i_fetch;
    input [31:0] a;
    begin
        i_push_x(a, FETCH, -1, 1'b0, 32'h0, 1, 0);
    end
endtask

task i_write;                                       // a write to the I-cache: answered ERROR
    input [31:0] a;
    input [3:0]  mst;
    begin
        i_push_x(a, mst, -1, 1'b0, 32'h0, 2, 0);
        iq_wr[(iq_wp - 1) % QN] = 1'b1;
    end
endtask

task i_fetch_exp;
    input [31:0] a;
    input [31:0] ex;
    begin
        i_push_x(a, FETCH, -1, 1'b1, ex, 1, 0);
    end
endtask

task i_wait_idle;
    integer t;
    begin
        t = 0;
        while (((iq_rp != iq_wp) || im_aph_v || im_dph_v) && (t < 200000)) begin tick; t = t + 1; end
        if (t >= 200000) `TB_ERR(("ERROR @%0t: I manager never became idle", $realtime))
    end
endtask

// D queue
task d_push_x;
    input [31:0]  a;
    input         wr;
    input [2:0]   sz;
    input [31:0]  data;
    input [3:0]   mst;
    input         expv;
    input [31:0]  ex;
    input integer resp;
    integer       k;
    begin
        while ((dq_wp - dq_rp) >= (QN - 4)) tick;
        k = dq_wp % QN;
        dq_addr[k] = a; dq_wr[k] = wr; dq_size[k] = sz; dq_data[k] = data; dq_mst[k] = mst;
        dq_expv[k] = expv; dq_exp[k] = ex; dq_resp[k] = resp;
        dq_wp = dq_wp + 1;
    end
endtask

task d_load;
    input [31:0] a;
    input [2:0]  sz;
    begin
        d_push_x(a, 1'b0, sz, 32'h0, HART_D, 1'b0, 32'h0, 1);
    end
endtask

task d_load_exp;
    input [31:0] a;
    input [2:0]  sz;
    input [31:0] ex;
    begin
        d_push_x(a, 1'b0, sz, 32'h0, HART_D, 1'b1, ex, 1);
    end
endtask

task d_store;
    input [31:0] a;
    input [2:0]  sz;
    input [31:0] data;
    input [3:0]  mst;
    begin
        d_push_x(a, 1'b1, sz, data, mst, 1'b0, 32'h0, 0);
    end
endtask

task d_wait_idle;
    integer t;
    begin
        t = 0;
        while (((dq_rp != dq_wp) || dmg_aph_v || dmg_dph_v) && (t < 200000)) begin tick; t = t + 1; end
        if (t >= 200000) `TB_ERR(("ERROR @%0t: D manager never became idle", $realtime))
    end
endtask

task d_wait_inflight;                              // the transfers already on the bus (queue ignored)
    integer t;
    begin
        t = 0;
        while ((dmg_aph_bus || dmg_dph_v) && (t < 200000)) begin tick; t = t + 1; end
    end
endtask

task i_wait_inflight;
    integer t;
    begin
        t = 0;
        while ((im_aph_bus || im_dph_v) && (t < 200000)) begin tick; t = t + 1; end
    end
endtask

// the core's FENCE.I clean handshake (four-phase): dirty lines written back
integer n_clean;
initial n_clean = 0;
task clean_hs;
    integer t;
    begin
        @(posedge hclk); #1 d_clean_req = 1'b1;
        t = 0;
        while ((dc_clean_ack !== 1'b1) && (t < 200000)) begin @(posedge hclk); t = t + 1; end
        if (t >= 200000) `TB_ERR(("ERROR @%0t: clean_ack_o never rose", $realtime))
        #1 d_clean_req = 1'b0;
        @(posedge hclk);
        if (dc_clean_ack !== 1'b0) `TB_ERR(("ERROR @%0t: clean_ack_o still high after the request dropped", $realtime))
        n_clean = n_clean + 1;
    end
endtask

task wait_wbuf_empty;                               // buffer drained: wbuf_empty_o = 1 and every store in memory
    integer t;
    begin
        t = 0;
        if (WB_POSSIBLE) clean_hs;                  // write-back: the dirty lines too
        tick;
        while (((dc_wbuf_empty !== 1'b1) || (dirty_cnt != 0) || (cdirty_cnt != 0)) && (t < 100000)) begin tick; t = t + 1; end
        if (t >= 100000) `TB_ERR(("ERROR @%0t: write buffer never drained (wbuf_empty_o %b, %0d buffered, %0d in dirty lines)", $realtime, dc_wbuf_empty, dirty_cnt, cdirty_cnt))
        resolve_amb;
    end
endtask

// every completed store is in memory (accepted by the back end)
task check_mem_shadow;
    integer w, bad;
    begin
        bad = 0;
        for (w = 0; w < NW; w = w + 1)
            if (!amb[w] && (mshadow[w] !== shadow[w])) begin
                bad = bad + 1;
                if (bad <= 5) `TB_ERR(("ERROR @%0t: memory word %0d (%h) = %h, the stores left %h", $realtime, w, A(w), mshadow[w], shadow[w]))
            end
        if (bad > 5) `TB_ERR(("ERROR @%0t: %0d memory words differ from the stores", $realtime, bad))
    end
endtask

// the memory array itself (after the controller has written its FIFOs)
task check_backend;
    integer w, bad;
    begin
        repeat (300) tick;
        bad = 0;
        for (w = 0; w < NW; w = w + 1)
            if (be_read(w) !== mshadow[w]) begin
                bad = bad + 1;
                if (bad <= 5) `TB_ERR(("ERROR @%0t: memory array word %0d = %h, expected %h", $realtime, w, be_read(w), mshadow[w]))
            end
    end
endtask

// FENCE with a write predecessor (spec_core_cache_signals 4.4): wait for the
// buffer, then memory holds every store
task fence_w;
    begin
        d_wait_idle;
        wait_wbuf_empty;
        check_mem_shadow;
        n_fence = n_fence + 1;
    end
endtask

// FENCE.I (spec_core_cache_signals 4.2/4.3 option (b)): the data port drains,
// wbuf_empty, then a one-cycle registered invalidate pulse. The I manager keeps
// running (a sequential fetch may be in flight); with micro-tags the core
// leaves a bubble after the pulse.
task fence_i;
    begin
        d_wait_idle;                                // the stores before the FENCE.I
        d_pause = 1'b1;
        d_wait_inflight;
        wait_wbuf_empty;
        fencei_active = 1'b1;
`ifdef I_HIT_FLOP
        i_pause = 1'b1;
        i_wait_inflight;
`endif
        @(posedge hclk); #1 i_inval = 1'b1;
        @(posedge hclk); #1 i_inval = 1'b0;
`ifdef I_HIT_FLOP
        @(posedge hclk); #1 i_pause = 1'b0;
`endif
        fencei_active = 1'b0;
        d_pause = 1'b0;
        n_fencei = n_fencei + 1;
    end
endtask

// back-door write of memory (an agent outside the caches); never while a
// buffered store to the word is pending
task poke;
    input integer w;
    input [31:0]  v;
    begin
        if (dirty[w]) `TB_ERR(("ERROR bench @%0t: poke of word %0d with a buffered store pending", $realtime, w))
        note_store(w);
        shadow[w] = v; mshadow[w] = v;
        be_write(w, v);
        if ((lst[NL + (w >> LWB)] != L_INV) || (fl_v[1] && (fl_line[1] == (w >> LWB)))) dstale[w >> LWB] = 1'b1;
        poke_gen = poke_gen + 1;
    end
endtask

task hart_reset_pulse;
    input integer cycles;
    begin
        @(posedge hclk); #2 hart_n = 1'b0;
        repeat (cycles) @(posedge hclk);
        #2 hart_n = 1'b1;
    end
endtask

// APB4 transfer (M-mode)
reg     [2:0] apb_pprot_v;                          // privilege of the next APB transfers (tests set it)
reg           apb_psmode_v;
reg     [3:0] apb_pstrb_v;                          // write strobes of the next APB writes (tests set it)
initial begin apb_pprot_v = 3'b001; apb_psmode_v = 1'b0; apb_pstrb_v = 4'hf; end

task apb_xfer;
    input         side;                             // 0: I-cache, 1: D-cache
    input         wr;
    input  [7:0]  ad;
    input  [31:0] wd;
    output [31:0] rd;
    output        slverr;
    integer       t;
    begin
        @(posedge hclk); #1;
        if (side) begin d_psel = 1'b1; d_penable = 1'b0; d_pwrite = wr; d_paddr = ad; d_pwdata = wd; d_pstrb = wr ? apb_pstrb_v : 4'h0; d_pprot = apb_pprot_v; d_psmode = apb_psmode_v; end
        else      begin i_psel = 1'b1; i_penable = 1'b0; i_pwrite = wr; i_paddr = ad; i_pwdata = wd; i_pstrb = wr ? apb_pstrb_v : 4'h0; i_pprot = apb_pprot_v; i_psmode = apb_psmode_v; end
        @(posedge hclk); #1;
        if (side) d_penable = 1'b1; else i_penable = 1'b1;
        t = 0;
        @(posedge hclk);
        while (((side ? dc_pready : ic_pready) !== 1'b1) && (t < 1000)) begin @(posedge hclk); t = t + 1; end
        if (t >= 1000) `TB_ERR(("ERROR APB %0s @%0t: PREADY never rose", side ? "D" : "I", $realtime))
        rd     = side ? dc_prdata : ic_prdata;
        slverr = side ? dc_pslverr : ic_pslverr;
        #1;
        if (side) begin d_psel = 1'b0; d_penable = 1'b0; end
        else      begin i_psel = 1'b0; i_penable = 1'b0; end
    end
endtask

reg [31:0] apb_rd_v;
reg        apb_err_v;

task apb_wr;
    input        side;
    input [7:0]  ad;
    input [31:0] wd;
    begin
        apb_xfer(side, 1'b1, ad, wd, apb_rd_v, apb_err_v);
        if (apb_err_v !== 1'b0) `TB_ERR(("ERROR APB %0s @%0t: write %h to 0x%h: PSLVERR %b", side ? "D" : "I", $realtime, wd, ad, apb_err_v))
    end
endtask

task apb_rd_check;                                  // read and compare under a mask
    input        side;
    input [7:0]  ad;
    input [31:0] ex;
    input [31:0] mask;
    begin
        apb_xfer(side, 1'b0, ad, 32'h0, apb_rd_v, apb_err_v);
        if (apb_err_v !== 1'b0) `TB_ERR(("ERROR APB %0s @%0t: read 0x%h: PSLVERR %b", side ? "D" : "I", $realtime, ad, apb_err_v))
        if ((apb_rd_v & mask) !== (ex & mask))
            `TB_ERR(("ERROR APB %0s @%0t: read 0x%h = %h, expected %h (mask %h)", side ? "D" : "I", $realtime, ad, apb_rd_v, ex, mask))
    end
endtask

localparam [7:0] R_CTRL = 8'h00, R_STATUS = 8'h04, R_FEAT = 8'h30;

// CTRL.WB requested by the configuration (WT_WB: the bench runs write-back
// unless a test changes it)
reg wb_want;
reg pf_want;                                        // I FEAT.PF_EN requested (PREFETCH builds)
initial pf_want = (`PREFETCH != 0);
`ifdef WP_WT_WB
initial wb_want = 1'b1;
`else
initial wb_want = 1'b0;
`endif

task cache_en;                                      // CTRL.EN on one side (managers should be idle)
    input side;
    input en;
    begin
        // write-back: disabling first cleans (uncached accesses then see memory);
        // enabling invalidates (lines left stale while disabled)
        if (WB_POSSIBLE && side && !en && en_m[1]) clean_hs;
        apb_wr(side, R_CTRL, {29'h0, side & wb_want, WB_POSSIBLE & side & en & !en_m[1], en});
    end
endtask

task i_pf_set;                                      // I FEAT.PF_EN (FS_EN as FS_ON asks)
    input en;
    begin
        pf_want = en;
        apb_wr(0, R_FEAT, {29'h0, en, 1'b0, (`FS_ON != 0)});
    end
endtask

task inv_all;                                       // CTRL.INV_ALL, EN kept
    input side;
    begin
        apb_wr(side, R_CTRL, {29'h0, side & wb_want, 1'b1, en_m[side]});
    end
endtask

// random fetch stream: code-like (sequential runs, jumps) over [lo, lo+nw)
task i_rand;
    input integer n;
    input integer lo;
    input integer nw;
    input integer disc_pct;                         // % of fetches with a discard notice
    input integer oth_pct;                          // % of fetches by another manager tag (the notice must be ignored)
    input integer dmy_pct;                          // % of transfers to the other subordinate
    integer       k, pc, dc;
    reg    [31:0] r, a;
    reg     [3:0] m;
    begin
        pc = 0;
        for (k = 0; k < n; k = k + 1) begin
            r = $random(tseed);
            if (r[2:0] == 3'd0) pc = r[31:8] % nw;
            else                pc = (pc + 1) % nw;
            a = A(lo + pc);
            r = $random(tseed);
            if ((r[7:0] % 100) < dmy_pct) a = DMY_BASE | {r[31:24], 2'b00};
            m = ((r[15:8] % 100) < oth_pct) ? 4'h2 : FETCH;
            if ((r[23:16] % 100) < disc_pct) begin
                case (r[26:24])
                    3'd0, 3'd1: dc = 0;
                    3'd2:       dc = 1;
                    3'd3:       dc = 2;
                    3'd4:       dc = 4 + r[29:27];
                    3'd5:       dc = -2;
                    default:    dc = -3;
                endcase
            end else
                dc = -1;
            i_push_x(a, m, dc, 1'b0, 32'h0, 0, 0);
        end
    end
endtask

// random data stream over [lo, lo+nw): mixed sizes, a hot subset, SBA stores
task d_rand;
    input integer n;
    input integer lo;
    input integer nw;
    input integer st_pct;
    input integer sba_pct;
    input integer dmy_pct;
    integer       k, w;
    reg    [31:0] r, a, d;
    reg     [2:0] sz;
    reg     [3:0] m;
    begin
        for (k = 0; k < n; k = k + 1) begin
            r = $random(tseed);
            w = r[3] ? (r[31:12] % 64) : (r[31:12] % nw);   // half the accesses in a hot 256 B
            sz = (r[1:0] == 2'd3) ? 3'd2 : {1'b0, r[1:0]};
            a  = A(lo + w);
            if (sz == 3'd1) a[1] = r[4];
            if (sz == 3'd0) a[1:0] = r[5:4];
            r = $random(tseed);
            if ((r[7:0] % 100) < dmy_pct) a = DMY_BASE | {r[31:24], 2'b00};
            m = ((r[15:8] % 100) < sba_pct) ? (((NA_MK != 4'h0) && r[16]) ? NA_HM : SBA) : HART_D;
            d = $random(tseed);
            d_push_x(a, ((r[23:16] % 100) < st_pct), sz, d, m, 1'b0, 32'h0, 0);
        end
    end
endtask

//=============================================================================
// Stimulus, end of test
//=============================================================================
`include "stimulus.v"

initial begin
`ifndef NODUMP
    $dumpfile("tb_arv_cache.vcd");
    $dumpvars(0, tb_arv_cache);
`endif
    $display(" SIMULATION SEED %0d", `SEED);
    wait (stimulus_done === 1'b1);
    if (!test_skipped) begin
        i_wait_idle;
        d_wait_idle;
        wait_wbuf_empty;
        check_mem_shadow;
        check_backend;
        if (u_i_chk.n_aph != (u_i_chk.n_dph + u_i_chk.n_abort))
            `TB_ERR(("ERROR I AHB: %0d address phases, %0d data phases completed, %0d abandoned by reset", u_i_chk.n_aph, u_i_chk.n_dph, u_i_chk.n_abort))
        if (u_d_chk.n_aph != (u_d_chk.n_dph + u_d_chk.n_abort))
            `TB_ERR(("ERROR D AHB: %0d address phases, %0d data phases completed, %0d abandoned by reset", u_d_chk.n_aph, u_d_chk.n_dph, u_d_chk.n_abort))
    end
    repeat (10) @(posedge hclk);
    $display("");
    $display(" I: %0d transfers (%0d other subordinate), checked %0d exact / %0d old-or-new / %0d unchecked, %0d hits, %0d fills, %0d single reads, %0d ERROR",
             n_i_xfer, i_n_dmy, n_i_strict, n_i_loose, n_i_unchk, n_i_hit, n_fill[0], n_single[0], n_i_errresp);
    $display("    discards %0d (%0d before any request), fills dropped %0d, fills killed by invalidate/reset %0d (I mid-fill invalidates %0d)",
             n_i_disc, n_i_disc_miss, n_drop, n_kill, n_inval_midfill);
    $display(" D: %0d loads (%0d exact, %0d unchecked), %0d stores (%0d SBA), %0d hits, %0d fills, %0d single reads, %0d ERROR, %0d other subordinate",
             n_d_ld, n_d_strict, n_d_unchk, n_d_st, n_d_sba_st, n_d_hit, n_fill[1], n_single[1], n_d_errresp, d_n_dmy);
    if (PF_D) $display("    prefetch fills %0d (%0d requests accepted), %0d used", n_dpf, n_dpf_req, n_dpf_use);
    $display(" memory: %0d write requests, %0d write words, %0d read words (%0d with mrerr_i); snoops %0d",
             n_wr_req, n_wr_words, n_beats, n_beat_err, n_snoop);
    if (PF_I) $display(" prefetch fills %0d (%0d requests accepted), %0d used", n_ipf, n_ipf_req, n_ipf_use);
    $display(" events: hart resets %0d (transfers abandoned I %0d D %0d, reset-cut stores %0d), FENCE.I %0d, FENCE %0d, INV_ALL %0d, explicit checks %0d",
             n_hrst, i_n_abort, d_n_abort, n_amb, n_fencei, n_fence, n_invall, n_explicit);
    $display(" reads truncated by the back end (hint) %0d", n_trunc);
    $display(" bench errors %0d, AHB checker errors I %0d D %0d, back-end model errors %0d",
             errors, u_i_chk.errors, u_d_chk.errors, backend_errors(0));
    if (test_skipped && (errors == 0)) begin
        $display(" ===============================================");
        $display("|              SIMULATION SKIPPED               |");
        $display("|  (test not applicable to this configuration)  |");
        $display(" ===============================================");
    end else if ((errors == 0) && (u_i_chk.errors == 0) && (u_d_chk.errors == 0) && (backend_errors(0) == 0)) begin
        $display(" ===============================================");
        $display("|               SIMULATION PASSED               |");
        $display(" ===============================================");
    end else begin
        $display(" ===============================================");
        $display("|               SIMULATION FAILED               |");
        $display(" ===============================================");
    end
    $finish;
end

initial begin
    #(TM * R * `TIMEOUT_CYC);
    $display("TIMEOUT");
    $display("|               SIMULATION FAILED               |");
    $finish;
end

endmodule
