// basic_d: the D-cache alone. Reset state of CTRL / STATUS; with EN = 0 loads
// are single-word reads and stores go through the write buffer; with EN = 1:
// a critical-word-first fill, load hits with no wait state, stores of every
// size to a resident line followed back to back by loads of the same word
// (parked store merged into the load), a store miss that does not allocate,
// stores beyond the buffer depth, a load miss right behind buffered stores
// (it must wait for the drain), byte stores merging into one word, SBA loads.
// The memory array is read back through the back door once (proves the bench
// mapping), STATUS.WBUF_EMPTY after a drain, then random traffic with idles
// and the other subordinate. Every load is checked against the shadow memory.
integer bd_k, bd_n0;
reg  [31:0] bd_v;
initial begin
    wait_ready;
    apb_rd_check(1, R_CTRL,   32'h0, 32'hffff_ffff);
    apb_rd_check(1, R_STATUS, 32'h1, 32'hffff_ffff);    // WBUF_EMPTY, nothing busy, no LATE_ERR
    d_idle_pct = 0;

    // disabled
    d_load(A(8192), 3'd2);
    d_store(A(8192), 3'd2, 32'h1122_3344, HART_D);
    d_load_exp(A(8192), 3'd2, 32'h1122_3344);
    d_store(A(8193) | 32'd1, 3'd0, 32'h0000_ab00, HART_D);
    d_load(A(8193), 3'd2);
    d_wait_idle;
    if (n_fill[1] != 0) `TB_ERR(("ERROR basic_d: a disabled cache issued a line fill"))

    cache_en(1, 1'b1);
    apb_rd_check(1, R_CTRL, wb_want ? 32'h5 : 32'h1, 32'hffff_ffff);    // EN (WT_WB: and WB)

    // load miss from word 3, then the whole line (hits)
    d_load(A(8200 + 3), 3'd2);
    for (bd_k = 0; bd_k < LW; bd_k = bd_k + 1) d_load(A(8200 + bd_k), 3'd2);
    // stores to the resident line, each followed at once by a load of the same word
    d_store(A(8200), 3'd2, 32'hdead_beef, HART_D);
    d_load_exp(A(8200), 3'd2, 32'hdead_beef);
    d_store(A(8201) | 32'd2, 3'd1, 32'h5a5a_0000, HART_D);
    d_load(A(8201), 3'd2);
    d_load(A(8201) | 32'd2, 3'd1);
    d_store(A(8201), 3'd1, 32'h0000_7e7e, HART_D);
    d_load(A(8201), 3'd2);
    for (bd_k = 0; bd_k < 4; bd_k = bd_k + 1) begin
        d_store(A(8202) | bd_k, 3'd0, {4{8'h10 + bd_k[7:0]}}, HART_D);
        d_load(A(8202), 3'd2);
        d_load(A(8202) | bd_k, 3'd0);
    end
    // two stores then a load of the first word (the parked store is not the youngest)
    d_store(A(8203), 3'd2, 32'h0102_0304, HART_D);
    d_store(A(8204), 3'd2, 32'h0506_0708, HART_D);
    d_load_exp(A(8203), 3'd2, 32'h0102_0304);
    d_load_exp(A(8204), 3'd2, 32'h0506_0708);
    d_wait_idle;

    // store miss: no allocation (the next load of the line misses)
    d_store(A(9000), 3'd2, 32'h0bad_cafe, HART_D);
    d_load_exp(A(9000), 3'd2, 32'h0bad_cafe);
    // stores beyond the buffer depth, then loads of other lines (each miss waits for the drain)
    for (bd_k = 0; bd_k < 12; bd_k = bd_k + 1) d_store(A(9100 + bd_k*LW), 3'd2, $random(tseed), HART_D);
    for (bd_k = 0; bd_k < 4; bd_k = bd_k + 1)  d_load(A(9500 + bd_k*LW), 3'd2);
    for (bd_k = 0; bd_k < 12; bd_k = bd_k + 1) d_load(A(9100 + bd_k*LW), 3'd2);
    // four byte stores into one word, back to back (merging), then the word
    for (bd_k = 0; bd_k < 4; bd_k = bd_k + 1) d_store(A(9200) | bd_k, 3'd0, {4{8'ha0 + bd_k[7:0]}}, HART_D);
    d_load_exp(A(9200), 3'd2, 32'ha3a2_a1a0);
    d_wait_idle;

    // the memory array holds the stores where the bench expects them
    fence_w;
    check_backend;
    bd_v = be_read(9000);
    if (bd_v !== 32'h0bad_cafe) `TB_ERR(("ERROR basic_d: memory array word 9000 = %h (back-door mapping)", bd_v))
    apb_rd_check(1, R_STATUS, 32'h1, 32'hffff_ffff);

    // SBA loads: no snoop
    bd_n0 = n_snoop;
    for (bd_k = 0; bd_k < 8; bd_k = bd_k + 1) d_push_x(A(8200 + bd_k), 1'b0, 3'd2, 32'h0, SBA, 1'b0, 32'h0, 1);
    d_wait_idle;
    if (n_snoop != bd_n0) `TB_ERR(("ERROR basic_d: an SBA load raised snoop_valid_o"))

    // random: idle cycles, the other subordinate, a few SBA stores
    d_idle_pct = 30;
    d_rand(800, 8192, 4096, 40, 5, 10);
    d_wait_idle;
    d_idle_pct = 0;
    d_rand(800, 8192, 1024, 50, 0, 20);
    d_wait_idle;
    fence_w;
    if ((n_d_hit < 100) || (n_fill[1] < 20) || (d_n_dmy < 50))
        `TB_ERR(("ERROR basic_d: too little exercised (%0d hits, %0d fills, %0d other-subordinate transfers)", n_d_hit, n_fill[1], d_n_dmy))
    stimulus_done = 1'b1;
end
