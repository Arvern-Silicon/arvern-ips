// fence_drain: the FENCE model (spec_core_cache_signals 4.4, spec_arv_cache
// 6.1 / 6.3). Bursts of stores of every size (merges into one word, bursts
// beyond the buffer depth, loads interleaved), then wait for wbuf_empty_o and
// check that memory (the words accepted by the back end) holds every store,
// and later the memory array itself. Always on, in the observer:
// wbuf_empty_o = 0 in the cycle after every store's data phase, never 1 with
// a store not yet written, hclk_en_o while the buffer holds data, no load
// request while stores are buffered. The same through a disabled cache
// (uncached stores still go through the buffer). With the native back end,
// writes are held off for a while: STATUS.WBUF_EMPTY reads 0 meanwhile.
integer fd_k, fd_r, fd_n, fd_w;
reg  [31:0] fd_x, fd_a;
reg   [2:0] fd_sz;
initial begin
    wait_ready;
    cache_en(1, 1'b1);
    d_idle_pct = 0;
    for (fd_r = 0; fd_r < 40; fd_r = fd_r + 1) begin
        fd_x = $random(tseed);
        fd_n = 1 + fd_x[4:0];
        for (fd_k = 0; fd_k < fd_n; fd_k = fd_k + 1) begin
            fd_x  = $random(tseed);
            fd_w  = 8192 + (fd_r % 8) * 64 + (fd_x[3] ? (fd_x[31:26] % 4) : (fd_x[31:26] % 64));
            fd_sz = (fd_x[1:0] == 2'd3) ? 3'd2 : {1'b0, fd_x[1:0]};
            fd_a  = A(fd_w);
            if (fd_sz == 3'd1) fd_a[1] = fd_x[4];
            if (fd_sz == 3'd0) fd_a[1:0] = fd_x[5:4];
            d_store(fd_a, fd_sz, $random(tseed), HART_D);
            if (fd_x[6] && fd_x[7]) d_load(A(fd_w), 3'd2);
        end
        if (fd_r % 5 == 4) d_load(A(12000 + fd_r * LW), 3'd2);   // a load miss right behind the stores
        fence_w;
    end
    check_backend;
    apb_rd_check(1, R_STATUS, 32'h1, 32'hf);

    // disabled: uncached stores, buffered as well
    cache_en(1, 1'b0);
    for (fd_r = 0; fd_r < 10; fd_r = fd_r + 1) begin
        for (fd_k = 0; fd_k < 6; fd_k = fd_k + 1)
            d_store(A(10000 + fd_r * 16 + fd_k), 3'd2, $random(tseed), HART_D);
        fence_w;
    end
    apb_wr(1, R_CTRL, 32'h3);                       // re-enable with INV_ALL

    // load misses behind buffered stores (the port monitor checks the drain comes first)
    for (fd_k = 0; fd_k < 16; fd_k = fd_k + 1) begin
        d_store(A(10500 + fd_k * LW), 3'd2, $random(tseed), HART_D);
        d_load(A(12500 + fd_k * LW), 3'd2);
        d_load(A(10500 + fd_k * LW), 3'd2);
    end
    fence_w;

`ifdef BACKEND_NATIVE
    // writes held off: the buffer stays non-empty, STATUS.WBUF_EMPTY reads 0
    // (write-back: debugger stores, which always go through the buffer; a hart
    // store would first need its line filled)
    u_nat.acc_pct = 0;
    for (fd_k = 0; fd_k < 3; fd_k = fd_k + 1) d_store(A(11000 + fd_k), 3'd2, 32'h0f0f_0000 + fd_k, WB_POSSIBLE ? SBA : HART_D);
    d_wait_idle;
    repeat (20) tick;
    apb_rd_check(1, R_STATUS, 32'h0, 32'h1);
    if (dc_wbuf_empty !== 1'b0) `TB_ERR(("ERROR fence_drain: wbuf_empty_o = %b with writes held off", dc_wbuf_empty))
    u_nat.acc_pct = 70;
    fence_w;
    apb_rd_check(1, R_STATUS, 32'h1, 32'h1);
`endif
    check_backend;
    if ((n_fence < 50) || (n_wr_words < 300))
        `TB_ERR(("ERROR fence_drain: too little exercised (%0d FENCE, %0d write words)", n_fence, n_wr_words))
    stimulus_done = 1'b1;
end
