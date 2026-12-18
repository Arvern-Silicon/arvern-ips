// uncached_alias (build stage 3, UC_ALIAS_BIT >= 0; skipped otherwise):
// HADDR[UC_ALIAS_BIT] = 1 marks an uncached access to the same memory word
// (spec_arv_cache 4.1, 6.5). The alias bit is cleared towards memory (the
// port monitor rejects a request with it set). D: a resident line read
// through the alias is a single-word read, never a hit, exact data; an alias
// store goes through the write buffer to the same word (FENCE check); a
// cached read of that line may be stale until INV_ALL, exact after it. I:
// alias fetches are single-word reads even for a resident line. Then random
// cached / alias traffic on both sides.
integer ua_k, ua_n0;
reg  [31:0] ua_v;
initial begin
    if (UCB < 0) begin
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        d_idle_pct = 0; i_idle_pct = 0;

        // D: resident line, read through the alias
        for (ua_k = 0; ua_k < LW; ua_k = ua_k + 1) d_load(A(8192 + ua_k), 3'd2);
        d_wait_idle;
        ua_n0 = n_single[1];
        for (ua_k = 0; ua_k < LW; ua_k = ua_k + 1) d_load(AU(8192 + ua_k), 3'd2);
        d_wait_idle;
        if (n_single[1] != ua_n0 + LW) `TB_ERR(("ERROR uncached_alias: %0d single reads for %0d alias loads", n_single[1] - ua_n0, LW))
        // alias stores, then the alias and (after INV_ALL) the cached view
        for (ua_k = 0; ua_k < LW; ua_k = ua_k + 1) begin
            ua_v = 32'hacac_0000 + ua_k;
            d_store(AU(8192 + ua_k), 3'd2, ua_v, HART_D);
            d_load_exp(AU(8192 + ua_k), 3'd2, ua_v);
        end
        fence_w;
        inv_all(1);
        for (ua_k = 0; ua_k < LW; ua_k = ua_k + 1) d_load_exp(A(8192 + ua_k), 3'd2, 32'hacac_0000 + ua_k);
        // byte alias stores
        for (ua_k = 0; ua_k < 4; ua_k = ua_k + 1) d_store(AU(8300) | ua_k, 3'd0, {4{8'hc0 + ua_k[7:0]}}, HART_D);
        d_load_exp(AU(8300), 3'd2, 32'hc3c2_c1c0);
        d_wait_idle;

        // I: resident line fetched through the alias
        for (ua_k = 0; ua_k < LW; ua_k = ua_k + 1) i_fetch(A(256 + ua_k));
        i_wait_idle;
        ua_n0 = n_single[0];
        for (ua_k = 0; ua_k < LW; ua_k = ua_k + 1) i_fetch(AU(256 + ua_k));
        i_wait_idle;
        if (n_single[0] != ua_n0 + LW) `TB_ERR(("ERROR uncached_alias: %0d single reads for %0d alias fetches", n_single[0] - ua_n0, LW))

        // random: half the transfers through the alias
        for (ua_k = 0; ua_k < 600; ua_k = ua_k + 1) begin
            ua_v = $random(tseed);
            if (ua_v[0]) i_fetch(ua_v[1] ? AU(ua_v[13:4]) : A(ua_v[13:4]));
            if (ua_v[2]) d_load(ua_v[3] ? AU(8192 + ua_v[14:5]) : A(8192 + ua_v[14:5]), 3'd2);
            else         d_store(ua_v[3] ? AU(8192 + ua_v[14:5]) : A(8192 + ua_v[14:5]), 3'd2, $random(tseed), HART_D);
        end
        i_wait_idle; d_wait_idle;
        fence_w;
        inv_all(1);
        for (ua_k = 0; ua_k < 1024; ua_k = ua_k + 1) d_load(A(8192 + ua_k), 3'd2);
        d_wait_idle;
        stimulus_done = 1'b1;
    end
end
