// por_restart: the power-on reset (porst_n_i, and the memory side with it)
// pulsed in operation (spec 8), with both caches idle and every store in
// memory (write-back: cleaned first), several times. Afterwards both caches
// are disabled with every line invalid, the back end initialises again, and
// random traffic on the re-enabled caches checks against memory as before
// (memory itself keeps its content across the pulse).
integer pr_k, pr_n;
reg [31:0] pr_x;

task pr_pulse;
    input integer cycles;
    begin
        i_wait_idle; d_wait_idle;
        if (WB_POSSIBLE && en_m[1]) clean_hs;
        wait_wbuf_empty;
        // the memory side quiet too: no request, no word owed, no fill open (a
        // discarded fetch's fill runs on), then the controller's write FIFO drains
        pr_n = 0;
        while (((ic_mreq_valid !== 1'b0) || (dc_mreq_valid !== 1'b0) || (rd_owed[0] != 0) || (rd_owed[1] != 0) ||
                fl_v[0] || fl_v[1]) && (pr_n < 100000)) begin tick; pr_n = pr_n + 1; end
        repeat (500) tick;
        @(posedge hclk); #2 por_n = 1'b0;
        repeat (cycles) @(posedge hclk);
        #2 por_n = 1'b1;
        wait_ready;
        apb_rd_check(0, R_CTRL, 32'h0, 32'hFFFF_FFFF);
        apb_rd_check(1, R_CTRL, 32'h0, 32'hFFFF_FFFF);
    end
endtask

initial begin
    wait_ready;
    for (pr_k = 0; pr_k < 4; pr_k = pr_k + 1) begin
        pr_x = $random(tseed);
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        i_idle_pct = pr_x[2:0] * 5;
        d_idle_pct = pr_x[5:3] * 5;
        fork
            i_rand(150, 0, 4096, 20, 5, 5);
            d_rand(150, 4096, 8192, 60, 10, 5);
        join
        pr_pulse(2 + pr_x[9:8]);
    end
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    fork
        i_rand(150, 0, 4096, 20, 5, 5);
        d_rand(150, 4096, 8192, 60, 10, 5);
    join
    i_wait_idle; d_wait_idle; wait_wbuf_empty;
    stimulus_done = 1'b1;
end
