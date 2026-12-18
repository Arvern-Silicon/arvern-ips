// stream_fill (FEAT.FS_EN, *Streaming fill* in the doc): the fill buffer.
// The bench checks every completion (data, a read of the line being filled only
// once its word has arrived, residency, replacement); the scenarios put traffic
// where the buffer is busy:
//   A. sequential fetches / loads through missing lines (each word read as it
//      arrives), a resident line read between them
//   B. the first fetch discarded before its word (the fill is dropped), a later
//      fetch discarded while it waits for a word (the fill goes on)
//   C. an invalidation during a fill: FENCE.I, INV_ALL, an SBA store snooped by
//      the I-cache, a maintenance invalidate of the set, then the line read again
//   D. D side: a store to the line being filled (waits for the commit), loads and
//      stores to other lines during the fill
//   E. a hart reset during a fill
//   F. random traffic
// With FS_EN = 1 reads must have been served from the buffer; with
// FS_EN = 0 none.
localparam [7:0] SF_MADDR = 8'h10, SF_MSIZE = 8'h14, SF_MCMD = 8'h18;
integer sf_k, sf_j, sf_l, sf_b;

task sf_seq_i;                                      // a missing line and the next: word by word
    input integer w;
    integer       k;
    begin
        for (k = 0; k < 2*LW; k = k + 1) i_fetch(A(w + k));
    end
endtask

initial begin
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0; d_idle_pct = 0;

    // A.
    for (sf_l = 0; sf_l < 8; sf_l = sf_l + 1) begin
        sf_b = (64 + 3*sf_l) * LW;
        i_fetch(A(sf_b + 16*LW)); i_wait_idle;           // a resident line
        i_fetch(A(sf_b + (sf_l % LW)));                  // the miss (any word first)
        i_fetch(A(sf_b + 16*LW));                        // the resident line, during the fill
        for (sf_k = 0; sf_k < LW; sf_k = sf_k + 1) i_fetch(A(sf_b + sf_k));
        i_wait_idle;
        d_load(A(4096 + sf_b + 16*LW), 3'd2); d_wait_idle;
        d_load(A(4096 + sf_b + (sf_l % LW)), 3'd2);
        d_load(A(4096 + sf_b + 16*LW), 3'd2);
        for (sf_k = 0; sf_k < LW; sf_k = sf_k + 1) d_load(A(4096 + sf_b + sf_k), 3'd0);
        d_wait_idle;
    end

    // B.
    for (sf_l = 0; sf_l < 8; sf_l = sf_l + 1) begin
        sf_b = (200 + 3*sf_l) * LW;
        i_push_x(A(sf_b), FETCH, sf_l % 3, 1'b0, 32'h0, 0, 0);     // discarded before (or with) its word
        for (sf_k = 0; sf_k < LW; sf_k = sf_k + 1) i_fetch(A(sf_b + sf_k));
        i_wait_idle;
        sf_b = sf_b + LW;
        i_fetch(A(sf_b));
        i_push_x(A(sf_b + LW - 1), FETCH, 1 + (sf_l % 3), 1'b0, 32'h0, 0, 0);   // waits for a late word
        for (sf_k = 0; sf_k < LW; sf_k = sf_k + 1) i_fetch(A(sf_b + sf_k));
        i_wait_idle;
    end

    // C.
    for (sf_l = 0; sf_l < 4; sf_l = sf_l + 1) begin
        sf_b = (300 + 4*sf_l) * LW;
        i_fetch(A(sf_b)); i_fetch(A(sf_b + 1));
        fence_i;
        sf_seq_i(sf_b); i_wait_idle;
        sf_b = sf_b + 2*LW;
        i_fetch(A(sf_b));
        inv_all(0);
        sf_seq_i(sf_b); i_wait_idle;
        i_fetch(A(sf_b + 8*LW));
        d_store(A(sf_b + 8*LW + 3), 3'd2, $random(tseed), SBA);
        sf_seq_i(sf_b + 8*LW); i_wait_idle; d_wait_idle; wait_wbuf_empty;
        i_fetch(A(sf_b + 12*LW));
        apb_wr(0, SF_MADDR, A(sf_b + 12*LW)); apb_wr(0, SF_MSIZE, 4*LW); apb_wr(0, SF_MCMD, 32'h1);
        sf_seq_i(sf_b + 12*LW); i_wait_idle;
    end

    // D.
    for (sf_l = 0; sf_l < 8; sf_l = sf_l + 1) begin
        sf_b = 4096 + (400 + 3*sf_l) * LW;
        d_load(A(sf_b + 16*LW), 3'd2); d_wait_idle;
        d_load(A(sf_b), 3'd2);
        d_store(A(sf_b + 1 + (sf_l % (LW - 1))), 3'd2, $random(tseed), HART_D);     // the line being filled
        d_load(A(sf_b + 16*LW), 3'd2);
        d_store(A(sf_b + 16*LW + 1), 3'd2, $random(tseed), HART_D);                // another line
        for (sf_k = 0; sf_k < LW; sf_k = sf_k + 1) d_load(A(sf_b + sf_k), 3'd2);
        d_wait_idle;
    end
    wait_wbuf_empty;

    // E.
    for (sf_l = 0; sf_l < 4; sf_l = sf_l + 1) begin
        sf_b = (500 + 3*sf_l) * LW;
        i_fetch(A(sf_b)); i_fetch(A(sf_b + 1));
        d_load(A(4096 + sf_b), 3'd2);
        repeat (3 + 2*sf_l) @(posedge hclk);
        hart_reset_pulse(2);
        i_wait_idle; d_wait_idle;
        wait_ready;
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        sf_seq_i(sf_b); i_wait_idle;
    end

    // F.
    for (sf_j = 0; sf_j < 4; sf_j = sf_j + 1) begin
        fork
            i_rand(250, 0, 6144, 15, 5, 10);
            d_rand(150, 4096, 12288, 45, 5, 10);
        join
        i_wait_idle; d_wait_idle;
    end
    wait_wbuf_empty;

    if ((`FS_ON != 0) && (n_stream[0] == 0 || n_stream[1] == 0))
        `TB_ERR(("ERROR stream_fill: FS_EN = 1, but %0d I / %0d D reads served from the fill buffer", n_stream[0], n_stream[1]))
    if ((`FS_ON == 0) && (n_stream[0] + n_stream[1] != 0))
        `TB_ERR(("ERROR stream_fill: FS_EN = 0, but %0d reads served from a fill under way", n_stream[0] + n_stream[1]))
    $display(" stream_fill: %0d I / %0d D reads served from the fill buffer", n_stream[0], n_stream[1]);
    stimulus_done = 1'b1;
end
