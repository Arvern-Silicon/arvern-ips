// ws_backend (native back end; skipped otherwise): the caches against a
// slow, irregular memory: requests granted 25 % of the cycles (5 % in the
// extreme phase), first read word 1..60 (..120) cycles after the grant, gaps
// between read words, slow write-word acceptance, slow other subordinates.
// Random traffic on both sides with discards, SBA stores, FENCE.I, FENCE and
// two hart resets; then a fast phase (every request granted at once, one-cycle
// latency, no gaps). Ends with a FENCE.I and an exact sweep of the code region.
`ifndef BACKEND_NATIVE
initial begin
    test_skipped  = 1'b1;
    stimulus_done = 1'b1;
end
`else
integer ws_r, ws_w;
reg  [31:0] ws_x;
initial begin
    wait_ready;
    u_nat.acc_pct = 25; u_nat.wacc_pct = 30; u_nat.lat_min = 1; u_nat.lat_max = 60; u_nat.gap_pct = 50;
    u_i_dummy.max_wait = 6; u_d_dummy.max_wait = 6;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    for (ws_r = 0; ws_r < 16; ws_r = ws_r + 1) begin
        ws_x = $random(tseed);
        if (ws_r == 10) begin
            u_nat.acc_pct = 5; u_nat.lat_max = 120; u_nat.gap_pct = 70; u_nat.wacc_pct = 10;
        end
        if (ws_r == 13) begin
            u_nat.acc_pct = 100; u_nat.lat_min = 1; u_nat.lat_max = 1; u_nat.gap_pct = 0; u_nat.wacc_pct = 100;
            u_i_dummy.max_wait = 0; u_d_dummy.max_wait = 0;
        end
        i_idle_pct = ws_x[3:0] * 3;
        d_idle_pct = ws_x[7:4] * 3;
        fork
            i_rand(120, 0, 6144, 25, 5, 10);
            d_rand(100, 4096, 8192, 50, 10, 10);
        join
        if ((ws_r == 4) || (ws_r == 11)) begin
            repeat (20 + ws_x[15:8]) tick;
            hart_reset_pulse(1 + ws_x[17:16]);
            i_wait_idle; d_wait_idle;
            wait_wbuf_empty;
            cache_en(0, 1'b1); cache_en(1, 1'b1);
        end else begin
            case (ws_x[26:24])
                3'd0, 3'd1: fence_i;
                3'd2, 3'd3: fence_w;
                3'd4:       inv_all(0);
                default:    ;
            endcase
        end
    end
    i_wait_idle; d_wait_idle;
    fence_i;
    for (ws_w = 0; ws_w < 6144; ws_w = ws_w + 1) i_fetch(A(ws_w));
    i_wait_idle;
    stimulus_done = 1'b1;
end
`endif
