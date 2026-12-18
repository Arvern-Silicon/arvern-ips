// prefetch (FEAT register, PREFETCH on the I side, *Prefetch* in the doc): with
// FEAT.PF_EN a fetch miss on the line after the previous fill's (a stream), and
// the first use of a prefetched line, prefetch the next line into the cache
// through the fill buffer (the D side: d_prefetch).
//   A. sequential fetches through 48 missing lines, slower than memory delivers
//      a line: PF_EN = 0, a demand fill per line and no prefetch; PF_EN = 1, at
//      most a quarter of the lines demand-filled, the rest prefetched, one
//      request per prefetch fill
//   B. the same lines again, all resident: no prefetch (the candidate's tags
//      are read first)
//   C. (each miss on L after a miss on L-1: a stream)
//      a miss on L, then fetches of L+1 while its prefetch words arrive, from
//      before the prefetch starts to after it ends (the bench checks every word
//      and the residency); then a miss on L, a jump elsewhere and back; then a
//      line X used twice (with micro-tags: it enters one), a miss on L whose
//      next line shares X's set, so the prefetch may evict X, and X fetched
//      again (no micro-tag may still name the evicted line); then X used once
//      (a fill: in no micro-tag), the miss on L, and X fetched again at every
//      cycle offset, so the prefetch may evict X while its tags are compared;
//      then misses on isolated lines (none after the previous fill's): no prefetch
//   D. random fetches with discard notices, FENCE.I, INV_ALL and PF_EN toggles
//      at random times, D traffic alongside; an SBA store (snoop) after each round
//   E. (native back end) a prefetch fill killed (INV_ALL) while its request is still offered,
//      then a miss: one read at a time (the bench checks no read is offered with words owed)
// CNT_PF / CNT_PF_USE (cleared first) against the bench's counts of prefetch
// fills and first uses of a table line, at the end of A, B and C;
// hpm_event_o with HPM_SEL = 5 (prefetch fill started) in A, 6 (first use) in C
integer pf_k, pf_j, pf_l, pf_f0, pf_p0, pf_r0;
reg     pf_run;
reg     [31:0] pf_r;
localparam [7:0] R_CPF = 8'h34, R_CPU = 8'h38;
integer pf_c0, pf_u0, pf_h0, pf_e0;
localparam integer PF_NB = (I_SETS * WAYS / 2 < 32) ? I_SETS * WAYS / 2 : 32;   // B: lines walked again

task pf_cnt_check;                                  // the two counters against the bench since the clear
    begin
        // (a candidate still waiting starts a prefetch later: wait for none)
        while ((u_icache.u_core.pf_clk === 1'b1) || (u_icache.u_core.fb_v === 1'b1)) @(posedge hclk);
        repeat (4) @(posedge hclk);
        apb_rd_check(0, R_CPF, n_ipf - pf_c0,     32'hFFFF_FFFF);
        apb_rd_check(0, R_CPU, n_ipf_use - pf_u0, 32'hFFFF_FFFF);
    end
endtask

task pf_walk;                                       // every word of lines l0 .. l0+n-1
    input integer l0;
    input integer n;
    integer       k;
    begin
        for (k = 0; k < n * LW; k = k + 1) i_fetch(A(l0 * LW + k));
        i_wait_idle;
        repeat (60) @(posedge hclk);
    end
endtask

initial begin
    if (!PF_I || (`FS_ON == 0)) begin                // (FS_EN = 0: no prefetch)
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
        pf_run = 1'b0;
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        i_idle_pct = (LW == 4) ? 88 : 75;               // about the same cycles per line for every LW
        apb_wr(0, R_CPF, 32'h0); apb_wr(0, R_CPU, 32'h0);
        pf_c0 = n_ipf; pf_u0 = n_ipf_use;
        apb_wr(0, R_CTRL, 32'h0000_0051);                   // EN, HPM_SEL = 5
        pf_h0 = n_hpm[0]; pf_e0 = n_ipf;
        // A.
        for (pf_l = 0; pf_l < 2; pf_l = pf_l + 1) begin
            i_pf_set(pf_l == 1);
            pf_f0 = n_fill[0]; pf_p0 = n_ipf; pf_r0 = n_ipf_req;
            pf_walk(256 + 64 * pf_l, 48);
            if (pf_l == 0) begin
                if ((n_fill[0] - pf_f0 != 48) || (n_ipf != pf_p0))
                    `TB_ERR(("ERROR prefetch: PF_EN = 0, %0d demand fills (48 lines), %0d prefetches", n_fill[0] - pf_f0, n_ipf - pf_p0))
            end else if ((n_fill[0] - pf_f0 > 12) || (n_ipf - pf_p0 < 36) || (n_ipf_req - pf_r0 != n_ipf - pf_p0))
                `TB_ERR(("ERROR prefetch: PF_EN = 1, %0d demand fills and %0d prefetches (%0d requests) for 48 lines",
                         n_fill[0] - pf_f0, n_ipf - pf_p0, n_ipf_req - pf_r0))
        end
        repeat (4) @(posedge hclk);
        if (n_hpm[0] - pf_h0 != n_ipf - pf_e0)
            `TB_ERR(("ERROR prefetch: %0d HPM pulses (HPM_SEL = 5) for %0d prefetch fills", n_hpm[0] - pf_h0, n_ipf - pf_e0))
        pf_cnt_check;
        // B. (the last lines of A's second walk, all resident)
        pf_f0 = n_fill[0]; pf_p0 = n_ipf;
        pf_walk(368 - PF_NB, PF_NB);
        if ((n_fill[0] != pf_f0) || (n_ipf - pf_p0 > 1))
            `TB_ERR(("ERROR prefetch: resident lines: %0d demand fills, %0d prefetches", n_fill[0] - pf_f0, n_ipf - pf_p0))
        pf_cnt_check;

        // C.
        i_idle_pct = 0;
        apb_wr(0, R_CTRL, 32'h0000_0061);                   // EN, HPM_SEL = 6
        pf_h0 = n_hpm[0]; pf_e0 = n_ipf_use;
        for (pf_k = 0; pf_k < 16; pf_k = pf_k + 1) begin
            pf_l = 1200 + 3 * pf_k;
            i_fetch(A((pf_l - 1) * LW));                    // miss on L-1, then on L: a stream
            i_wait_idle;
            i_fetch(A(pf_l * LW));                          // miss: prefetch of line pf_l + 1
            i_wait_idle;
            repeat (1 + pf_k * (LW / 2)) @(posedge hclk);   // before the prefetch starts .. after it ends
            for (pf_j = 0; pf_j < LW; pf_j = pf_j + 1) i_fetch(A((pf_l + 1) * LW + ((pf_j + pf_k) % LW)));
            i_wait_idle;
        end
        for (pf_k = 0; pf_k < 8; pf_k = pf_k + 1) begin
            pf_l = 1500 + 4 * pf_k;
            i_fetch(A((pf_l - 1) * LW));
            i_wait_idle;
            i_fetch(A(pf_l * LW));
            i_fetch(A((pf_l + 40) * LW + (pf_k % LW)));     // elsewhere, while the prefetch may run
            i_wait_idle;
            for (pf_j = 0; pf_j < LW; pf_j = pf_j + 1) i_fetch(A((pf_l + 1) * LW + pf_j));
            i_wait_idle;
            repeat (40) @(posedge hclk);
        end
        for (pf_k = 0; pf_k < 16; pf_k = pf_k + 1) begin
            pf_l = 1800 + 2 * I_SETS * pf_k;
            for (pf_j = 0; pf_j < 2; pf_j = pf_j + 1) begin  // (the second a hit from the tag RAM)
                i_fetch(A((pf_l + 1 + I_SETS) * LW + (pf_k % LW)));
                i_wait_idle;
                repeat (3 * LW) @(posedge hclk);
            end
            i_fetch(A((pf_l - 1) * LW));
            i_wait_idle;
            i_fetch(A(pf_l * LW));
            i_wait_idle;
            repeat (pf_k * 4) @(posedge hclk);
            for (pf_j = 0; pf_j < LW; pf_j = pf_j + 1) i_fetch(A((pf_l + 1 + I_SETS) * LW + pf_j));
            i_wait_idle;
            repeat (40) @(posedge hclk);
        end
        for (pf_k = 0; pf_k < 3 * LW + 24; pf_k = pf_k + 1) begin
            pf_l = 1800 + 2 * I_SETS * (pf_k % 16) + 3;
            i_fetch(A((pf_l + 1 + I_SETS) * LW));
            i_wait_idle;
            repeat (3 * LW) @(posedge hclk);
            i_fetch(A((pf_l - 1) * LW));
            i_wait_idle;
            i_fetch(A(pf_l * LW));
            i_wait_idle;
            repeat (pf_k) @(posedge hclk);
            for (pf_j = 0; pf_j < 2 * LW; pf_j = pf_j + 1) i_fetch(A((pf_l + 1 + I_SETS) * LW + (pf_j % LW)));
            i_wait_idle;
            repeat (40) @(posedge hclk);
        end
        repeat (4) @(posedge hclk);
        if (n_hpm[0] - pf_h0 != n_ipf_use - pf_e0)
            `TB_ERR(("ERROR prefetch: %0d HPM pulses (HPM_SEL = 6) for %0d first uses", n_hpm[0] - pf_h0, n_ipf_use - pf_e0))
        if (n_ipf_use == pf_e0) `TB_ERR(("ERROR prefetch: no prefetched line used in C"))
        // isolated misses (lines 7 apart): no prefetch
        pf_p0 = n_ipf;
        for (pf_k = 0; pf_k < 8; pf_k = pf_k + 1) begin
            i_fetch(A((2600 + 7 * pf_k) * LW));
            i_wait_idle;
            repeat (40) @(posedge hclk);
        end
        if (n_ipf != pf_p0) `TB_ERR(("ERROR prefetch: %0d prefetches after isolated misses", n_ipf - pf_p0))
        pf_cnt_check;
        apb_wr(0, R_CTRL, 32'h0000_0001);

        // D.
        for (pf_l = 0; pf_l < 4; pf_l = pf_l + 1) begin
            i_idle_pct = 10 + 15 * pf_l;
            pf_run = 1'b1;
            fork
                begin
                    fork
                        i_rand(600, 0, (pf_l % 2) ? 64 * LW : 512 * LW, 10, 5, 5);
                        d_rand(150, 4096 * LW, 512 * LW, 40, 5, 5);
                    join
                    i_wait_idle; d_wait_idle;
                    pf_run = 1'b0;
                end
                while (pf_run) begin
                    repeat (1 + ($random(tseed) & 63)) @(posedge hclk);
                    pf_r = $random(tseed);
                    if (pf_r[7:4] == 4'd0) inv_all(0);
                    else if (pf_r[7:4] == 4'd1) fence_i;
                    else i_pf_set(pf_r[0] | pf_r[2]);
                end
            join
            d_store(A(($random(tseed) & 63) * LW), 3'd2, $random(tseed), SBA);   // a snoop
            d_wait_idle; wait_wbuf_empty;
        end
        i_pf_set(1'b1);
`ifdef BACKEND_NATIVE
        // E. a prefetch fill killed while its request is still offered (the back end not accepting),
        // then a miss: the miss's request waits for the offered prefetch request (one read at a time)
        for (pf_k = 0; pf_k < 16; pf_k = pf_k + 1) begin
            i_wait_idle; d_wait_idle;
            u_nat.acc_pct = 70;
            i_fetch(A((1999 + 37 * pf_k) * LW));        // a miss on L-1, then on L: a stream
            i_wait_idle;
            i_fetch(A((2000 + 37 * pf_k) * LW));
            while (u_icache.u_core.pf_start !== 1'b1) @(posedge hclk);
            #1 u_nat.acc_pct = 0;
            repeat (2) @(posedge hclk);
            inv_all(0);                             // (not FENCE.I: it waits for the D side, which needs the back end)
            i_fetch(A((3000 + 41 * pf_k) * LW));
            repeat (8 + pf_k) @(posedge hclk);
            u_nat.acc_pct = 70;
            i_wait_idle;
        end
`endif
        stimulus_done = 1'b1;
    end
end
