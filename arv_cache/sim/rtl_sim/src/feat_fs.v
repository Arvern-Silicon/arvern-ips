// feat_fs (FEAT register, *Registers* in the doc): FEAT.FS_EN switches the
// streaming fill at run time.
//   A. read-back: every present bit resets to 1 (wait_ready checks it): FS_EN
//      (always present), D PY_EN (HIT_MODE "LATE"), PF_EN (PREFETCH)
//      on each side; each holds what is written (the bench
//      first sets them as the config asks) and hold what is written; every absent bit reads
//      0 (and the other bits always)
//   B. FS_EN = 0: sequential reads through missing lines fill blocking (no read
//      served from the line being filled); FS_EN = 1: they stream again
//   C. random traffic on both sides while FS_EN toggles at random times on each
//      side, mid-fill included (a fill keeps the mode it started with; the
//      bench checks every completion)
integer ff_k, ff_l, ff_b, ff_s0, ff_s1;
initial feat_rst_chk = 1'b1;
reg     ff_run;
localparam [31:0] FF_RST = 32'h1;                                                         // FS_EN present
localparam [31:0] FF_FS0 = (`FS_ON != 0) ? 32'h1 : 32'h0;                                   // FS_EN after wait_ready
localparam [31:0] FF_PY  = (D_HIT_MAXW == 0) ? 32'h2 : 32'h0;   // D PY_EN present
localparam [31:0] FF_DP  = (`D_PREFETCH != 0) ? 32'h4 : 32'h0;
localparam [31:0] FF_IP  = PF_I ? 32'h4 : 32'h0;                                          // I PF_EN present
localparam [31:0] FF_WC  = WB_POSSIBLE ? 32'h8 : 32'h0;                                   // D WC_EN present (reset 0)
localparam [31:0] FF_D0  = FF_FS0 | ((`PY_ON != 0) ? FF_PY : 32'h0) | ((`DP_ON != 0) ? FF_DP : 32'h0); // D after wait_ready

task ff_walk;                                       // lines l .. l+3, every word, both sides
    input integer l;
    integer       k;
    begin
        for (k = 0; k < 4*LW; k = k + 1) i_fetch(A(l * LW + k));
        i_wait_idle;
        for (k = 0; k < 4*LW; k = k + 1) d_load(A(4096 + l * LW + k), 3'd2);
        d_wait_idle;
    end
endtask

initial begin
    wait_ready;
    ff_run = 1'b0;
    // A.
    apb_rd_check(0, R_FEAT, FF_FS0 | (pf_want ? FF_IP : 32'h0), 32'hffff_ffff);
    apb_rd_check(1, R_FEAT, FF_D0, 32'hffff_ffff);
    apb_wr(0, R_FEAT, 32'hffff_fffe); apb_wr(1, R_FEAT, 32'hffff_fffe);
    apb_rd_check(0, R_FEAT, FF_IP, 32'hffff_ffff);
    apb_rd_check(1, R_FEAT, FF_PY | FF_DP | FF_WC, 32'hffff_ffff);
    apb_wr(0, R_FEAT, 32'hffff_ffff); apb_wr(1, R_FEAT, 32'hffff_ffff);
    apb_rd_check(0, R_FEAT, FF_RST | FF_IP, 32'hffff_ffff);
    apb_rd_check(1, R_FEAT, FF_RST | FF_PY | FF_DP | FF_WC, 32'hffff_ffff);

    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0; d_idle_pct = 0;
    // B.
    apb_wr(0, R_FEAT, 32'h0); apb_wr(1, R_FEAT, 32'h0);
    ff_s0 = n_stream[0]; ff_s1 = n_stream[1];
    ff_walk(64);
    if ((n_stream[0] != ff_s0) || (n_stream[1] != ff_s1))
        `TB_ERR(("ERROR feat_fs: %0d / %0d reads served from the fill buffer with FS_EN = 0",
                 n_stream[0] - ff_s0, n_stream[1] - ff_s1))
    apb_wr(0, R_FEAT, 32'h1); apb_wr(1, R_FEAT, 32'h1);
    ff_s0 = n_stream[0]; ff_s1 = n_stream[1];
    ff_walk(96);
    if ((n_stream[0] == ff_s0) || (n_stream[1] == ff_s1))
        `TB_ERR(("ERROR feat_fs: %0d / %0d reads served from the fill buffer with FS_EN = 1",
                 n_stream[0] - ff_s0, n_stream[1] - ff_s1))

    // C.
    for (ff_l = 0; ff_l < 4; ff_l = ff_l + 1) begin
        i_idle_pct = 10 * ff_l; d_idle_pct = 10 * ff_l;
        ff_run = 1'b1;
        fork
            begin
                fork
                    i_rand(300, 0, 4096, 10, 5, 10);
                    d_rand(200, 4096, 8192, 40, 10, 5);
                join
                ff_run = 1'b0;
            end
            while (ff_run) begin
                repeat (1 + ($random(tseed) & 31)) @(posedge hclk);
                apb_wr($random(tseed) & 1, R_FEAT, $random(tseed) & 32'h1);
            end
        join
        i_wait_idle; d_wait_idle;
        if (ff_l % 2) fence_i;
    end
    apb_wr(0, R_FEAT, 32'h1); apb_wr(1, R_FEAT, 32'h1);
    stimulus_done = 1'b1;
end
