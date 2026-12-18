// fencei: the FENCE.I model (spec_core_cache_signals 4.2 / 4.3 (b) / 4.5):
// D stores, the data port drains, wbuf_empty_o = 1, a one-cycle registered
// cache_inst_inval_i pulse; every fetch after it returns the new code.
//   1. code resident, rewritten by D stores; before FENCE.I a fetch may
//      return old or new; after it, exactly the new words
//   2. the pulse while a line fill is in flight (memory changed under the
//      fill through the back door): that fill must not validate its line, the
//      next fetch misses and returns the new word
//   3. pulses at random points of a back-to-back fetch stream (an address
//      phase in the pulse cycle included, no bubble with LATE)
//   4. FENCE.I right behind a burst of stores (held by the write buffer)
//   5. FENCE.I among fetches with discards
integer fi_k, fi_r, fi_w, fi_t;
reg  [31:0] fi_v;
initial begin
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0; d_idle_pct = 0;

    // 1.
    for (fi_k = 0; fi_k < 8*LW; fi_k = fi_k + 1) i_fetch(A(1024 + fi_k));
    i_wait_idle;
    for (fi_k = 0; fi_k < 8*LW; fi_k = fi_k + 1) d_store(A(1024 + fi_k), 3'd2, ~pat(1024 + fi_k) ^ fi_k, HART_D);
    for (fi_k = 0; fi_k < 8*LW; fi_k = fi_k + 1) i_fetch(A(1024 + fi_k));      // old or new
    i_wait_idle;
    fence_i;
    for (fi_k = 0; fi_k < 8*LW; fi_k = fi_k + 1) i_fetch_exp(A(1024 + fi_k), ~pat(1024 + fi_k) ^ fi_k);
    i_wait_idle;

    // 2.
    for (fi_r = 0; fi_r < 16; fi_r = fi_r + 1) begin
        fi_w = 2048 + fi_r * LW * 3;
        fence_w;
        i_fetch(A(fi_w));
        fi_t = 0;
        @(posedge hclk);
        while (!((ic_mreq_valid === 1'b1) && (ic_mreq_ready === 1'b1) && (ic_mreq_write !== 1'b1)) && (fi_t < 2000)) begin
            @(posedge hclk); fi_t = fi_t + 1;
        end
        #1;
        poke(fi_w + 1, 32'h1000_0000 + fi_r);       // memory changes under the fill
        @(posedge hclk); #1 i_inval = 1'b1;
        @(posedge hclk); #1 i_inval = 1'b0;
        i_wait_idle;
        i_fetch_exp(A(fi_w + 1), 32'h1000_0000 + fi_r);
        i_wait_idle;
    end
    if (n_inval_midfill == 0) `TB_ERR(("ERROR fencei: no invalidate landed while a fill was in flight"))

    // 3.
    for (fi_r = 0; fi_r < 20; fi_r = fi_r + 1) begin
        for (fi_k = 0; fi_k < 4; fi_k = fi_k + 1) d_store(A(3000 + (($random(tseed) & 32'h7fff_ffff) % 100)), 3'd2, $random(tseed), HART_D);
        fork
            i_rand(40, 3000, 100, 0, 0, 0);
            begin repeat (fi_r % 7) tick; fence_i; end
        join
        i_wait_idle;
        for (fi_k = 0; fi_k < 100; fi_k = fi_k + 1) i_fetch(A(3000 + fi_k));          // exact (after the FENCE.I)
        i_wait_idle;
    end

    // 4.
    for (fi_k = 0; fi_k < 32; fi_k = fi_k + 1) d_store(A(3500 + fi_k), 3'd2, $random(tseed), HART_D);
    fence_i;
    for (fi_k = 0; fi_k < 32; fi_k = fi_k + 1) i_fetch(A(3500 + fi_k));
    i_wait_idle;

    // 5.
    for (fi_r = 0; fi_r < 6; fi_r = fi_r + 1) begin
        for (fi_k = 0; fi_k < 8; fi_k = fi_k + 1) d_store(A(($random(tseed) & 32'h7fff_ffff) % 4096), 3'd2, $random(tseed), HART_D);
        fork
            i_rand(150, 0, 4096, 30, 0, 0);
            begin repeat (10 + fi_r * 13) tick; fence_i; end
        join
        i_wait_idle;
    end
    fence_i;
    for (fi_k = 0; fi_k < 4096; fi_k = fi_k + 1) i_fetch(A(fi_k));
    i_wait_idle;
    if (n_fencei < 25) `TB_ERR(("ERROR fencei: only %0d FENCE.I", n_fencei))
    stimulus_done = 1'b1;
end
