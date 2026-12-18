// lock_ways (build stage 2, WAYS > 1; skipped otherwise): LOCK (APB 0x1C,
// spec_arv_cache 4.4, 7). A locked way is never a victim: with way 0 locked,
// the line it holds survives any number of conflicting fills of its set; with
// every way locked a miss is served uncached (a single-word read, nothing
// allocated); after unlocking, conflicting fills evict again. Both sides; the
// bench's replacement model checks every hit and eviction meanwhile.
localparam [7:0] R_LOCK = 8'h1C;
integer lk_k, lk_j, lk_f0, lk_s0, lk_side, lk_sets, lk_base;
initial begin
    if (WAYS < 2) begin
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        d_idle_pct = 0; i_idle_pct = 0;
        for (lk_side = 0; lk_side < 2; lk_side = lk_side + 1) begin
            lk_sets = lk_side ? D_SETS : I_SETS;
            lk_base = lk_side ? 8192 : 1024;                    // word index of the locked line
            inv_all(lk_side);
            // the line lands in way 0 (all ways invalid), then way 0 is locked
            if (lk_side) d_load(A(lk_base), 3'd2); else i_fetch(A(lk_base));
            d_wait_idle; i_wait_idle;
            apb_wr(lk_side, R_LOCK, 32'h1);
            // conflicting lines of the same set, several rounds
            for (lk_j = 0; lk_j < 3; lk_j = lk_j + 1)
                for (lk_k = 1; lk_k <= WAYS + 2; lk_k = lk_k + 1)
                    if (lk_side) d_load(A(lk_base + lk_k*lk_sets*LW), 3'd2);
                    else         i_fetch(A(lk_base + lk_k*lk_sets*LW));
            d_wait_idle; i_wait_idle;
            lk_f0 = n_fill[lk_side];
            if (lk_side) d_load(A(lk_base), 3'd2); else i_fetch(A(lk_base));
            d_wait_idle; i_wait_idle;
            if (n_fill[lk_side] != lk_f0)
                `TB_ERR(("ERROR lock_ways: %0s line in the locked way was evicted", lk_side ? "D" : "I"))
            // every way locked: misses are single-word reads, no fill
            apb_wr(lk_side, R_LOCK, (32'h1 << WAYS) - 32'h1);
            lk_f0 = n_fill[lk_side]; lk_s0 = n_single[lk_side];
            for (lk_k = 1; lk_k <= 3; lk_k = lk_k + 1)      // lines of the next sets: empty since INV_ALL
                if (lk_side) d_load(A(lk_base + lk_k*LW), 3'd2);
                else         i_fetch(A(lk_base + lk_k*LW));
            d_wait_idle; i_wait_idle;
            if ((n_fill[lk_side] != lk_f0) || (n_single[lk_side] < lk_s0 + 3))
                `TB_ERR(("ERROR lock_ways: %0s all ways locked: %0d fills, %0d single reads (expected 0 and 3)",
                         lk_side ? "D" : "I", n_fill[lk_side] - lk_f0, n_single[lk_side] - lk_s0))
            // every way locked, D side: back-to-back store misses cannot allocate
            // (a write-back store goes to the write buffer instead), the buffer fills
            if (lk_side) begin
                lk_f0 = n_fill[1];
                for (lk_k = 0; lk_k < 24; lk_k = lk_k + 1)
                    d_store(A(lk_base + 4*LW + lk_k*lk_sets*LW + (lk_k % LW)), 3'd2, $random(tseed), HART_D);
                d_wait_idle; wait_wbuf_empty;
                if (n_fill[1] != lk_f0)
                    `TB_ERR(("ERROR lock_ways: D all ways locked: %0d fills for stores", n_fill[1] - lk_f0))
            end
            // unlocked: the conflicting lines evict again
            apb_wr(lk_side, R_LOCK, 32'h0);
            for (lk_k = 1; lk_k <= WAYS + 2; lk_k = lk_k + 1)
                if (lk_side) d_load(A(lk_base + lk_k*lk_sets*LW), 3'd2);
                else         i_fetch(A(lk_base + lk_k*lk_sets*LW));
            d_wait_idle; i_wait_idle;
        end
        // random traffic with random locks
        for (lk_j = 0; lk_j < 6; lk_j = lk_j + 1) begin
            apb_wr(0, R_LOCK, $random(tseed) & ((32'h1 << WAYS) - 32'h1));
            apb_wr(1, R_LOCK, $random(tseed) & ((32'h1 << WAYS) - 32'h1));
            fork
                i_rand(150, 0, 6144, 15, 5, 10);
                d_rand(150, 4096, 12288, 45, 5, 10);
            join
            i_wait_idle; d_wait_idle;
        end
        apb_wr(0, R_LOCK, 32'h0); apb_wr(1, R_LOCK, 32'h0);
        stimulus_done = 1'b1;
    end
end
