// regs_cap (the register block, *Registers* in the doc): CAP, CTRL.FREEZE and CNT_WB.
//   A. CAP on each side: the build, as the bench's own defines describe it
//   B. FREEZE: the event counters hold while it is set (traffic in between),
//      a write still clears one; after it is cleared they count again
//   C. write-back builds: CNT_WB against the bench's count of line write-backs
//      over write-back traffic, and hpm_event_o with HPM_SEL = 7 one pulse per
//      line; other builds: CNT_WB reads 0
//   D. write-back builds: store hits on resident lines with the write buffer
//      empty wait for no buffer: CNT_WBUF_STALL stays 0 (whatever HIT_MODE);
//      write-through builds with the SDRAM at the bus clock (CLK_RATIO 1, the
//      back end slow enough for single stores to fill the buffer): a burst counts
localparam [7:0] RC_CTRL = 8'h00, RC_CACC = 8'h20, RC_CWBS = 8'h2C, RC_CAP = 8'h3C, RC_CWB = 8'h60;
integer    rc_k, rc_a0, rc_a1, rc_w0, rc_h0;
`ifdef BACKEND_NATIVE
localparam RC_SLOW_BE = 0;
`else
localparam RC_SLOW_BE = 1;
`endif
reg [31:0] rc_v, rc_c;
reg        rc_e;

function [31:0] cap_exp;                            // CAP as the defines describe the build
    input side;
    integer w, l, sz, hm, mn, wp, uw, pf, py, al;
    begin
        w  = (WAYS == 4) ? 2 : (WAYS == 2) ? 1 : 0;
        l  = (LW == 16) ? 2 : (LW == 8) ? 1 : 0;
        sz = side ? $clog2(`D_SIZE_KB) : $clog2(`I_SIZE_KB);
        al = (UCB >= 0) ? 1 : 0;
        if (!side) begin
`ifdef HIT_REG_I
            hm = 2; mn = 0;
`elsif HIT_MICROTAG
            hm = 1; mn = $clog2(`MICROTAG_N) - 2;
`else
            hm = 0; mn = 0;
`endif
            pf = (`PREFETCH != 0); wp = 0; uw = 0; py = 0;
        end else begin
`ifdef D_HIT_MT
            hm = 1; mn = $clog2(`D_MICROTAG_N) - 2;
`else
            hm = (D_HIT_MAXW != 0) ? 2 : 0; mn = 0;
`endif
`ifdef WP_WT_WB
            wp = 2;
`else
            wp = 0;
`endif
            uw = `UC_WINDOWS; pf = (`D_PREFETCH != 0); py = (D_HIT_MAXW == 0);
        end
        cap_exp = (((side != 0) && (wp != 0)) ? 32'h0010_0000 : 32'h0) | (al << 19) | (py << 18) | (pf << 17) | (uw << 14) | (wp << 12) | (mn << 10) | (hm << 8) |
                  (sz << 5) | (l << 3) | (w << 1) | (side ? 1 : 0);
    end
endfunction

initial begin
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    // A.
    apb_rd_check(0, RC_CAP, cap_exp(1'b0), 32'hFFFF_FFFF);
    apb_rd_check(1, RC_CAP, cap_exp(1'b1), 32'hFFFF_FFFF);
    apb_wr(0, RC_CAP, 32'hFFFF_FFFF); apb_wr(1, RC_CAP, 32'hFFFF_FFFF);   // read-only
    apb_rd_check(0, RC_CAP, cap_exp(1'b0), 32'hFFFF_FFFF);
    apb_rd_check(1, RC_CAP, cap_exp(1'b1), 32'hFFFF_FFFF);
    // B.
    apb_wr(1, RC_CACC, 32'h0);
    apb_wr(1, RC_CTRL, 32'h0000_0081);              // EN, FREEZE
    for (rc_k = 0; rc_k < 64; rc_k = rc_k + 1) d_load(A(4096 + rc_k), 3'd2);
    d_wait_idle;
    apb_xfer(1, 1'b0, RC_CACC, 32'h0, rc_v, rc_e);
    if (rc_v != 32'h0) `TB_ERR(("ERROR regs_cap: CNT_ACC counted %0d with FREEZE set", rc_v))
    apb_wr(1, RC_CTRL, 32'h0000_0001);              // EN
    rc_a0 = n_d_ld;
    for (rc_k = 0; rc_k < 64; rc_k = rc_k + 1) d_load(A(8192 + rc_k), 3'd2);
    d_wait_idle;
    repeat (4) @(posedge hclk);
    apb_xfer(1, 1'b0, RC_CACC, 32'h0, rc_v, rc_e);
    if (rc_v != n_d_ld - rc_a0) `TB_ERR(("ERROR regs_cap: CNT_ACC %0d after FREEZE cleared, %0d loads", rc_v, n_d_ld - rc_a0))
    // C.
    apb_wr(1, RC_CWB, 32'h0);
    rc_w0 = n_wbl;
`ifdef WP_WT_WB
    wb_want = 1'b1; cache_en(1, 1'b1);
`endif
    apb_wr(1, RC_CTRL, {24'h0, 1'b0, 3'd7, 1'b0, wb_want, 1'b0, 1'b1});   // HPM_SEL = 7
    rc_h0 = n_hpm[1];
    // stores to many lines, then loads that evict them (dirty victims)
    for (rc_k = 0; rc_k < 4 * D_SETS * WAYS; rc_k = rc_k + 1) d_store(A(16384 + rc_k * LW), 3'd2, $random(tseed), HART_D);
    for (rc_k = 0; rc_k < 4 * D_SETS * WAYS; rc_k = rc_k + 1) d_load(A(65536 + rc_k * LW), 3'd2);
    d_wait_idle; wait_wbuf_empty;
    repeat (20) @(posedge hclk);
    apb_xfer(1, 1'b0, RC_CWB, 32'h0, rc_v, rc_e);
    if (WB_POSSIBLE) begin
        if (rc_v != n_wbl - rc_w0) `TB_ERR(("ERROR regs_cap: CNT_WB %0d, %0d line write-backs", rc_v, n_wbl - rc_w0))
        if (n_wbl == rc_w0) `TB_ERR(("ERROR regs_cap: no line written back"))
        if (n_hpm[1] - rc_h0 != n_wbl - rc_w0) `TB_ERR(("ERROR regs_cap: %0d HPM pulses (HPM_SEL = 7) for %0d write-backs", n_hpm[1] - rc_h0, n_wbl - rc_w0))
    end else if (rc_v != 32'h0) `TB_ERR(("ERROR regs_cap: CNT_WB reads %0d without write-back", rc_v))
    // D.
    if (WB_POSSIBLE) begin
        for (rc_k = 0; rc_k < 16; rc_k = rc_k + 1) d_load(A(131072 + rc_k * LW), 3'd2);
        d_wait_idle; wait_wbuf_empty;
        repeat (8) @(posedge hclk);
        apb_wr(1, RC_CWBS, 32'h0);
        for (rc_k = 0; rc_k < 16; rc_k = rc_k + 1) d_store(A(131072 + rc_k * LW), 3'd2, $random(tseed), HART_D);
        d_wait_idle;
        repeat (4) @(posedge hclk);
        apb_xfer(1, 1'b0, RC_CWBS, 32'h0, rc_v, rc_e);
        if (rc_v != 32'h0) `TB_ERR(("ERROR regs_cap: CNT_WBUF_STALL %0d after 16 store hits in a write-back build", rc_v))
    end else if (RC_SLOW_BE && (R == 1)) begin
        d_wait_idle; wait_wbuf_empty;
        apb_wr(1, RC_CWBS, 32'h0);
        for (rc_k = 0; rc_k < 32; rc_k = rc_k + 1) d_store(A(131072 + rc_k * LW), 3'd2, $random(tseed), HART_D);
        d_wait_idle; wait_wbuf_empty;
        apb_xfer(1, 1'b0, RC_CWBS, 32'h0, rc_v, rc_e);
        if (rc_v == 32'h0) `TB_ERR(("ERROR regs_cap: CNT_WBUF_STALL did not count over a burst of 32 stores (write-through)"))
    end
    stimulus_done = 1'b1;
end
