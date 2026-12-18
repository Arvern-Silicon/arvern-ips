// microtag (HIT_MODE "REG" with micro-tags; skipped otherwise): I-side micro-tags (spec 4.2).
// A line that hits in the tag RAM (one wait state) enters a micro-tag; later
// fetches of a line held by a micro-tag hit with no wait state (counted inside
// the cache: transfers completed in their first data-phase cycle by a micro-tag).
// Up to MICROTAG_N lines are held, replaced round-robin. FENCE.I invalidate,
// INV_ALL, a snoop and a line replacement each clear every micro-tag: the next
// fetch of each line takes the wait state again. Then random traffic, and groups of resident
// lines at random addresses over the region filling every micro-tag.
integer mt_k, mt_p, mt_n0, mt_l, mt_j;
integer mt_hits;
initial mt_hits = 0;
`ifdef HIT_MICROTAG
always @(posedge hclk)
    if ((u_icache.u_core.dph_done === 1'b1) && (u_icache.u_core.st_idle === 1'b1) && (u_icache.u_core.mt_hit_q === 1'b1))
        mt_hits = mt_hits + 1;
`endif

task mt_pass;                                       // every word of lines 0 .. n-1 (3 lines apart:
    input integer n;                                // distinct sets, never the next line)
    integer       l, k;
    begin
        for (l = 0; l < n; l = l + 1)
            for (k = 0; k < LW; k = k + 1) i_fetch(A(l * 3 * LW + k));
        i_wait_idle;
        // streaming: idle cycles let the last line leave the fill buffer (it is
        // written into the RAM only in cycles without a read)
        if (`FS_ON != 0) repeat (2*LW + 4) @(posedge hclk);
    end
endtask

task mt_expect;
    input integer exp;
    input integer ph;
    begin
        repeat (4) @(posedge hclk);
        if (mt_hits - mt_n0 != exp)
            `TB_ERR(("ERROR microtag phase %0d: %0d micro-tag hits, expected %0d", ph, mt_hits - mt_n0, exp))
        mt_n0 = mt_hits;
    end
endtask

initial begin
`ifndef HIT_MICROTAG
    test_skipped  = 1'b1;
    stimulus_done = 1'b1;
`else
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0;
    mt_l = (`MICROTAG_N < 4) ? `MICROTAG_N : 4;      // lines held at once
    mt_n0 = mt_hits;
    // 1: fills (each line's later words hit in the tag RAM and enter a micro-tag;
    // streaming: they are read from the fill buffer, a second pass enters them)
    mt_pass(mt_l);
    if (`FS_ON != 0) mt_pass(mt_l);
    mt_n0 = mt_hits;
    // 2: every fetch now hits a micro-tag
    mt_pass(mt_l);
    mt_expect(mt_l * LW, 2);
    // 3: FENCE.I invalidate clears them (and the lines): fills again, then hits
    fence_i;
    mt_pass(mt_l);
    if (`FS_ON != 0) mt_pass(mt_l);
    mt_n0 = mt_hits;
    mt_pass(mt_l);
    mt_expect(mt_l * LW, 3);
    // 4: INV_ALL
    inv_all(0);
    mt_pass(mt_l);
    if (`FS_ON != 0) mt_pass(mt_l);
    mt_n0 = mt_hits;
    mt_pass(mt_l);
    mt_expect(mt_l * LW, 4);
    // 5: a snoop (SBA store) of another line clears every micro-tag: the first
    // fetch of each line takes the tag RAM again, its other words hit (the snoop
    // invalidates its whole set: set 2, which none of lines 0, 3, 6, 9 uses)
    d_store(A((I_SETS + 2) * LW), 3'd2, 32'h1357_9bdf, SBA);
    d_wait_idle; wait_wbuf_empty; repeat (10) @(posedge hclk);
    mt_n0 = mt_hits;
    mt_pass(mt_l);
    mt_expect(mt_l * (LW - 1), 5);
    // 6: more lines than micro-tags: round-robin, the earlier ones replaced
    mt_pass(`MICROTAG_N + 1);
    if (`FS_ON != 0) mt_pass(`MICROTAG_N + 1);
    mt_n0 = mt_hits;
    mt_pass(1);                                     // line 0 was replaced (round-robin)
    mt_expect(LW - 1, 6);
    // 7: random traffic, FENCE.I and snoops in between
    for (mt_k = 0; mt_k < 6; mt_k = mt_k + 1) begin
        fork
            i_rand(200, 0, 4096, 10, 5, 10);
            d_rand(100, 4096, 8192, 40, 10, 5);
        join
        i_wait_idle; d_wait_idle;
        if (mt_k % 2) fence_i;
    end
    if (mt_hits < 100) `TB_ERR(("ERROR microtag: only %0d micro-tag hits", mt_hits))
    // 8: groups of resident lines at random addresses over the region, every micro-tag filled from
    // each group (no replacement between the line's accesses), each line fetched again from it
    mt_n0 = mt_hits;
    for (mt_k = 0; mt_k < 24; mt_k = mt_k + 1) begin
        mt_p = (`MICROTAG_N < I_SETS * WAYS) ? `MICROTAG_N : I_SETS * WAYS;
        mt_l = ($random(tseed) & 32'h7fff_ffff) % (NL / (I_SETS * WAYS));
        for (mt_j = 0; mt_j < mt_p; mt_j = mt_j + 1) i_fetch(A(((((mt_l + 7 * mt_j + mt_j / I_SETS) % (NL / I_SETS)) * I_SETS) + (mt_j % I_SETS)) * LW));
        i_wait_idle; repeat (3 * LW) @(posedge hclk);
        for (mt_j = 0; mt_j < 2 * mt_p; mt_j = mt_j + 1) i_fetch(A(((((mt_l + 7 * (mt_j % mt_p) + (mt_j % mt_p) / I_SETS) % (NL / I_SETS)) * I_SETS) + ((mt_j % mt_p) % I_SETS)) * LW));
        i_wait_idle;
    end
    if (mt_hits == mt_n0) `TB_ERR(("ERROR microtag: no micro-tag hit over the address groups"))
    stimulus_done = 1'b1;
`endif
end
