// fill_error (native back end; skipped otherwise): read words returned with
// mrerr_i (spec_arv_cache 5.1 step 4, spec_core_cache_signals 6).
//   1. I: error on the requested (critical) word: a two-cycle ERROR on that
//      fetch, the line stays invalid, the next fetch refills it (exact data).
//      The managers randomly cancel the transfer behind the ERROR.
//   2. I: error on another word of the line: the line stays invalid (either
//      response of the fetch itself is accepted)
//   3. D: the same for cached loads; uncached loads (EN = 0) and uncached
//      fetches with an error: ERROR
//   4. a discarded fetch whose fill carries an error: nothing reported for it,
//      the line stays invalid (the next fetch may meet the error if the
//      discarded fill was withdrawn before its request)
//   5. a word that always fails: every fetch errors, the line never validates
//   6. random one-shot errors under random traffic: an ERROR must always come
//      from a memory error of that transfer's own read (observer)
`ifndef BACKEND_NATIVE
initial begin
    test_skipped  = 1'b1;
    stimulus_done = 1'b1;
end
`else
integer fe_k, fe_r, fe_w, fe_e0, fe_e1;
reg  [31:0] fe_x;
initial begin
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0; d_idle_pct = 0;
    i_cancel_pct = 50; d_cancel_pct = 50;

    // 1.
    fe_e0 = n_i_errresp;
    for (fe_k = 0; fe_k < 8; fe_k = fe_k + 1) begin
        fe_w = (200 + fe_k * 3) * LW + (fe_k % LW);
        u_nat.err_once[fe_w] = 1'b1;
        i_push_x(A(fe_w), FETCH, -1, 1'b0, 32'h0, 2, 0);
        i_fetch(A(fe_w));
        i_fetch(A(fe_w ^ 1));
    end
    i_wait_idle;
    if (n_i_errresp != fe_e0 + 8) `TB_ERR(("ERROR fill_error: %0d fetch ERRORs for 8 critical-word errors", n_i_errresp - fe_e0))

    // 2.
    for (fe_k = 0; fe_k < 8; fe_k = fe_k + 1) begin
        fe_w = (300 + fe_k * 3) * LW;
        u_nat.err_once[fe_w + ((fe_k + 3) % LW)] = 1'b1;
        i_push_x(A(fe_w + (fe_k % LW)), FETCH, -1, 1'b0, 32'h0, ((fe_k % LW) == ((fe_k + 3) % LW)) ? 2 : 0, 0);
        i_fetch(A(fe_w + ((fe_k + 1) % LW)));
    end
    i_wait_idle;

    // 3. D cached
    fe_e1 = n_d_errresp;
    for (fe_k = 0; fe_k < 8; fe_k = fe_k + 1) begin
        fe_w = 8192 + (fe_k * 5) * LW + (fe_k % LW);
        u_nat.err_once[fe_w] = 1'b1;
        d_push_x(A(fe_w), 1'b0, 3'd2, 32'h0, HART_D, 1'b0, 32'h0, 2);
        d_load(A(fe_w), 3'd2);
    end
    d_wait_idle;
    if (n_d_errresp != fe_e1 + 8) `TB_ERR(("ERROR fill_error: %0d load ERRORs for 8 critical-word errors", n_d_errresp - fe_e1))
    // uncached
    cache_en(1, 1'b0); cache_en(0, 1'b0);
    for (fe_k = 0; fe_k < 4; fe_k = fe_k + 1) begin
        u_nat.err_once[9000 + fe_k] = 1'b1;
        d_push_x(A(9000 + fe_k), 1'b0, 3'd2, 32'h0, HART_D, 1'b0, 32'h0, 2);
        d_load(A(9000 + fe_k), 3'd2);
        u_nat.err_once[900 + fe_k] = 1'b1;
        i_push_x(A(900 + fe_k), FETCH, -1, 1'b0, 32'h0, 2, 0);
        i_fetch(A(900 + fe_k));
        d_wait_idle; i_wait_idle;
    end
    cache_en(1, 1'b1); cache_en(0, 1'b1);

    // 4.
    for (fe_k = 0; fe_k < 4; fe_k = fe_k + 1) begin
        fe_w = (400 + fe_k * 3) * LW;
        u_nat.err_once[fe_w + 1] = 1'b1;
        i_push_x(A(fe_w), FETCH, -2, 1'b0, 32'h0, 0, 0);
        // (whether the discarded fetch's fill was requested, and so consumed the
        // armed error, depends on when the notice comes: a fill not yet offered
        // is withdrawn, spec 5.4; the next fetch then meets the error itself)
        i_push_x(A(fe_w + 1), FETCH, -1, 1'b0, 32'h0, 0, 0);
        i_wait_idle;
    end

    // 5.
    fe_w = 450 * LW + 3;
    u_nat.err_stuck[fe_w] = 1'b1;
    for (fe_k = 0; fe_k < 4; fe_k = fe_k + 1) i_push_x(A(fe_w), FETCH, -1, 1'b0, 32'h0, 2, 0);
    i_wait_idle;
    u_nat.err_stuck[fe_w] = 1'b0;
    i_fetch(A(fe_w));
    i_wait_idle;

    // 6.
    for (fe_r = 0; fe_r < 20; fe_r = fe_r + 1) begin
        for (fe_k = 0; fe_k < 8; fe_k = fe_k + 1) begin
            fe_x = $random(tseed);
            u_nat.err_once[fe_x[13:0] % 12288] = 1'b1;
        end
        fork
            i_rand(80, 0, 8192, 10, 0, 0);
            d_rand(80, 8192, 4096, 30, 0, 0);
        join
        i_wait_idle; d_wait_idle;
    end
    // flags never consumed are cleared before the end-of-test checks
    for (fe_k = 0; fe_k < NW; fe_k = fe_k + 1) u_nat.err_once[fe_k] = 1'b0;
    fence_w;
    if (u_nat.n_err_fired < 40) `TB_ERR(("ERROR fill_error: only %0d error words returned", u_nat.n_err_fired))
    stimulus_done = 1'b1;
end
`endif
