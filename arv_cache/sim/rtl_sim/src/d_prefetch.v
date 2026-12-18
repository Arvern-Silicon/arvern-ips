// d_prefetch (FEAT register, D_PREFETCH, *Misses* in the doc):
// with FEAT.DP_EN a load miss, and the first use of a prefetched line, prefetch
// the next line into the cache through the fill buffer.
//   A. sequential loads through 48 missing lines, one stream, then two
//      interleaved, slower than memory delivers a line (a walk faster than
//      that is memory-bound: its next miss always comes first): DP_EN = 0, a
//      demand fill per line and no prefetch; DP_EN = 1, at most a quarter of
//      the lines demand-filled, the rest prefetched
//   B. loads of every other line (no prefetch ever used): about one prefetch
//      per miss
//   C. a store to the line being prefetched and loads of it while its words
//      arrive (word, half, byte; the bench checks each against the model);
//      an uncached window over the next line (UC_WINDOWS): never prefetched;
//      a miss on L, its next line's tags read during the fill, then a demand
//      miss on that next line before the prefetch starts (the line committed by
//      the demand fill: no second fill of it; the bench checks residency)
//   D. random hit / miss traffic with stores, SBA stores, INV_ALL and fence_i
//      while DP_EN toggles at random times
//   F. a prefetch fill starting in the cycle of a load hit in its set, at every offset: both replacement uses
//      (the hit the more recent); the set filled further and reloaded (residency checked)
//   G. a load or store to the next line at every offset after a miss, some in the cycle its prefetch starts
//      (registered on the buffered line: the word from the buffer, a store after the commit)
//   E. (native back end) a prefetch fill killed (INV_ALL) while its request is still offered, then a
//      miss: one read at a time
// CNT_DPF / CNT_DPF_USE (cleared first) against the bench's counts of prefetch
// fills and first uses of a table line, at the end of A, B, C and D;
// hpm_event_o with HPM_SEL = 5 (prefetch fill started) in A, 6 (first use) in C
integer dp_k, dp_j, dp_l, dp_f0, dp_p0, dp_r0;
integer dp_g = 0;                                   // address phases on the candidate line in a start cycle
always @(posedge hclk) if ((u_dcache.u_core.aph === 1'b1) && (u_dcache.u_core.pf_on_a === 1'b1)) dp_g = dp_g + 1;
reg     dp_run;
reg     [31:0] dp_r, dp_a;
localparam DP_B = (`D_PREFETCH != 0) && (`FS_ON != 0);   // (FS_EN = 0: no prefetch)
localparam [7:0] R_WIN = 8'h40, R_CDPF = 8'h34, R_CDPU = 8'h38;
integer dp_c0, dp_u0, dp_h0, dp_e0;

task dp_cnt_check;                                  // the two counters against the bench since the clear
    input integer ph;
    begin
        // (a candidate still waiting starts a prefetch later: wait for none)
        while ((u_dcache.u_core.pf_clk === 1'b1) || (u_dcache.u_core.fb_v === 1'b1)) @(posedge hclk);
        repeat (4) @(posedge hclk);
        apb_rd_check(1, R_CDPF, n_dpf - dp_c0,     32'hFFFF_FFFF);
        apb_rd_check(1, R_CDPU, n_dpf_use - dp_u0, 32'hFFFF_FFFF);
    end
endtask

task dp_set;                                        // FEAT DP_EN, the other bits as the tests set them
    input dp;
    begin
        apb_wr(1, R_FEAT, {29'h0, dp, (`PY_ON != 0), (`FS_ON != 0)});
    end
endtask

task dp_walk;                                       // every word of lines l0 .. l0+n-1, s streams interleaved
    input integer l0;
    input integer n;
    input integer s;
    integer       k, j, t;
    begin
        for (k = 0; k < n / s; k = k + 1)
            for (j = 0; j < LW; j = j + 1)
                for (t = 0; t < s; t = t + 1)
                    d_load(A((l0 + t * (n / s) + k) * LW + j), 3'd2);
        d_wait_idle;
        repeat (60) @(posedge hclk);
    end
endtask

initial begin
    if (!DP_B) begin
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
        dp_run = 1'b0;
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        i_idle_pct = 0; d_idle_pct = (LW == 4) ? 88 : 75;    // about the same cycles per line for every LW
        apb_wr(1, R_CDPF, 32'h0); apb_wr(1, R_CDPU, 32'h0);
        dp_c0 = n_dpf; dp_u0 = n_dpf_use;
        apb_wr(1, R_CTRL, 32'h0000_0051);                   // EN, HPM_SEL = 5
        dp_h0 = n_hpm[1]; dp_e0 = n_dpf;
        // A.
        for (dp_l = 0; dp_l < 4; dp_l = dp_l + 1) begin
            dp_set(dp_l >= 2);
            dp_f0 = n_fill[1]; dp_p0 = n_dpf; dp_r0 = n_dpf_req;
            dp_walk(256 + 64 * dp_l, 48, (dp_l % 2) ? 2 : 1);
            if (dp_l < 2) begin
                if ((n_fill[1] - dp_f0 != 48) || (n_dpf != dp_p0))
                    `TB_ERR(("ERROR d_prefetch: DP_EN = 0, %0d demand fills (48 lines), %0d prefetches", n_fill[1] - dp_f0, n_dpf - dp_p0))
            end else if ((n_fill[1] - dp_f0 > 12) || (n_dpf - dp_p0 < 36) || (n_dpf_req - dp_r0 != n_dpf - dp_p0))
                `TB_ERR(("ERROR d_prefetch: DP_EN = 1, %0d demand fills and %0d prefetches (%0d requests) for 48 lines (%0d streams)",
                         n_fill[1] - dp_f0, n_dpf - dp_p0, n_dpf_req - dp_r0, (dp_l % 2) ? 2 : 1))
        end
        repeat (4) @(posedge hclk);
        if (n_hpm[1] - dp_h0 != n_dpf - dp_e0)
            `TB_ERR(("ERROR d_prefetch: %0d HPM pulses (HPM_SEL = 5) for %0d prefetch fills", n_hpm[1] - dp_h0, n_dpf - dp_e0))
        dp_cnt_check(0);
        // B.
        dp_set(1'b1);
        inv_all(1);
        repeat (4) @(posedge hclk);
        dp_f0 = n_fill[1]; dp_p0 = n_dpf;
        for (dp_k = 0; dp_k < 128; dp_k = dp_k + 1) begin
            d_load(A((640 + 2 * dp_k) * LW), 3'd2);
            d_wait_idle;
            repeat (30) @(posedge hclk);
        end
        if (n_dpf - dp_p0 < 120)
            `TB_ERR(("ERROR d_prefetch: %0d prefetches for 128 misses", n_dpf - dp_p0))
        dp_cnt_check(1);

        // C.
        d_idle_pct = 30;
        dp_set(1'b1);
        apb_wr(1, R_CTRL, 32'h0000_0061);                   // EN, HPM_SEL = 6
        dp_h0 = n_hpm[1]; dp_e0 = n_dpf_use;
        for (dp_k = 0; dp_k < 12; dp_k = dp_k + 1) begin
            dp_l = 1200 + 3 * dp_k;
            d_load(A(dp_l * LW), 3'd2);                  // miss: prefetch of line dp_l + 1
            d_wait_idle;
            repeat (2 + dp_k * (LW / 2)) @(posedge hclk);   // before the prefetch starts .. after it ends
            dp_r = $random(tseed);
            dp_a = A((dp_l + 1) * LW + (dp_r[7:4] % LW));
            if (dp_k % 3 == 1) dp_a[1] = dp_r[0];
            if (dp_k % 3 == 2) dp_a[1:0] = dp_r[1:0];
            if (dp_k % 2) d_store(dp_a, (dp_k % 3 == 0) ? 3'd2 : ((dp_k % 3 == 1) ? 3'd1 : 3'd0), $random(tseed), HART_D);
            for (dp_j = 0; dp_j < LW; dp_j = dp_j + 1) d_load(A((dp_l + 1) * LW + ((dp_j + dp_k) % LW)), (dp_j % 3 == 0) ? 3'd2 : 3'd0);
            d_wait_idle;
        end
        d_idle_pct = 0;
        for (dp_k = 0; dp_k < 16; dp_k = dp_k + 1) begin
            dp_l = 1500 + 4 * dp_k;
            d_load(A(dp_l * LW), 3'd2);
            d_wait_idle;
            repeat (1 + (dp_k % 4)) @(posedge hclk);
            for (dp_j = 0; dp_j < 2 * LW; dp_j = dp_j + 1) d_load(A((dp_l + 1) * LW + (dp_j % LW)), 3'd2);
            d_wait_idle;
            repeat (40) @(posedge hclk);
        end
        d_idle_pct = 30;
        repeat (4) @(posedge hclk);
        if (n_hpm[1] - dp_h0 != n_dpf_use - dp_e0)
            `TB_ERR(("ERROR d_prefetch: %0d HPM pulses (HPM_SEL = 6) for %0d first uses", n_hpm[1] - dp_h0, n_dpf_use - dp_e0))
        if (n_dpf_use == dp_e0) `TB_ERR(("ERROR d_prefetch: no prefetched line used in C"))
        dp_cnt_check(2);
        if (`UC_WINDOWS > 0) begin
            apb_wr(1, R_WIN + 8'h0, A(1400 * LW) & ~32'h1F);
            apb_wr(1, R_WIN + 8'h4, {19'h0, 5'd5, 7'h0, 1'b1});   // 32 bytes: inside line 1400
            dp_p0 = n_dpf;
            for (dp_k = 0; dp_k < LW; dp_k = dp_k + 1) d_load(A(1399 * LW + dp_k), 3'd2);
            d_wait_idle;
            repeat (60) @(posedge hclk);
            if (n_dpf != dp_p0) `TB_ERR(("ERROR d_prefetch: the line under an uncached window was prefetched"))
            apb_wr(1, R_WIN + 8'h4, 32'h0);
        end

        // D.
        for (dp_l = 0; dp_l < 4; dp_l = dp_l + 1) begin
            d_idle_pct = 10 + 10 * dp_l;
            dp_run = 1'b1;
            fork
                begin
                    d_rand(500, 2048, (dp_l % 2) ? 64 * LW : 512 * LW, 30, 10, 5);
                    d_wait_idle;
                    dp_run = 1'b0;
                end
                while (dp_run) begin
                    repeat (1 + ($random(tseed) & 63)) @(posedge hclk);
                    dp_r = $random(tseed);
                    if (dp_r[7:4] == 4'd0) inv_all(1);
                    else dp_set(dp_r[0] | dp_r[2]);
                end
            join
            if (dp_l == 2) fence_i;
        end
        dp_cnt_check(3);
        // F. a prefetch fill starting in the cycle of a load hit in its set: both are replacement uses (the hit
        // the more recent); the set is then filled further and reloaded (the bench checks every residency)
        if ((WAYS > 1) && (NL / D_SETS >= WAYS + 4)) begin       // (the region holds WAYS + 3 lines of a set)
            dp_set(1'b1);
            for (dp_k = 0; dp_k < 31; dp_k = dp_k + 1) begin
                // L: its next line L + 1 is prefetched; L + 1 + j * D_SETS (j = 1 .. WAYS + 2) share its set
                dp_l = (dp_k % (NL / D_SETS - WAYS - 3)) * D_SETS + ((5 * dp_k) % (D_SETS - 1));
                for (dp_j = 1; dp_j <= WAYS; dp_j = dp_j + 1) d_load(A((dp_l + 1 + dp_j * D_SETS) * LW), 3'd2);
                d_wait_idle; repeat (3 * LW) @(posedge hclk);
                for (dp_j = WAYS; dp_j >= 1; dp_j = dp_j - 1) d_load(A((dp_l + 1 + dp_j * D_SETS) * LW + 1), 3'd2);
                d_wait_idle;
                d_load(A(dp_l * LW), 3'd2);                 // miss on L: L + 1 prefetched into the set
                repeat (dp_k) @(posedge hclk);
                d_load(A((dp_l + 1 + WAYS * D_SETS) * LW + 2), 3'd2);   // a hit in the set, at offset dp_k
                d_wait_idle; repeat (3 * LW) @(posedge hclk);
                for (dp_j = WAYS + 1; dp_j <= WAYS + 2; dp_j = dp_j + 1) begin
                    d_load(A((dp_l + 1 + dp_j * D_SETS) * LW), 3'd2);
                    d_wait_idle; repeat (3 * LW) @(posedge hclk);
                end
                for (dp_j = 1; dp_j <= WAYS + 2; dp_j = dp_j + 1) d_load(A((dp_l + 1 + dp_j * D_SETS) * LW + 3), 3'd2);
                d_load(A((dp_l + 1) * LW + 3), 3'd2);
                d_wait_idle;
            end
        end
        // G. a load or store to the next line at every offset after a miss: some land in the cycle its prefetch
        // starts (on the buffered line from then: the word from the buffer, a store after the commit)
        dp_set(1'b1);
        for (dp_k = 0; dp_k < 4 * LW + 16; dp_k = dp_k + 1) begin
            inv_all(1);
            while (u_dcache.maint_busy !== 1'b0) @(posedge hclk);
            dp_l = (5000 + 7 * dp_k) % (NL - 2);
            d_load(A(dp_l * LW), 3'd2);
            repeat (dp_k) @(posedge hclk);
            if (dp_k % 2) d_store(A((dp_l + 1) * LW + (dp_k % LW)), 3'd2, 32'h6700_0000 + dp_k, HART_D);
            else          d_load (A((dp_l + 1) * LW + (dp_k % LW)), 3'd2);
            d_wait_idle;
            d_load(A((dp_l + 1) * LW + (dp_k % LW)), 3'd2);
            d_load(A((dp_l + 1) * LW + ((dp_k + 3) % LW)), 3'd2);
            d_wait_idle;
        end
`ifdef BACKEND_NATIVE
        // E. a prefetch fill killed (INV_ALL) while its request is still offered, then a miss: the miss's
        // request waits for the offered prefetch request (one read at a time)
        dp_set(1'b1);
        for (dp_k = 0; dp_k < 16; dp_k = dp_k + 1) begin
            d_wait_idle;
            u_nat.acc_pct = 70;
            d_load(A((2000 + 37 * dp_k) * LW), 3'd2);
            while (u_dcache.u_core.pf_start !== 1'b1) @(posedge hclk);
            #1 u_nat.acc_pct = 0;
            repeat (2) @(posedge hclk);
            inv_all(1);
            d_load(A((3000 + 41 * dp_k) * LW), 3'd2);
            repeat (8 + dp_k) @(posedge hclk);
            u_nat.acc_pct = 70;
            d_wait_idle;
        end
`endif
        dp_set(`DP_ON != 0);
        $display(" d_prefetch: %0d address phases on the candidate line in a prefetch start cycle", dp_g);
        stimulus_done = 1'b1;
    end
end
