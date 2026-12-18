// park_yield (FEAT register, park yield, *Hits* in the doc): with FEAT.PY_EN a
// parked store-hit word yields the data RAM to the loads behind it.
//   A. PY_EN present only with HIT_MODE "LATE"; resets to 1
//      (the bench then sets it as PY_ON asks) and holds what is written
//   B. resident lines, store hit, load hit, load hit back to back (the word
//      parks at the end of the store's data phase and is written in the next
//      cycle, the second load's address phase): PY_EN = 0, that load re-reads
//      (S_RRD); PY_EN = 1, no re-read (REG: never one)
//   C. a load of a word whose store is still parked, 0-6 loads of other words
//      after it, word / half / byte stores; store, store, load; store, load,
//      store, load (same word); both PY_EN values (the bench checks every load)
//   D. random hit-heavy traffic, harts and SBA stores, while PY_EN toggles at
//      random times
integer py_k, py_j, py_s, py_l, py_n0, py_rrd;
reg     py_run, py_st13_q;
reg     [31:0] py_r;
localparam integer PY_B   = 2048;                   // region word of the test lines
localparam         PY_PRS = (D_HIT_MAXW == 0);
localparam         PY_FS  = (`FS_ON != 0);

initial begin py_rrd = 0; py_st13_q = 1'b0; end
always @(posedge hclk) begin                         // S_RRD entries
    if ((u_dcache.u_core.st === 4'd13) && !py_st13_q) py_rrd = py_rrd + 1;
    py_st13_q = (u_dcache.u_core.st === 4'd13);
end

task py_set;                                        // FEAT.PY_EN (FS_EN kept at 1)
    input en;
    begin
        apb_wr(1, R_FEAT, {28'h0, (`DP_ON != 0), (`DP_ON != 0), en, PY_FS});
    end
endtask

task py_resident;                                   // the test lines resident, fills over
    integer k;
    begin
        for (k = 0; k < 8 * LW; k = k + 1) d_load(A(PY_B + k), 3'd2);
        d_wait_idle;
        repeat (40) @(posedge hclk);
    end
endtask

task py_pairs;                                      // store hit, load hit, load hit, n times
    input integer n;
    integer       k;
    begin
        for (k = 0; k < n; k = k + 1) begin
            d_store(A(PY_B + (3 * k) % (8 * LW)), 3'd2, $random(tseed), HART_D);
            d_load(A(PY_B + (3 * k + 1) % (8 * LW)), 3'd2);
            d_load(A(PY_B + (3 * k + 2) % (8 * LW)), 3'd2);
        end
        d_wait_idle;
    end
endtask

task py_fwd;                                        // C. for one PY_EN value
    integer k, j, s;
    reg [31:0] a;
    begin
        for (s = 0; s < 3; s = s + 1)
            for (k = 0; k <= 6; k = k + 1) begin
                py_r = $random(tseed);
                a = A(PY_B + 4 * k + 1);
                if (s == 1) a[1] = py_r[0];
                if (s == 2) a[1:0] = py_r[1:0];
                d_store(a, (s == 0) ? 3'd2 : ((s == 1) ? 3'd1 : 3'd0), $random(tseed), HART_D);
                for (j = 0; j < k; j = j + 1) d_load(A(PY_B + 32 + j), 3'd2);
                d_load(A(PY_B + 4 * k + 1), 3'd2);
            end
        for (k = 0; k < 8; k = k + 1) begin
            d_store(A(PY_B + k), 3'd2, $random(tseed), HART_D);
            d_store(A(PY_B + k + 16), 3'd2, $random(tseed), HART_D);
            d_load(A(PY_B + k), 3'd2);
            d_load(A(PY_B + k + 16), 3'd0);
            d_store(A(PY_B + k + 8), 3'd1, $random(tseed), HART_D);
            d_load(A(PY_B + k + 40), 3'd2);
            d_store(A(PY_B + k + 8) | 32'h2, 3'd1, $random(tseed), HART_D);
            d_load(A(PY_B + k + 8), 3'd2);
        end
        d_wait_idle;
    end
endtask

initial begin
    wait_ready;
    py_run = 1'b0;
    // A.
    apb_rd_check(1, R_FEAT, {30'h0, PY_PRS && (`PY_ON != 0), PY_FS}, 32'h3);
    py_set(1'b1);
    apb_rd_check(1, R_FEAT, {30'h0, PY_PRS, PY_FS}, 32'h3);
    py_set(1'b0);
    apb_rd_check(1, R_FEAT, {30'h0, 1'b0, PY_FS}, 32'h3);

    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0; d_idle_pct = 0;
    // B.
    py_resident;
    py_n0 = py_rrd; py_pairs(32);
    if (D_HIT_MAXW != 0) begin
        if (py_rrd != py_n0) `TB_ERR(("ERROR park_yield: %0d re-reads with a registered hit", py_rrd - py_n0))
    end else if (py_rrd - py_n0 < 16)
        `TB_ERR(("ERROR park_yield: PY_EN = 0, only %0d re-reads in 32 store-load-load runs", py_rrd - py_n0))
    py_set(1'b1);
    py_resident;
    py_n0 = py_rrd; py_pairs(32);
    if (PY_PRS || (D_HIT_MAXW != 0)) begin
        if (py_rrd != py_n0) `TB_ERR(("ERROR park_yield: PY_EN = 1, %0d re-reads in 32 store-load-load runs", py_rrd - py_n0))
    end else if (py_rrd - py_n0 < 16)
        `TB_ERR(("ERROR park_yield: PY_EN absent, only %0d re-reads in 32 store-load-load runs", py_rrd - py_n0))

    // C.
    for (py_l = 0; py_l < 2; py_l = py_l + 1) begin
        py_set(py_l == 0);
        py_resident;
        py_fwd;
    end

    // D.
    for (py_l = 0; py_l < 4; py_l = py_l + 1) begin
        d_idle_pct = 8 * py_l;
        py_run = 1'b1;
        fork
            begin
                d_rand(400, PY_B, (py_l % 2) ? 8 * LW : 64 * LW, 45, 10, 5);
                d_wait_idle;
                py_run = 1'b0;
            end
            while (py_run) begin
                repeat (1 + ($random(tseed) & 31)) @(posedge hclk);
                py_r = $random(tseed);
                py_set(py_r[0]);
            end
        join
        if (py_l == 2) fence_i;
    end
    py_set(`PY_ON != 0);
    stimulus_done = 1'b1;
end
