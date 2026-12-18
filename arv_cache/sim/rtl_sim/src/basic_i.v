// basic_i: the I-cache alone. Reset state of CTRL / STATUS; with EN = 0
// every fetch is a single-word read; with EN = 1: a critical-word-first fill
// (the wrapping request starts at the fetched word), hits with no wait state,
// a sequential code walk, same-set conflicts (direct-mapped eviction), fetches
// with another manager tag, idle cycles with HSEL on the cache, and fetches
// interleaved with the other subordinate (HREADY low while the cache sees an
// address phase). Disabled again at the end: single-word reads, data exact.
// Every fetch is checked against the shadow memory (no D-side store here),
// every hit / miss against the residency model.
integer bi_k, bi_j, bi_n0;
initial begin
    wait_ready;
    apb_rd_check(0, R_CTRL,   32'h0, 32'hffff_ffff);
    apb_rd_check(0, R_STATUS, 32'h0, 32'hffff_ffff);    // I side: no WBUF_EMPTY / LATE_ERR fields, nothing busy

    // disabled: single-word reads only
    i_idle_pct = 0;
    for (bi_k = 0; bi_k < 16; bi_k = bi_k + 1) i_fetch(A(bi_k));
    i_wait_idle;
    if ((n_single[0] < 16) || (n_fill[0] != 0))
        `TB_ERR(("ERROR basic_i: disabled cache made %0d single reads and %0d fills for 16 fetches", n_single[0], n_fill[0]))

    cache_en(0, 1'b1);
    apb_rd_check(0, R_CTRL, 32'h1, 32'hffff_ffff);

    // critical word first: word 5 of line 4, then the whole line (hits)
    i_fetch(A(4*LW + 5));
    for (bi_k = 0; bi_k < LW; bi_k = bi_k + 1) i_fetch(A(4*LW + bi_k));
    i_wait_idle;
    for (bi_k = LW - 1; bi_k >= 0; bi_k = bi_k - 1) i_fetch(A(4*LW + bi_k));
    i_wait_idle;

    // sequential code walk over 64 lines, twice
    for (bi_j = 0; bi_j < 2; bi_j = bi_j + 1)
        for (bi_k = 0; bi_k < 64*LW; bi_k = bi_k + 1) i_fetch(A(1024 + bi_k));
    i_wait_idle;

    // four lines of one set, round robin: each one evicts the previous (direct-mapped)
    for (bi_j = 0; bi_j < 3; bi_j = bi_j + 1)
        for (bi_k = 0; bi_k < 4; bi_k = bi_k + 1) i_fetch(A(64 + bi_k * I_SETS * LW + bi_j));
    i_wait_idle;

    // another manager tag on the instruction port
    for (bi_k = 0; bi_k < 2*LW; bi_k = bi_k + 1) i_push_x(A(3000 + bi_k), 4'h2, -1, 1'b0, 32'h0, 1, 0);
    i_wait_idle;

    // random: idle cycles (HSEL on the cache or not), the other subordinate
    i_idle_pct = 30;
    i_rand(800, 0, 4096, 0, 5, 15);
    i_wait_idle;
    i_idle_pct = 0;
    i_rand(800, 0, 4096, 0, 0, 25);
    i_wait_idle;
    // (streaming: reads of a line being filled are served from the buffer, not hits)
    if ((n_i_hit + n_stream[0] < 100) || (n_fill[0] < 20) || (i_n_dmy < 50))
        `TB_ERR(("ERROR basic_i: too little exercised (%0d hits, %0d from the fill buffer, %0d fills, %0d other-subordinate transfers)", n_i_hit, n_stream[0], n_fill[0], i_n_dmy))

    // disabled again: single-word reads, even for resident lines
    cache_en(0, 1'b0);
    bi_n0 = n_single[0];
    for (bi_k = 0; bi_k < 16; bi_k = bi_k + 1) i_fetch(A(1024 + bi_k));
    i_wait_idle;
    if (n_single[0] != bi_n0 + 16)
        `TB_ERR(("ERROR basic_i: disabled cache made %0d single reads for 16 fetches", n_single[0] - bi_n0))
    stimulus_done = 1'b1;
end
