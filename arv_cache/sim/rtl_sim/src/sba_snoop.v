// sba_snoop: stores from the debug SBA tag (hmaster 9, spec_arv_cache 6.6).
// The observer checks, always: one snoop_valid_o pulse per SBA store (hit or
// miss in the D-cache, any size) with its word address, none for other tags
// or for loads, and the pulse before wbuf_empty_o reports the store drained.
//   A. code resident in the I-cache, an SBA store to it: once wbuf_empty_o is
//      1, the fetch returns the new word, without FENCE.I
//   B. hart stores (hmaster 1): no snoop
//   C. byte / halfword SBA stores, an SBA store hitting a D-resident line
//      (the line is updated), SBA loads (no snoop)
//   D. [snoop-vs-drain] fetches of the snooped line keep running while the
//      SBA store drains (with the native back end, writes are slowed down):
//      once drained, the fetch must still return the new word, i.e. a fill
//      started before the store reached memory must not leave stale data
//      valid.
//   E. random SBA and hart stores into the code region among fetches
integer sn_k, sn_j, sn_n0;
reg  [31:0] sn_v;
initial begin
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0; d_idle_pct = 0;

    // A.
    for (sn_k = 0; sn_k < 4*LW; sn_k = sn_k + 1) i_fetch(A(512 + sn_k));
    i_wait_idle;
    for (sn_k = 0; sn_k < 4; sn_k = sn_k + 1) begin
        sn_n0 = n_snoop;
        sn_v  = 32'h5ba0_0000 + sn_k;
        d_store(A(512 + sn_k*LW + 2), 3'd2, sn_v, SBA);
        d_wait_idle;
        wait_wbuf_empty;
        repeat (2) @(posedge hclk);          // the pulse may share the empty flag's cycle
        if (n_snoop != sn_n0 + 1) `TB_ERR(("ERROR sba_snoop: %0d snoop pulses for one SBA store", n_snoop - sn_n0))
        i_fetch_exp(A(512 + sn_k*LW + 2), sn_v);
        i_wait_idle;
    end

    // B.
    sn_n0 = n_snoop;
    for (sn_k = 0; sn_k < 8; sn_k = sn_k + 1) d_store(A(600 + sn_k), 3'd2, $random(tseed), HART_D);
    d_wait_idle;
    wait_wbuf_empty;
    repeat (2) @(posedge hclk);              // the pulse may share the empty flag's cycle
    if (n_snoop != sn_n0) `TB_ERR(("ERROR sba_snoop: hart stores raised %0d snoop pulses", n_snoop - sn_n0))

    // C.
    sn_n0 = n_snoop;
    d_store(A(700) | 32'd1, 3'd0, 32'h0000_7700, SBA);
    d_store(A(701) | 32'd2, 3'd1, 32'h1234_0000, SBA);
    for (sn_k = 0; sn_k < 4; sn_k = sn_k + 1) d_push_x(A(702 + sn_k), 1'b0, 3'd2, 32'h0, SBA, 1'b0, 32'h0, 1);
    for (sn_k = 0; sn_k < LW; sn_k = sn_k + 1) d_load(A(9000 + sn_k), 3'd2);
    d_store(A(9001), 3'd2, 32'h5ba5_5ba5, SBA);
    d_load_exp(A(9001), 3'd2, 32'h5ba5_5ba5);
    d_wait_idle;
    wait_wbuf_empty;
    repeat (2) @(posedge hclk);              // the pulse may share the empty flag's cycle
    if (n_snoop != sn_n0 + 3) `TB_ERR(("ERROR sba_snoop: %0d snoop pulses for 3 SBA stores", n_snoop - sn_n0))
    i_fetch_exp(A(700), shadow[700]);
    i_fetch_exp(A(701), shadow[701]);
    i_wait_idle;

    // D.
    for (sn_k = 0; sn_k < 8; sn_k = sn_k + 1) begin
        for (sn_j = 0; sn_j < LW; sn_j = sn_j + 1) i_fetch(A(800 + sn_k*LW + sn_j));
        i_wait_idle;
        sn_v = 32'hd00d_0000 + sn_k;
`ifdef BACKEND_NATIVE
        u_nat.acc_pct = 10;
`endif
        fork
            d_store(A(800 + sn_k*LW + 1), 3'd2, sn_v, SBA);
            begin
                repeat (sn_k % 3) tick;
                for (sn_j = 0; sn_j < 12; sn_j = sn_j + 1) i_fetch(A(800 + sn_k*LW + (sn_j % LW)));
            end
        join
        i_wait_idle; d_wait_idle;
        wait_wbuf_empty;
`ifdef BACKEND_NATIVE
        u_nat.acc_pct = 70;
`endif
        repeat (4) tick;
        i_push_x(A(800 + sn_k*LW + 1), FETCH, -1, 1'b1, sn_v, 1, 1);
        i_wait_idle;
    end

    // E.
    fork
        i_rand(400, 0, 1024, 10, 0, 0);
        d_rand(300, 0, 1024, 50, 30, 0);
    join
    i_wait_idle; d_wait_idle;
    fence_w;
    if (n_snoop < 20) `TB_ERR(("ERROR sba_snoop: only %0d snoop pulses", n_snoop))
    stimulus_done = 1'b1;
end
