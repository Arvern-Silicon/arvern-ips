//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_cache_apb
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_cache_apb.v
// Module Description : APB4 completer of arv_icache / arv_dcache.
//                        + 0x00 CTRL      [0] EN, [1] INV_ALL (write 1: every
//                          line invalid from the access's edge, reads 0),
//                          [2] WB (write-back mode, WB_SEL builds), [6:4]
//                          HPM_SEL, [7] FREEZE (the event counters hold)
//                        + 0x04 STATUS    [0] WBUF_EMPTY, [1] FILL_BUSY,
//                          [2] MAINT_BUSY, [3] LATE_ERR (write 1 clears)
//                        + 0x08 ERR_ADDR  address of a failed buffered write
//                        + 0x0C MDELEG    minimum privilege for reads [3:2]
//                          and writes [1:0] of the other registers (0 user,
//                          1 supervisor, 3 machine; 2 reads as 3), [8] RESP:
//                          1 = a denied access answers PSLVERR, 0 = it is
//                          ignored (reads 0); writable from M-mode only. With
//                          SU_MODE_EN = 0 every access is a machine access and
//                          MDELEG is the constant reset value
//                        + 0x10 MAINT_ADDR, 0x14 MAINT_SIZE (bytes),
//                          0x18 MAINT_CMD: [1:0] operation (1 invalidate,
//                          2 clean, 3 flush; on a write-through cache clean
//                          writes nothing and flush invalidates), [2] the
//                          whole cache; a write starts it, STATUS.MAINT_BUSY
//                          until done (a command written while busy is
//                          ignored)
//                        + 0x1C LOCK      [WAYS-1:0] per-way lock (WAYS > 1)
//                        + 0x20 CNT_ACC, 0x24 CNT_MISS, 0x28 CNT_FILL_CYC,
//                          0x2C CNT_WBUF_STALL: 32-bit event counters, a write
//                          clears one; PREFETCH (PFC_SEL): 0x34 CNT_PF
//                          prefetch fills started, 0x38 CNT_PF_USE first uses
//                          of a prefetched line; write-back builds (WBC_SEL):
//                          0x60 CNT_WB lines written back
//                        + 0x3C CAP       the build (read-only, CAP)
//                        + 0x30 FEAT      per-feature enables, each present
//                          only in the builds with its feature (FEAT_SEL),
//                          reset to FEAT_RST, read 0 otherwise: [0] FS_EN
//                          (streaming fills; a change takes effect at the next
//                          miss), [1] PY_EN (D, LATE), [2] PF_EN
//                          (PREFETCH), [3] WC_EN (D, write-back: clean
//                          while the core sleeps in WFI)
//                        + 0x40 + 8n WIN[n].BASE, 0x44 + 8n WIN[n].CFG
//                          (n < UC_WINDOWS): CFG [0] enable, [12:8] size as a
//                          power of two in bytes (2-31)
//                        + unmapped offsets read 0, writes are ignored
//                        + zero wait states; PCLK is HCLK
//----------------------------------------------------------------------------
`default_nettype none

module  arv_cache_apb #(
    parameter               WAYS         = 1,             // ways of the cache (LOCK width)
    parameter               UC_WINDOWS   = 0,             // uncached windows (0-4)
    parameter               WB_SEL       = 0,             // 1: CTRL.WB exists (write-policy select)
    parameter         [7:0] FEAT_SEL     = 8'h00,         // FEAT bits that exist
    parameter         [7:0] FEAT_RST     = 8'h00,         // their reset values
    parameter               IS_D         = 0,             // D-side (WBUF_EMPTY, LATE_ERR, ERR_ADDR, CNT_WBUF_STALL)
    parameter               PFC_SEL      = 0,             // 1: CNT_PF / CNT_PF_USE exist (PREFETCH)
    parameter               WBC_SEL      = 0,             // 1: CNT_WB exists (write-back capable)
    parameter        [31:0] CAP          = 32'h0,         // CAP: the build (read-only)
    parameter               SU_MODE_EN   = 1,             // 0: M-only core (no privilege below M)
    parameter               ASYNC_RST_EN = 1              // Reset style: 1=async active-low reset, 0=synchronous reset
) (
    input  wire             clk_i,                        // clock (HCLK)
    input  wire             rst_n_i,                      // hart / system reset

    input  wire             psel_i,
    input  wire             penable_i,
    input  wire       [7:0] paddr_i,
    input  wire             pwrite_i,
    input  wire      [31:0] pwdata_i,
    input  wire       [3:0] pstrb_i,
    input  wire       [2:0] pprot_i,
    input  wire             psmode_i,
    output wire             pready_o,
    output wire      [31:0] prdata_o,
    output wire             pslverr_o,

    output wire             ctrl_en_o,                    // cache enabled
    output wire             inv_all_o,                    // invalidate-all pulse
    output wire             wb_mode_o,                    // write-back mode (WB_SEL)
    output wire       [2:0] hpm_sel_o,                    // event on hpm_event_o
    output wire       [7:0] feat_o,                       // FEAT: per-feature enables
    output wire  [WAYS-1:0] lock_o,                       // locked ways
    output wire [UC_WINDOWS*32+31:0] win_base_o,          // per window: base (bits 31:0 of entry n)
    output wire [UC_WINDOWS*32+31:0] win_mask_o,          // per window: address bits ignored by the match
    output wire [UC_WINDOWS:0]       win_en_o,            // per window: enabled (top bit: unused, 0)

    output wire             maint_start_o,                // maintenance command (one cycle)
    output wire       [1:0] maint_op_o,                   // its operation
    output wire             maint_all_o,                  // the whole cache
    output wire      [31:0] maint_addr_o,                 // range start (byte address)
    output wire      [31:0] maint_size_o,                 // range length (bytes)
    input  wire             maint_busy_i,
    input  wire             maint_wc_i,                   // the walk busy is a WFI clean (a command then waits)
    output wire             maint_pend_o,                 // a command waits for it

    input  wire             wbuf_empty_i,                 // status
    input  wire             busy_i,
    input  wire             late_err_i,                   // a buffered write failed (pulse)
    input  wire      [31:0] late_addr_i,
    output wire             late_err_o,                   // STATUS.LATE_ERR (level, sticky)

    input  wire       [6:0] cnt_ev_i                      // {line written back, prefetch used, prefetch started, wbuf stall, fill wait, miss, access} this cycle
);

//=============================================================================
// 1)  ACCESS AND PRIVILEGE
//=============================================================================

localparam [8:0] MDELEG_RST = 9'h10F;                     // M-only both ways, PSLVERR

wire        acc_valid = psel_i & penable_i;
wire        acc_write = acc_valid &  pwrite_i;
wire        acc_read  = acc_valid & ~pwrite_i;
wire  [5:0] wa        = paddr_i[7:2];

wire        machine;
wire  [1:0] priv;
wire  [1:0] md_wr_priv;
wire  [1:0] md_rd_priv;
wire        md_resp;
wire [31:0] mdeleg;

generate
if (SU_MODE_EN) begin : g_su
    assign machine = pprot_i[0] & ~psmode_i;
    assign priv    = machine ? 2'b11 : ((pprot_i[0] & psmode_i) ? 2'b01 : 2'b00);

    wire md_wr = acc_write & (wa == 6'h03) & machine;
    wire [1:0] wr_wd = (pwdata_i[1:0] == 2'b10) ? 2'b11 : pwdata_i[1:0];
    wire [1:0] rd_wd = (pwdata_i[3:2] == 2'b10) ? 2'b11 : pwdata_i[3:2];
    arv_ipdff #(.WIDTH(2), .RST_VAL(MDELEG_RST[1:0]), .ARST_EN(ASYNC_RST_EN)) u_md_wr (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(md_wr & pstrb_i[0]), .d_i(wr_wd),       .q_o(md_wr_priv));
    arv_ipdff #(.WIDTH(2), .RST_VAL(MDELEG_RST[3:2]), .ARST_EN(ASYNC_RST_EN)) u_md_rd (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(md_wr & pstrb_i[0]), .d_i(rd_wd),       .q_o(md_rd_priv));
    arv_ipdff #(.WIDTH(1), .RST_VAL(MDELEG_RST[8]),   .ARST_EN(ASYNC_RST_EN)) u_md_resp (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(md_wr & pstrb_i[1]), .d_i(pwdata_i[8]), .q_o(md_resp));
end else begin : g_m_only
    // an M-only core presents machine accesses only
    assign machine    = 1'b1;
    assign priv       = 2'b11;
    assign md_wr_priv = MDELEG_RST[1:0];
    assign md_rd_priv = MDELEG_RST[3:2];
    assign md_resp    = MDELEG_RST[8];
    wire   prot_unused = pprot_i[0] | psmode_i | pstrb_i[1];
end
endgenerate
assign mdeleg = {23'h0, md_resp, 4'h0, md_rd_priv, md_wr_priv};

// decoded registers
wire        s_ctrl   = (wa == 6'h00);
wire        s_status = (wa == 6'h01);
wire        s_err    = (wa == 6'h02) & (IS_D != 0);
wire        s_md     = (wa == 6'h03);
wire        s_maddr  = (wa == 6'h04);
wire        s_msize  = (wa == 6'h05);
wire        s_mcmd   = (wa == 6'h06);
wire        s_lock   = (wa == 6'h07) & (WAYS > 1);
wire        s_cacc   = (wa == 6'h08);
wire        s_cmiss  = (wa == 6'h09);
wire        s_cfill  = (wa == 6'h0A);
wire        s_cwbs   = (wa == 6'h0B) & (IS_D != 0);
wire        s_feat   = (wa == 6'h0C);
wire        s_cdpf   = (wa == 6'h0D) & (PFC_SEL != 0);
wire        s_cdpu   = (wa == 6'h0E) & (PFC_SEL != 0);
wire        s_cap    = (wa == 6'h0F);
wire        s_cwb    = (wa == 6'h18) & (WBC_SEL != 0);
wire [UC_WINDOWS:0] s_wbase;
wire [UC_WINDOWS:0] s_wcfg;

// MDELEG itself: machine accesses only; the others per MDELEG
wire        wr_ok;
wire        rd_ok;
generate
if (SU_MODE_EN) begin : g_ok_su
    assign wr_ok = s_md ? machine : (priv >= md_wr_priv);
    assign rd_ok = s_md ? machine : (priv >= md_rd_priv);
end else begin : g_ok_m
    assign wr_ok = 1'b1;
    assign rd_ok = 1'b1;
    wire   ok_unused = (|priv) | (|md_wr_priv) | (|md_rd_priv) | machine;
end
endgenerate
wire        wr_go    = acc_write & wr_ok;
// the byte lanes a write updates (PSTRB); a write with no strobe changes nothing
wire [31:0] wr_lane  = {{8{pstrb_i[3]}}, {8{pstrb_i[2]}}, {8{pstrb_i[1]}}, {8{pstrb_i[0]}}};
wire        wr_any   = |pstrb_i;
wire        rd_go    = acc_read  & rd_ok;

assign pready_o  = 1'b1;
assign pslverr_o = md_resp & ((acc_write & ~wr_ok) | (acc_read & ~rd_ok));

//=============================================================================
// 2)  CTRL, STATUS, ERR_ADDR, LOCK
//=============================================================================

wire        w_ctrl = wr_go & s_ctrl & pstrb_i[0];
wire  [2:0] hpm_sel;
wire        wb_mode_q;
wire        frz_q;                                       // CTRL.FREEZE: the counters hold

arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_en (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(w_ctrl), .d_i(pwdata_i[0]),   .q_o(ctrl_en_o));
arv_ipdff #(.WIDTH(3), .ARST_EN(ASYNC_RST_EN)) u_hpm_sel (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(w_ctrl), .d_i(pwdata_i[6:4]), .q_o(hpm_sel));
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_frz (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(w_ctrl), .d_i(pwdata_i[7]),   .q_o(frz_q));
generate
if (WB_SEL) begin : g_wb_sel
    arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_wb (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(w_ctrl), .d_i(pwdata_i[2]),   .q_o(wb_mode_q));
end else begin : g_no_wb_sel
    assign wb_mode_q = 1'b0;
end
endgenerate
// FEAT: one flop per present bit, reset to its FEAT_RST value
wire        w_feat = wr_go & s_feat & pstrb_i[0];
genvar gf;
generate
for (gf = 0; gf < 8; gf = gf + 1) begin : g_feat
    if (FEAT_SEL[gf]) begin : g_on
        arv_ipdff #(.WIDTH(1), .RST_VAL(FEAT_RST[gf]), .ARST_EN(ASYNC_RST_EN)) u_feat (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(w_feat), .d_i(pwdata_i[gf]), .q_o(feat_o[gf]));
    end else begin : g_off
        assign feat_o[gf] = 1'b0;
    end
end
endgenerate
// the invalidate takes effect at the edge that ends the APB access
assign inv_all_o = w_ctrl & pwdata_i[1];
assign wb_mode_o = wb_mode_q;
assign hpm_sel_o = hpm_sel;

// LATE_ERR: sticky, write 1 clears; ERR_ADDR keeps the first failing address
wire        late_q;
wire [31:0] err_addr;
wire        late_clr = wr_go & s_status & pstrb_i[0] & pwdata_i[3];
generate
if (IS_D) begin : g_late
    arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_late (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(late_err_i | late_clr), .d_i(late_err_i), .q_o(late_q));
    arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_err_addr (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(late_err_i & ~late_q),  .d_i(late_addr_i), .q_o(err_addr));
end else begin : g_no_late
    assign late_q   = 1'b0;
    assign err_addr = 32'h0;
    wire   late_unused = late_err_i | (|late_addr_i) | late_clr;
end
endgenerate
assign late_err_o = late_q;

arv_ipdff #(.WIDTH(WAYS), .ARST_EN(ASYNC_RST_EN)) u_lock (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_lock & pstrb_i[0]), .d_i(pwdata_i[WAYS-1:0]), .q_o(lock_o));

//=============================================================================
// 3)  MAINTENANCE
//=============================================================================

wire [31:0] maddr;
wire [31:0] msize;
arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_maddr (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_maddr & wr_any), .d_i((pwdata_i & wr_lane) | (maddr & ~wr_lane)), .q_o(maddr));
arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_msize (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_go & s_msize & wr_any), .d_i((pwdata_i & wr_lane) | (msize & ~wr_lane)), .q_o(msize));
// a command written while busy is ignored, except during a WFI clean (software did not start it): it then waits,
// and starts once that walk has stopped
wire        mc_wr = wr_go & s_mcmd & pstrb_i[0] & (pwdata_i[1:0] != 2'b00);
wire        mp_q;
wire        mr_wr_q;                                      // MAINT_ADDR / MAINT_SIZE written last cycle
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_mr_wr (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(wr_go & (s_maddr | s_msize)), .q_o(mr_wr_q));
wire  [2:0] mp_cmd;
arv_ipdff #(.WIDTH(1), .ARST_EN(ASYNC_RST_EN)) u_mp (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i((mc_wr & maint_busy_i & maint_wc_i) | (~maint_busy_i & ~mr_wr_q)),
                .d_i(maint_busy_i), .q_o(mp_q));
arv_ipdff #(.WIDTH(3), .ARST_EN(ASYNC_RST_EN)) u_mp_cmd (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(mc_wr & maint_busy_i & maint_wc_i & ~mp_q), .d_i(pwdata_i[2:0]), .q_o(mp_cmd));
assign maint_start_o = ~maint_busy_i & ((mp_q & ~mr_wr_q) | (mc_wr & ~mp_q));
assign maint_op_o    = mp_q ? mp_cmd[1:0] : pwdata_i[1:0];
assign maint_all_o   = mp_q ? mp_cmd[2]   : pwdata_i[2];
assign maint_pend_o  = mp_q;
assign maint_addr_o  = maddr;
assign maint_size_o  = msize;

//=============================================================================
// 4)  COUNTERS
//=============================================================================

// (0x20-0x2C counters 0-3, 0x34 / 0x38 counters 4-5, 0x60 counter 6; CTRL.FREEZE holds them, a
// write still clears one)
wire [31:0] cnt [0:6];
genvar gc;
generate
for (gc = 0; gc < 7; gc = gc + 1) begin : g_cnt
    if (((gc == 3) && !IS_D) || ((gc == 4 || gc == 5) && (PFC_SEL == 0)) || ((gc == 6) && (WBC_SEL == 0))) begin : g_none
        assign cnt[gc] = 32'h0;
        wire   ev_unused = cnt_ev_i[gc];
    end else begin : g_c
        wire clr = wr_go & wr_any & (wa == ((gc < 4) ? (6'h08 + gc) : (gc < 6) ? (6'h09 + gc) : 6'h18));
        arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_cnt (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(clr | (cnt_ev_i[gc] & ~frz_q)),
                .d_i(clr ? 32'h0 : (cnt[gc] + 32'h1)), .q_o(cnt[gc]));
    end
end
endgenerate

//=============================================================================
// 5)  UNCACHED WINDOWS
//=============================================================================

wire [UC_WINDOWS*5+4:0] win_size;
genvar gn;
genvar gm;
generate
for (gn = 0; gn < UC_WINDOWS; gn = gn + 1) begin : g_win
    wire [31:0] base;
    wire  [4:0] size;
    wire        en;
    assign s_wbase[gn] = (wa == (6'h10 + 2*gn));
    assign s_wcfg[gn]  = (wa == (6'h11 + 2*gn));
    wire   w_base  = wr_go & s_wbase[gn];
    wire   w_cfg   = wr_go & s_wcfg[gn];
    wire [4:0] size_wd = (pwdata_i[12:8] < 5'd2) ? 5'd2 : pwdata_i[12:8];
    arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_base (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(w_base & wr_any), .d_i((pwdata_i & wr_lane) | (base & ~wr_lane)), .q_o(base));
    arv_ipdff #(.WIDTH(5),  .RST_VAL(5'd2), .ARST_EN(ASYNC_RST_EN)) u_size (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(w_cfg & pstrb_i[1]), .d_i(size_wd),     .q_o(size));
    arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_wen (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(w_cfg & pstrb_i[0]), .d_i(pwdata_i[0]), .q_o(en));
    assign win_base_o[gn*32 +: 32] = base;
    for (gm = 0; gm < 32; gm = gm + 1) begin : g_mask   // the low SIZE bits (2^SIZE - 1), one compare per bit
        assign win_mask_o[gn*32 + gm] = (size > gm);
    end
    assign win_en_o[gn]            = en;
    assign win_size[gn*5 +: 5]     = size;
end
endgenerate
assign s_wbase[UC_WINDOWS]             = 1'b0;
assign s_wcfg[UC_WINDOWS]              = 1'b0;
assign win_base_o[UC_WINDOWS*32 +: 32] = 32'h0;
assign win_mask_o[UC_WINDOWS*32 +: 32] = 32'h0;
assign win_en_o[UC_WINDOWS]            = 1'b0;
assign win_size[UC_WINDOWS*5 +: 5]     = 5'd0;

//=============================================================================
// 6)  READ MUX
//=============================================================================

reg  [31:0] rd;
integer     rn;
always @(*) begin
    rd = 32'h0;
    if (s_ctrl)   rd = rd | {24'h0, frz_q, hpm_sel, 1'b0, wb_mode_q, 1'b0, ctrl_en_o};
    if (s_status) rd = rd | {28'h0, late_q, maint_busy_i | mp_q, busy_i, wbuf_empty_i & (IS_D != 0)};
    if (s_err)    rd = rd | err_addr;
    if (s_md)     rd = rd | mdeleg;
    if (s_maddr)  rd = rd | maddr;
    if (s_msize)  rd = rd | msize;
    if (s_lock)   rd = rd | {{(32-WAYS){1'b0}}, lock_o};
    if (s_cacc)   rd = rd | cnt[0];
    if (s_cmiss)  rd = rd | cnt[1];
    if (s_cfill)  rd = rd | cnt[2];
    if (s_cwbs)   rd = rd | cnt[3];
    if (s_feat)   rd = rd | {24'h0, feat_o};
    if (s_cdpf)   rd = rd | cnt[4];
    if (s_cdpu)   rd = rd | cnt[5];
    if (s_cap)    rd = rd | CAP;
    if (s_cwb)    rd = rd | cnt[6];
    for (rn = 0; rn < UC_WINDOWS; rn = rn + 1) begin
        if (s_wbase[rn]) rd = rd | win_base_o[rn*32 +: 32];
        if (s_wcfg[rn])  rd = rd | {19'h0, win_size[rn*5 +: 5], 7'h0, win_en_o[rn]};
    end
end
assign prdata_o = rd & {32{rd_go}};

wire apb_unused = pprot_i[2] | pprot_i[1] | (|paddr_i[1:0]) | s_mcmd | s_cwbs | s_err | w_feat |
                  s_wbase[UC_WINDOWS] | s_wcfg[UC_WINDOWS] | (|win_size[UC_WINDOWS*5 +: 5]) | wbuf_empty_i;

endmodule
`default_nettype wire
