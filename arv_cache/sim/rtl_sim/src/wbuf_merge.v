// wbuf_merge (native back end): write-buffer
// merging (spec 6.1). With the memory port stalled, a store to the word of the
// youngest entry (not the head, which may be on the port) merges into it: one
// store then four byte stores to another word reach memory as two words. A
// snooped (SBA) store never merges and no store merges into a snooped entry:
// each stays its own word. Read-back is exact after every phase. (A store to a
// full buffer waits even when it would merge: HREADYOUT is the registered
// not-full flag, so each phase stays within the depth.) Write-back builds run
// the phases with the D-cache disabled (uncached stores are buffered; a hart
// store would first need its line filled) and skip the resident-line phase.
`ifndef BACKEND_NATIVE
initial begin
    test_skipped  = 1'b1;
    stimulus_done = 1'b1;
end
`else
integer wm_w0, wm_k;

task wm_release;                                    // let the buffer drain, count its words
    input integer exp;
    input integer ph;
    begin
        wm_w0 = n_wr_words;
        u_nat.acc_pct = 100;
        wait (u_dcache.wbuf_empty_o === 1'b1);
        repeat (4) @(posedge hclk);
        if (n_wr_words - wm_w0 != exp)
            `TB_ERR(("ERROR wbuf_merge phase %0d: %0d memory write words, expected %0d", ph, n_wr_words - wm_w0, exp))
    end
endtask

initial begin
    if (1'b0) begin                                 // (the write buffer has 4 entries)
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
        cache_en(0, 1'b1); cache_en(1, WB_POSSIBLE ? 1'b0 : 1'b1);
        d_idle_pct = 0;
        u_nat.acc_pct = 100; u_nat.wacc_pct = 100;
        // phase 1: head + one entry merging four byte stores
        @(posedge hclk); u_nat.acc_pct = 0;
        d_store(A(9000), 3'd2, 32'h1111_1111, HART_D);
        for (wm_k = 0; wm_k < 4; wm_k = wm_k + 1) d_store(A(9001) + wm_k, 3'd0, 32'h0101_0101 * (wm_k + 2), HART_D);
        d_wait_idle;
        wm_release(2, 1);
        d_load(A(9000), 3'd2); d_load(A(9001), 3'd2); d_wait_idle;
        // phase 2: two snooped stores to one word stay separate
        begin
            @(posedge hclk); u_nat.acc_pct = 0;
            d_store(A(9100), 3'd2, 32'h2222_2222, HART_D);
            d_store(A(9101),     3'd0, 32'h0000_0033, SBA);
            d_store(A(9101) + 1, 3'd0, 32'h0000_4400, SBA);
            d_wait_idle;
            wm_release(3, 2);
            // phase 3: a hart store after a snooped one to the same word
            @(posedge hclk); u_nat.acc_pct = 0;
            d_store(A(9200), 3'd2, 32'h5555_5555, HART_D);
            d_store(A(9201),     3'd0, 32'h0000_0066, SBA);
            d_store(A(9201) + 1, 3'd0, 32'h0000_7700, HART_D);
            d_wait_idle;
            wm_release(3, 3);
            d_load(A(9100), 3'd2); d_load(A(9101), 3'd2); d_load(A(9200), 3'd2); d_load(A(9201), 3'd2); d_wait_idle;
        end
        // phase 4 (write-through): stores merge into a resident line's word, then read-back
        if (!WB_POSSIBLE) begin
        for (wm_k = 0; wm_k < LW; wm_k = wm_k + 1) d_load(A(9300 + wm_k), 3'd2);
        d_wait_idle;
        @(posedge hclk); u_nat.acc_pct = 0;
        d_store(A(9300), 3'd2, 32'h8888_8888, HART_D);
        d_store(A(9301), 3'd1, 32'h0000_9999, HART_D);
        d_store(A(9301) + 2, 3'd1, 32'hAAAA_0000, HART_D);
        d_wait_idle;
        d_load(A(9301), 3'd2); d_wait_idle;                  // a hit: the line holds the merged word
        wm_release(2, 4);
        d_load(A(9301), 3'd2); d_wait_idle;
        end
        stimulus_done = 1'b1;
    end
end
`endif
