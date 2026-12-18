// enable_disable: CTRL.EN and CTRL.INV_ALL on both caches. Reset: disabled,
// traffic makes single-word reads only and nothing allocates. Enabled: fills.
// CTRL read-back after writing all ones (unimplemented fields read 0,
// INV_ALL self-clears, every line invalid after it). Disabled with lines
// resident: every read goes to memory (an uncached access never hits).
// Stores while disabled reach memory; re-enabled together with INV_ALL the
// stale lines are gone. INV_ALL after a back-door change of memory: the next
// reads see the new values. EN toggled between bursts.
// The managers are idle around every EN change (whether a change during a
// transfer is defined is not specified).
integer ed_k, ed_r, ed_n0, ed_n1;
reg  [31:0] ed_x;
initial begin
    wait_ready;
    apb_rd_check(0, R_CTRL, 32'h0, 32'hffff_ffff);
    apb_rd_check(1, R_CTRL, 32'h0, 32'hffff_ffff);

    // disabled
    fork
        i_rand(300, 0, 2048, 0, 0, 0);
        d_rand(300, 8192, 2048, 40, 0, 0);
    join
    i_wait_idle; d_wait_idle;
    if ((n_fill[0] != 0) || (n_fill[1] != 0))
        `TB_ERR(("ERROR enable_disable: disabled caches issued %0d / %0d line fills", n_fill[0], n_fill[1]))

    // enabled
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    fork
        i_rand(400, 0, 1024, 0, 0, 0);
        d_rand(400, 8192, 1024, 30, 0, 0);
    join
    i_wait_idle; d_wait_idle;
    fence_w;

    // CTRL read-back: EN, INV_ALL reads 0, WB only with WT_WB, FREEZE,
    // HPM_SEL [6:4] holds what was written
    apb_wr(0, R_CTRL, 32'hffff_ffff);
    apb_rd_check(0, R_CTRL, 32'hF1, 32'hffff_ffff);
    apb_wr(1, R_CTRL, 32'hffff_ffff);
`ifdef WP_WT_WB
    apb_rd_check(1, R_CTRL, 32'hF5, 32'hffff_ffff);
`else
    apb_rd_check(1, R_CTRL, 32'hF1, 32'hffff_ffff);
`endif
    apb_wr(0, R_CTRL, 32'h1);
    apb_wr(1, R_CTRL, 32'h1);
    // every line invalid after the INV_ALL: first accesses miss (residency model)
    fork
        i_rand(200, 0, 1024, 0, 0, 0);
        d_rand(200, 8192, 1024, 0, 0, 0);
    join
    i_wait_idle; d_wait_idle;

    // disabled with lines resident: every read is a single-word memory read
    cache_en(0, 1'b0); cache_en(1, 1'b0);
    ed_n0 = n_single[0]; ed_n1 = n_single[1];
    for (ed_k = 0; ed_k < 32; ed_k = ed_k + 1) begin
        i_fetch(A(ed_k));
        d_load(A(8192 + ed_k), 3'd2);
    end
    i_wait_idle; d_wait_idle;
    if ((n_single[0] != ed_n0 + 32) || (n_single[1] != ed_n1 + 32))
        `TB_ERR(("ERROR enable_disable: disabled caches made %0d / %0d single reads for 32 reads each", n_single[0] - ed_n0, n_single[1] - ed_n1))
    // stores while disabled: buffered, in memory after FENCE, uncached loads see them
    for (ed_k = 0; ed_k < 16; ed_k = ed_k + 1) begin
        d_store(A(8192 + ed_k), 3'd2, 32'hd15a_0000 + ed_k, HART_D);
        d_load_exp(A(8192 + ed_k), 3'd2, 32'hd15a_0000 + ed_k);
    end
    fence_w;
    // re-enabled together with INV_ALL: exact
    apb_wr(1, R_CTRL, 32'h3);
    apb_wr(0, R_CTRL, 32'h3);
    for (ed_k = 0; ed_k < 16; ed_k = ed_k + 1) d_load_exp(A(8192 + ed_k), 3'd2, 32'hd15a_0000 + ed_k);
    d_wait_idle;

    // INV_ALL after a back-door change of memory
    for (ed_k = 0; ed_k < 256; ed_k = ed_k + 1) begin
        i_fetch(A(ed_k));
        d_load(A(8192 + ed_k), 3'd2);
    end
    i_wait_idle; d_wait_idle;
    fence_w;
    for (ed_k = 0; ed_k < 256; ed_k = ed_k + 7) begin
        poke(ed_k, ~pat(ed_k));
        poke(8192 + ed_k, 32'h0d0e_0000 + ed_k);
    end
    inv_all(0); inv_all(1);
    for (ed_k = 0; ed_k < 256; ed_k = ed_k + 7) begin
        i_fetch_exp(A(ed_k), ~pat(ed_k));
        d_load_exp(A(8192 + ed_k), 3'd2, 32'h0d0e_0000 + ed_k);
    end
    i_wait_idle; d_wait_idle;

    // EN toggled between bursts
    for (ed_r = 0; ed_r < 8; ed_r = ed_r + 1) begin
        ed_x = $random(tseed);
        cache_en(0, ed_x[0]);
        cache_en(1, ed_x[1]);
        if (ed_x[1] && ed_x[2]) inv_all(1);         // stores while disabled may have left resident lines stale
        fork
            i_rand(100, 0, 2048, 10, 0, 5);
            d_rand(100, 8192, 2048, 40, 0, 5);
        join
        i_wait_idle; d_wait_idle;
    end
    fence_w;
    if (n_invall < 6) `TB_ERR(("ERROR enable_disable: only %0d INV_ALL seen", n_invall))
    stimulus_done = 1'b1;
end
