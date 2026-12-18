// wfi_clean (write-back builds, *Maintenance* in the doc; skipped otherwise): the D-cache cleans its
// dirty lines while the core sleeps in WFI (wfi_clean_i = the core's cache_data_wfi_clean_o), when
// FEAT.WC_EN is set.
//   A. CAP[20] set; FEAT.WC_EN reads 0 after reset; with it 0, a long sleep over dirty lines writes
//      nothing back
//   B. FEAT.WC_EN = 1, every line dirty, a sleep: the walk writes every dirty line back (no store word
//      left only in a line), MAINT_BUSY while it runs; the lines stay valid (loads of them hit, no
//      fill); a later INV_ALL has nothing to write back
//   C. a wake in the middle of the walk: it stops within a set (MAINT_BUSY falls), the lines it did not
//      reach stay dirty, traffic runs; a second sleep finishes the clean
//   D. a sleep with nothing dirty: no walk; FEAT.WC_EN cleared during a walk: it stops too
//   E. an INV_ALL written (debugger, core asleep) during the walk: both complete, memory exact
//   F. a MAINT_CMD flush written just after a wake, while the walk finishes its set: it waits and runs
//   G. a MAINT_CMD clean written during the sleep: the walk stops at a set boundary, the clean runs
integer    wc_k, wc_n, wc_t0, wc_w0, wc_f0, wc_h0;
reg [31:0] wc_v, wc_feat;
reg        wc_e;
localparam [7:0] WC_STAT = 8'h04, WC_FEAT = 8'h30, WC_CAP = 8'h3C;

task wc_dirty_all;                                  // every line of the cache dirty
    input integer base;
    begin
        for (wc_k = 0; wc_k < D_SETS * WAYS; wc_k = wc_k + 1) d_store(A(base + wc_k * LW), 3'd2, $random(tseed), HART_D);
        d_wait_idle;
    end
endtask

task wc_wait_walk;                                  // until MAINT_BUSY is 0
    begin
        wc_n = 0;
        apb_xfer(1, 1'b0, WC_STAT, 32'h0, wc_v, wc_e);
        while (wc_v[2] && (wc_n < 200000)) begin apb_xfer(1, 1'b0, WC_STAT, 32'h0, wc_v, wc_e); wc_n = wc_n + 1; end
        if (wc_v[2]) `TB_ERR(("ERROR wfi_clean: the walk never ended"))
    end
endtask

initial begin
    if (!WB_POSSIBLE) begin
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
`ifdef WP_WT_WB
        wb_want = 1'b1;
`endif
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        d_idle_pct = 0;
        // A.
        apb_rd_check(1, WC_CAP, 32'h0010_0000, 32'h0010_0000);
        apb_xfer(1, 1'b0, WC_FEAT, 32'h0, wc_feat, wc_e);
        if (wc_feat[3]) `TB_ERR(("ERROR wfi_clean: FEAT.WC_EN reads 1 after reset"))
        wc_dirty_all(16384);
        wc_w0 = n_wbl;
        d_wfi_clean = 1'b1;
        repeat (40 * LW) @(posedge hclk);
        apb_xfer(1, 1'b0, WC_STAT, 32'h0, wc_v, wc_e);
        if (wc_v[2] || (n_wbl != wc_w0)) `TB_ERR(("ERROR wfi_clean: a walk with FEAT.WC_EN = 0 (%0d lines written back)", n_wbl - wc_w0))
        d_wfi_clean = 1'b0;
        // B.
        apb_wr(1, WC_FEAT, wc_feat | 32'h8);
        apb_rd_check(1, WC_FEAT, wc_feat | 32'h8, 32'hFF);
        wc_w0 = n_wbl;
        @(posedge hclk); #1 d_wfi_clean = 1'b1;
        repeat (4) @(posedge hclk);
        apb_xfer(1, 1'b0, WC_STAT, 32'h0, wc_v, wc_e);
        if (!wc_v[2]) `TB_ERR(("ERROR wfi_clean: no walk while the core sleeps"))
        wc_wait_walk;
        if (cdirty_cnt != 0) `TB_ERR(("ERROR wfi_clean: %0d store words still only in lines after the clean", cdirty_cnt))
        if (n_wbl - wc_w0 < D_SETS * WAYS) `TB_ERR(("ERROR wfi_clean: %0d lines written back, %0d dirty", n_wbl - wc_w0, D_SETS * WAYS))
        d_wfi_clean = 1'b0;
        wc_f0 = n_fill[1];
        for (wc_k = 0; wc_k < D_SETS * WAYS; wc_k = wc_k + 1) d_load(A(16384 + wc_k * LW), 3'd2);
        d_wait_idle;
        if (n_fill[1] != wc_f0) `TB_ERR(("ERROR wfi_clean: %0d fills after the clean (the lines must stay valid)", n_fill[1] - wc_f0))
        wc_w0 = n_wbl;
        inv_all(1);
        wc_wait_walk;
        if (n_wbl != wc_w0) `TB_ERR(("ERROR wfi_clean: the INV_ALL after a clean wrote %0d lines back", n_wbl - wc_w0))
        // C.
        wc_dirty_all(20480);
        wc_w0 = n_wbl;
        @(posedge hclk); #1 d_wfi_clean = 1'b1;
        while (n_wbl - wc_w0 < 2) @(posedge hclk);
        #1 d_wfi_clean = 1'b0;
        wc_t0 = hcyc;
        wc_wait_walk;
        if (hcyc - wc_t0 > WAYS * (LW + 40) + 200) `TB_ERR(("ERROR wfi_clean: %0d cycles to stop after the wake", hcyc - wc_t0))
        if (cdirty_cnt == 0) `TB_ERR(("ERROR wfi_clean: every line clean after an early wake"))
        for (wc_k = 0; wc_k < 64; wc_k = wc_k + 1) d_store(A(28000 + wc_k * 3), 3'd2, $random(tseed), HART_D);
        for (wc_k = 0; wc_k < 64; wc_k = wc_k + 1) d_load(A(20480 + wc_k * 5), 3'd2);
        d_wait_idle;
        @(posedge hclk); #1 d_wfi_clean = 1'b1;
        repeat (4) @(posedge hclk);
        wc_wait_walk;
        if (cdirty_cnt != 0) `TB_ERR(("ERROR wfi_clean: %0d store words still only in lines after the second sleep", cdirty_cnt))
        // D. (still asleep, nothing dirty: no walk)
        repeat (40 * LW) @(posedge hclk);
        apb_xfer(1, 1'b0, WC_STAT, 32'h0, wc_v, wc_e);
        if (wc_v[2]) `TB_ERR(("ERROR wfi_clean: a walk with nothing dirty"))
        d_wfi_clean = 1'b0;
        wc_dirty_all(24576);
        @(posedge hclk); #1 d_wfi_clean = 1'b1;
        wc_w0 = n_wbl;
        while (n_wbl - wc_w0 < 2) @(posedge hclk);
        apb_wr(1, WC_FEAT, wc_feat);                // WC_EN off: the walk stops
        wc_wait_walk;
        if (cdirty_cnt == 0) `TB_ERR(("ERROR wfi_clean: every line clean after FEAT.WC_EN was cleared"))
        // E.
        apb_wr(1, WC_FEAT, wc_feat | 32'h8);
        wc_w0 = n_wbl;
        while (n_wbl - wc_w0 < 2) @(posedge hclk);
        inv_all(1);
        wc_wait_walk;
        d_wfi_clean = 1'b0;
        wc_wait_walk;
        if (cdirty_cnt != 0) `TB_ERR(("ERROR wfi_clean: %0d store words lost to the INV_ALL", cdirty_cnt))
        // F. a flush of the whole cache written just after the wake, while the walk finishes its set: it
        // waits for the walk, then runs (nothing dirty once MAINT_BUSY is low)
        wc_dirty_all(16384);
        wc_w0 = n_wbl;
        @(posedge hclk); #1 d_wfi_clean = 1'b1;
        while (n_wbl - wc_w0 < 1) @(posedge hclk);
        #1 d_wfi_clean = 1'b0;
        apb_wr(1, 8'h18, 32'h7);
        wc_wait_walk;
        if (cdirty_cnt != 0) `TB_ERR(("ERROR wfi_clean: a flush written after the wake left %0d store words only in lines", cdirty_cnt))
        // G. a clean of the whole cache written while the core sleeps (another manager): the walk stops at a
        // set boundary, the clean runs
        wc_dirty_all(20480);
        wc_w0 = n_wbl;
        @(posedge hclk); #1 d_wfi_clean = 1'b1;
        while (n_wbl - wc_w0 < 1) @(posedge hclk);
        apb_wr(1, 8'h18, 32'h6);
        wc_wait_walk;
        if (cdirty_cnt != 0) `TB_ERR(("ERROR wfi_clean: a clean written during the sleep left %0d store words only in lines", cdirty_cnt))
        #1 d_wfi_clean = 1'b0;
        apb_wr(1, WC_FEAT, wc_feat);
        wait_wbuf_empty;
        d_idle_pct = 20;
        stimulus_done = 1'b1;
    end
end
