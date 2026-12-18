// d_microtag (the D-cache HIT_MODE "REG" with micro-tags; skipped otherwise): D-side micro-tags.
//   A. lines loaded twice (the second a registered hit): later loads hit with
//      no wait state
//   B. stores to lines held in micro-tags (byte, half, word), loads after them
//   C. a store to a resident line held in no micro-tag, then loads of it (the
//      store is judged from the tag compare, the cache keeps its data)
//   D. a line in a micro-tag evicted by fills of its set, then loaded: a miss
//   E. INV_ALL and a range invalidate with lines in micro-tags: misses after
//   F. (D_PREFETCH) a line in a micro-tag, then a miss whose next line shares its
//      set, at every cycle offset; then the same with the line in no micro-tag:
//      the prefetch may evict it while its tags are compared
//   G. groups of resident lines at random addresses over the region: every micro-tag
//      filled from each group, the lines loaded again with zero wait states
// The bench checks every data word and the residency of every access.
integer dm_k, dm_j, dm_l, dm_h0, dm_f0;
integer dm_mth;                                     // loads completed by a micro-tag hit (counted in the cache)
initial dm_mth = 0;
`ifdef D_HIT_MT
always @(posedge hclk)
    if ((u_dcache.u_core.dph_done === 1'b1) && (u_dcache.u_core.st_idle === 1'b1) && (u_dcache.u_core.mt_hit_q === 1'b1))
        dm_mth = dm_mth + 1;
`endif
localparam [7:0] DM_MADDR = 8'h10, DM_MSIZE = 8'h14, DM_MCMD = 8'h18;

task dm_twice;                                      // load line l twice, the second time after its fill
    input integer l;
    begin
        d_load(A(l * LW), 3'd2);
        d_wait_idle; repeat (3 * LW) @(posedge hclk);
        d_load(A(l * LW + 1), 3'd2);
        d_wait_idle;
    end
endtask

initial begin
`ifndef D_HIT_MT
    test_skipped  = 1'b1;
    stimulus_done = 1'b1;
`else
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    d_idle_pct = 0;
    // A.
    for (dm_k = 0; dm_k < 4; dm_k = dm_k + 1) dm_twice(300 + dm_k);
    dm_h0 = n_d_hit0;
    for (dm_j = 0; dm_j < 4; dm_j = dm_j + 1)
        for (dm_k = 0; dm_k < 4; dm_k = dm_k + 1) d_load(A((300 + dm_k) * LW + dm_j), 3'd2);
    d_wait_idle;
    if (n_d_hit0 - dm_h0 < 12) `TB_ERR(("ERROR d_microtag: %0d zero-wait hits of 16 loads of 4 micro-tagged lines", n_d_hit0 - dm_h0))
    // B.
    for (dm_k = 0; dm_k < 12; dm_k = dm_k + 1) begin
        d_store(A((300 + (dm_k % 4)) * LW + (dm_k % LW)), (dm_k % 3 == 0) ? 3'd2 : ((dm_k % 3 == 1) ? 3'd1 : 3'd0), $random(tseed), HART_D);
        d_load(A((300 + (dm_k % 4)) * LW + (dm_k % LW)), 3'd2);
    end
    d_wait_idle;
    // C. (more lines than micro-tags: the stores land on lines in none)
    for (dm_k = 0; dm_k < 2 * `D_MICROTAG_N + 4; dm_k = dm_k + 1) dm_twice(400 + dm_k);
    for (dm_k = 0; dm_k < 2 * `D_MICROTAG_N + 4; dm_k = dm_k + 1) begin
        d_store(A((400 + dm_k) * LW + 2), 3'd2, $random(tseed), HART_D);
        d_load(A((400 + dm_k) * LW + 2), 3'd2);
        d_load(A((400 + dm_k) * LW + 3), 3'd2);
    end
    d_wait_idle;
    // D.
    for (dm_k = 0; dm_k < 4; dm_k = dm_k + 1) begin
        dm_l = 600 + dm_k;
        dm_twice(dm_l);
        for (dm_j = 1; dm_j <= WAYS; dm_j = dm_j + 1) d_load(A((dm_l + dm_j * D_SETS) * LW), 3'd2);
        d_wait_idle; repeat (3 * LW) @(posedge hclk);
        for (dm_j = 0; dm_j < LW; dm_j = dm_j + 1) d_load(A(dm_l * LW + dm_j), 3'd2);
        d_wait_idle;
    end
    // E.
    for (dm_k = 0; dm_k < 4; dm_k = dm_k + 1) dm_twice(700 + dm_k);
    inv_all(1);
    for (dm_k = 0; dm_k < 4; dm_k = dm_k + 1) d_load(A((700 + dm_k) * LW), 3'd2);
    d_wait_idle;
    for (dm_k = 0; dm_k < 4; dm_k = dm_k + 1) dm_twice(720 + dm_k);
    apb_wr(1, DM_MADDR, A(720 * LW)); apb_wr(1, DM_MSIZE, 4 * LW * 4); apb_wr(1, DM_MCMD, 32'h1);
    repeat (40) @(posedge hclk);
    for (dm_k = 0; dm_k < 4; dm_k = dm_k + 1) d_load(A((720 + dm_k) * LW + 1), 3'd2);
    d_wait_idle;
    // F.
    if (`D_PREFETCH != 0) begin
        for (dm_k = 0; dm_k < 3 * LW + 24; dm_k = dm_k + 1) begin
            dm_l = 1800 + 2 * D_SETS * (dm_k % 16) + 1;
            dm_twice(dm_l + 1 + D_SETS);
            d_load(A(dm_l * LW), 3'd2);
            d_wait_idle;
            repeat (dm_k) @(posedge hclk);
            for (dm_j = 0; dm_j < 2 * LW; dm_j = dm_j + 1) d_load(A((dm_l + 1 + D_SETS) * LW + (dm_j % LW)), 3'd2);
            d_wait_idle;
            repeat (40) @(posedge hclk);
        end
        // (the line filled once: in no micro-tag, its next load a tag compare the prefetch may race)
        for (dm_k = 0; dm_k < 3 * LW + 24; dm_k = dm_k + 1) begin
            dm_l = 1800 + 2 * D_SETS * (dm_k % 16) + 1;
            d_load(A((dm_l + 1 + D_SETS) * LW), 3'd2);
            d_wait_idle; repeat (3 * LW) @(posedge hclk);
            d_load(A(dm_l * LW), 3'd2);
            d_wait_idle;
            repeat (dm_k) @(posedge hclk);
            for (dm_j = 0; dm_j < 2 * LW; dm_j = dm_j + 1) d_load(A((dm_l + 1 + D_SETS) * LW + (dm_j % LW)), 3'd2);
            d_wait_idle;
            repeat (40) @(posedge hclk);
        end
    end
    // G. groups of resident lines at random addresses over the region, every micro-tag filled from each
    // group, each line loaded again from it
    // (write-back builds: the walks of E may still run, each set they step clears the micro-tags)
    begin : g_wait_walk
        reg [31:0] v; reg e; integer n;
        n = 0; apb_xfer(1, 1'b0, 8'h04, 32'h0, v, e);
        while (v[2] && (n < 200000)) begin apb_xfer(1, 1'b0, 8'h04, 32'h0, v, e); n = n + 1; end
    end
    dm_h0 = dm_mth;
    for (dm_k = 0; dm_k < 24; dm_k = dm_k + 1) begin
        dm_j = (`D_MICROTAG_N < D_SETS * WAYS) ? `D_MICROTAG_N : D_SETS * WAYS;
        dm_l = ($random(tseed) & 32'h7fff_ffff) % (NL / (D_SETS * WAYS));
        for (dm_f0 = 0; dm_f0 < dm_j; dm_f0 = dm_f0 + 1) d_load(A(((((dm_l + 7 * dm_f0 + dm_f0 / D_SETS) % (NL / D_SETS)) * D_SETS) + (dm_f0 % D_SETS)) * LW), 3'd2);
        d_wait_idle; repeat (3 * LW) @(posedge hclk);
        for (dm_f0 = 0; dm_f0 < 2 * dm_j; dm_f0 = dm_f0 + 1) d_load(A(((((dm_l + 7 * (dm_f0 % dm_j) + (dm_f0 % dm_j) / D_SETS) % (NL / D_SETS)) * D_SETS) + ((dm_f0 % dm_j) % D_SETS)) * LW), 3'd2);
        d_wait_idle;
    end
    if (dm_mth - dm_h0 < 12 * dm_j) `TB_ERR(("ERROR d_microtag: %0d micro-tag hits over the address groups (24 x %0d loads of micro-tagged lines; a prefetch may evict one)", dm_mth - dm_h0, dm_j))
    d_idle_pct = 20;
    stimulus_done = 1'b1;
`endif
end
