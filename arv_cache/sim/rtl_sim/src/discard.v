// discard: the discard notice (spec_arv_cache 5.4, spec_core_cache_signals 3).
// The notice rises only in an I data phase and stays high until it ends; the
// cache must then complete the transfer at once (DISCARD_MAX_LAT), OKAY, issue
// no fill if none was requested (a request rising with or after the notice is
// an error), drop the remaining words of a fill in flight (the line stays
// invalid: the next fetch of it misses), and issue no new read before the
// dropped request's last word. Directed cases: a miss discarded in its first
// cycle; discards once the fill request is accepted and after its first word,
// each followed at once by a fetch of the same line; a discard on a hit; the
// notice during another manager tag's transfer and during a data phase of the
// other subordinate (both ignored: data checked, the fill completes and the
// line is then resident); discards at cycles 1..12 of the data phase; random
// traffic with 40 % discards; discarded single-word reads of a disabled cache.
integer dc_k, dc_n0;
reg     dc_pf;
initial begin
    wait_ready;
    cache_en(0, 1'b1);
    i_idle_pct = 0;

    // a miss discarded in its first cycle, then the same word
    for (dc_k = 0; dc_k < 8; dc_k = dc_k + 1) begin
        i_push_x(A((40 + dc_k) * LW + 2), FETCH, 0, 1'b0, 32'h0, 0, 0);
        i_fetch(A((40 + dc_k) * LW + 2));
    end
    i_wait_idle;

    // fill in flight: discarded once the request is accepted / after its first word
    // (PREFETCH: PF_EN off here, so each fill is a demand fill, not a prefetch,
    // which no transfer owns)
    dc_pf = pf_want; if (PF_I) i_pf_set(1'b0);
    dc_n0 = n_drop;
    for (dc_k = 0; dc_k < 8; dc_k = dc_k + 1) begin
        i_push_x(A((60 + dc_k) * LW + (dc_k % LW)), FETCH, -3, 1'b0, 32'h0, 0, 0);
        i_fetch(A((60 + dc_k) * LW));
    end
    for (dc_k = 0; dc_k < 8; dc_k = dc_k + 1) begin
        i_push_x(A((80 + dc_k) * LW + 1), FETCH, -2, 1'b0, 32'h0, 0, 0);
        i_fetch(A((80 + dc_k) * LW + 1));
    end
    i_wait_idle;
    if (PF_I) i_pf_set(dc_pf);
    if (n_drop == dc_n0) `TB_ERR(("ERROR discard: no fill in flight was dropped by a discard"))

    // a discard on a hit
    for (dc_k = 0; dc_k < LW; dc_k = dc_k + 1) i_fetch(A(100 * LW + dc_k));
    i_wait_idle;
    for (dc_k = 0; dc_k < LW; dc_k = dc_k + 1) i_push_x(A(100 * LW + dc_k), FETCH, 0, 1'b0, 32'h0, 0, 0);
    i_wait_idle;

    // the notice during another manager tag's transfer: ignored
    for (dc_k = 0; dc_k < 8; dc_k = dc_k + 1) begin
        i_push_x(A((120 + dc_k) * LW + 3), 4'h2, dc_k % 3, 1'b0, 32'h0, 1, 0);
        i_fetch(A((120 + dc_k) * LW + 4));
    end
    i_wait_idle;

    // the notice during a data phase of the other subordinate: ignored by the cache
    for (dc_k = 0; dc_k < 8; dc_k = dc_k + 1) begin
        i_push_x(DMY_BASE | (dc_k << 2), FETCH, 0, 1'b0, 32'h0, 0, 0);
        i_fetch(A((140 + dc_k) * LW));
    end
    i_wait_idle;

    // discards at cycles 1..12 of the data phase
    for (dc_k = 0; dc_k < 24; dc_k = dc_k + 1) begin
        i_push_x(A((160 + dc_k) * LW + (dc_k % LW)), FETCH, 1 + dc_k / 2, 1'b0, 32'h0, 0, 0);
        i_fetch(A((160 + dc_k) * LW + ((dc_k + 1) % LW)));
    end
    i_wait_idle;

    // random
    i_idle_pct = 20;
    i_rand(2000, 0, 8192, 40, 10, 10);
    i_wait_idle;
    i_idle_pct = 0;
    i_rand(1000, 0, 512, 50, 0, 0);                 // a small footprint: discards on hits and on misses
    i_wait_idle;

    // a disabled cache: discarded single-word reads
    cache_en(0, 1'b0);
    for (dc_k = 0; dc_k < 16; dc_k = dc_k + 1) begin
        i_push_x(A(500 + dc_k), FETCH, (dc_k % 4) - 1, 1'b0, 32'h0, 0, 0);
        i_fetch(A(500 + dc_k));
    end
    i_wait_idle;

    if ((n_i_disc < 200) || (n_i_disc_miss == 0) || (n_drop < 4))
        `TB_ERR(("ERROR discard: too little exercised (%0d discards, %0d before a request, %0d fills dropped)", n_i_disc, n_i_disc_miss, n_drop))
    stimulus_done = 1'b1;
end
