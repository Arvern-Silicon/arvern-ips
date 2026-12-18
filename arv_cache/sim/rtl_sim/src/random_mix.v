// random_mix: long seeded traffic on both caches at once. Per round: random
// idle rates, a code-like fetch stream with discards (15 %), another manager
// tag and the other subordinate, a data stream of every size with SBA stores,
// overlapping the code region (self-modifying code), then one random event:
// FENCE.I (fetches still in flight), FENCE, INV_ALL on either side (the I one
// during fetch traffic), an EN toggle with idle managers. The I-side check is
// exact for words not stored since the last FENCE.I, old-or-new for words
// stored once; the D side is exact throughout (except lines a store made
// while disabled left stale, until the next INV_ALL). Ends with a FENCE.I
// and an exact sweep of the whole code region.
integer rm_k, rm_w;
reg  [31:0] rm_x;
initial begin
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    for (rm_k = 0; rm_k < 40; rm_k = rm_k + 1) begin
        rm_x = $random(tseed);
        i_idle_pct = rm_x[3:0] * 4;
        d_idle_pct = rm_x[7:4] * 4;
        fork
            i_rand(150 + rm_x[15:8], 0, 6144, 15, 5, 10);
            d_rand(120 + rm_x[23:16], 4096, 12288, 45, 5, 10);
        join
        case (rm_x[26:24])
            3'd0: fence_i;
            3'd1: fence_w;
            3'd2: inv_all(0);
            3'd3: begin d_wait_idle; inv_all(1); end
            3'd4: begin
                i_wait_idle;
                cache_en(0, 1'b0);
                i_rand(50, 0, 6144, 15, 0, 0);
                i_wait_idle;
                cache_en(0, 1'b1);
            end
            3'd5: begin
                d_wait_idle;
                cache_en(1, 1'b0);
                d_rand(50, 4096, 12288, 50, 5, 0);
                d_wait_idle;
                apb_wr(1, R_CTRL, 32'h3);           // re-enable with INV_ALL: lines stale after the disabled stores go
            end
            default: ;
        endcase
        if ((rm_k % 10) == 9) fence_i;              // a FENCE.I in every seed, whatever the draws
    end
    i_wait_idle; d_wait_idle;

    // exact sweep of the code region after a FENCE.I
    fence_i;
    i_idle_pct = 0;
    for (rm_w = 0; rm_w < 6144; rm_w = rm_w + 1) i_fetch(A(rm_w));
    i_wait_idle;
    if ((n_i_strict < 6000) || (n_d_strict < 2000) || (n_i_disc < 100) || (n_fencei < 2))
        `TB_ERR(("ERROR random_mix: too little exercised (%0d exact fetches, %0d exact loads, %0d discards, %0d FENCE.I)",
                 n_i_strict, n_d_strict, n_i_disc, n_fencei))
    stimulus_done = 1'b1;
end
