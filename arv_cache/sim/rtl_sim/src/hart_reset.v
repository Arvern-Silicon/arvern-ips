// hart_reset: the hart / system reset (hrst_n_i) pulsed in the middle of
// traffic (spec_arv_cache 8): during a line fill, with stores in the write
// buffer, during a discarded fill, while a read waits on a memory port for its
// acceptance (it must stay offered, unchanged, until accepted), or at a random
// point; 1..4 cycles long.
// The managers abandon their transfers. Afterwards:
//   + the controller does not hang: the queued transfers still complete
//     (on the now disabled caches) and every later request is served
//   + no word of a fill left in flight is delivered to a later read, and no
//     read is issued before its last word (port monitor)
//   + every store whose data phase completed before the reset reaches memory
//     (wbuf_empty_o, then the memory check); a store cut in its data phase
//     may or may not be written, nothing else
//   + CTRL reads 0 (disabled), STATUS idle
//   + every line is invalid: memory is changed through the back door, the
//     caches re-enabled, and every first access misses and returns the new
//     value
integer hr_k, hr_j, hr_t, hr_w;
reg  [31:0] hr_x;
initial begin
    wait_ready;
    for (hr_k = 0; hr_k < 16; hr_k = hr_k + 1) begin
        hr_x = $random(tseed);
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        i_idle_pct = hr_x[2:0] * 5;
        d_idle_pct = hr_x[5:3] * 5;
        i_rand(50, 0, 4096, 20, 5, 5);
        d_rand(50, 4096, 8192, 60, 10, 5);
        hr_t = 0;
        if (hr_k % 4 == 3)                          // a read offered on a memory port, not yet accepted
            while (!(((ic_mreq_valid === 1'b1) && (ic_mreq_ready !== 1'b1) && (ic_mreq_write !== 1'b1)) ||
                     ((dc_mreq_valid === 1'b1) && (dc_mreq_ready !== 1'b1) && (dc_mreq_write !== 1'b1))) && (hr_t < 5000)) begin
                tick; hr_t = hr_t + 1;
            end
        else
        case (hr_x[15:14])
            2'd0: while (!(fl_v[0] || fl_v[1]) && (hr_t < 5000)) begin tick; hr_t = hr_t + 1; end
            2'd1: begin
                repeat (3) tick;
                while ((dirty_cnt < 2) && (hr_t < 5000)) begin tick; hr_t = hr_t + 1; end
            end
            2'd2: while (!(fl_v[0] && ddisc[0]) && (hr_t < 3000)) begin tick; hr_t = hr_t + 1; end
            default: repeat (5 + (hr_x[13:6] % 150)) tick;
        endcase
        hart_reset_pulse(1 + hr_x[17:16]);
        i_wait_idle; d_wait_idle;
        wait_wbuf_empty;
        check_mem_shadow;
        apb_rd_check(0, R_CTRL, 32'h0, 32'hffff_ffff);
        apb_rd_check(1, R_CTRL, 32'h0, 32'hffff_ffff);
        apb_rd_check(1, R_STATUS, 32'h1, 32'hd);    // FILL_BUSY not checked: a dropped fill's words may still be arriving
        // every line invalid: change memory behind the caches (nothing can have
        // been allocated since the reset, both caches are disabled), so the
        // I-side expectation is exact from here
        for (hr_j = 0; hr_j < 8; hr_j = hr_j + 1) begin
            hr_w = (hr_j < 4) ? ((hr_x[31:20] + hr_j * 37) % 4096) : (4096 + ((hr_x[31:20] + hr_j * 41) % 8192));
            poke(hr_w, 32'h4e57_0000 + hr_k * 16 + hr_j);
        end
        fepoch = fepoch + 1;
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        for (hr_j = 0; hr_j < 8; hr_j = hr_j + 1) begin
            hr_w = (hr_j < 4) ? ((hr_x[31:20] + hr_j * 37) % 4096) : (4096 + ((hr_x[31:20] + hr_j * 41) % 8192));
            i_fetch_exp(A(hr_w), 32'h4e57_0000 + hr_k * 16 + hr_j);
            d_load_exp(A(hr_w), 3'd2, 32'h4e57_0000 + hr_k * 16 + hr_j);
        end
        i_wait_idle; d_wait_idle;
    end
    // and the caches still work normally
    fork
        i_rand(400, 0, 4096, 10, 0, 5);
        d_rand(400, 4096, 8192, 40, 5, 5);
    join
    i_wait_idle; d_wait_idle;
    fence_w;
    if ((n_hrst < 16) || (n_kill == 0) || ((i_n_abort + d_n_abort) == 0))
        `TB_ERR(("ERROR hart_reset: the resets did not exercise the caches (%0d resets, %0d fills cut, %0d transfers abandoned)",
                 n_hrst, n_kill, i_n_abort + d_n_abort))
    stimulus_done = 1'b1;
end
