// uncached_window (build stage 3, UC_WINDOWS > 0; skipped otherwise): WIN[n]
// (APB 0x40 + 8n BASE, 0x44 + 8n CFG: [0] enable, [12:8] size log2; spec 6.5, 7).
// A D access inside an enabled window is uncached: a load is a single-word
// read even for a resident line (the cached copy is ignored), a store goes to
// memory through the write buffer only; outside the window the cache works as
// before. Disabling the window and INV_ALL bring back cached accesses with
// exact data. Then random traffic with random windows.
localparam [7:0] R_WIN = 8'h40;
integer uw_k, uw_s0, uw_f0, uw_j;
initial begin
    if (`UC_WINDOWS < 1) begin
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        d_idle_pct = 0; i_idle_pct = 0;
        // a resident line, then a 256-byte window over it
        for (uw_k = 0; uw_k < LW; uw_k = uw_k + 1) d_load(A(8192 + uw_k), 3'd2);
        d_wait_idle;
        apb_wr(1, R_WIN + 8'h0, A(8192) & ~32'hFF);
        apb_wr(1, R_WIN + 8'h4, {19'h0, 5'd8, 7'h0, 1'b1});
        uw_s0 = n_single[1]; uw_f0 = n_fill[1];
        for (uw_k = 0; uw_k < LW; uw_k = uw_k + 1) d_load(A(8192 + uw_k), 3'd2);
        d_wait_idle;
        if ((n_single[1] - uw_s0 != LW) || (n_fill[1] != uw_f0))
            `TB_ERR(("ERROR uncached_window: %0d single reads, %0d fills inside the window (expected %0d and 0)",
                     n_single[1] - uw_s0, n_fill[1] - uw_f0, LW))
        // stores inside: reach memory, exact read-back while the window is on
        for (uw_k = 0; uw_k < LW; uw_k = uw_k + 1) d_store(A(8192 + uw_k), 3'd2, 32'h3a3a_0000 + uw_k, HART_D);
        d_wait_idle;
        for (uw_k = 0; uw_k < LW; uw_k = uw_k + 1) d_load(A(8192 + uw_k), 3'd2);
        d_wait_idle;
        // outside the window: cached
        uw_f0 = n_fill[1];
        for (uw_k = 0; uw_k < LW; uw_k = uw_k + 1) d_load(A(8192 + 64 + uw_k), 3'd2);
        d_wait_idle;
        if (n_fill[1] == uw_f0) `TB_ERR(("ERROR uncached_window: no fill outside the window"))
        // window off, INV_ALL: cached again with the stored data
        apb_wr(1, R_WIN + 8'h4, 32'h0);
        inv_all(1);
        for (uw_k = 0; uw_k < LW; uw_k = uw_k + 1) d_load(A(8192 + uw_k), 3'd2);
        d_wait_idle;
        // random traffic, random windows
        for (uw_j = 0; uw_j < 6; uw_j = uw_j + 1) begin
            apb_wr(1, R_WIN + 8'h0, A(4096 + ($random(tseed) & 32'h1FFF)));
            apb_wr(1, R_WIN + 8'h4, {19'h0, 5'd6 + ($random(tseed) & 5'h7), 7'h0, 1'b1});
            fork
                i_rand(120, 0, 6144, 15, 5, 10);
                d_rand(200, 4096, 12288, 45, 5, 10);
            join
            i_wait_idle; d_wait_idle;
            apb_wr(1, R_WIN + 8'h4, 32'h0);
            inv_all(1);
        end
        stimulus_done = 1'b1;
    end
end
