// commit_vp: the commit of a buffered line validates it one cycle later (the
// valid bits see no address-phase term), on both sides.
// I-side:
//   A. a FENCE.I pulse in the commit cycle cancels the validation: memory
//      changed afterwards, the next fetch of the line misses and returns the
//      new word
//   B. the pulse in the cycle after the commit still invalidates the line
//      (it clears the bit after the delayed validation)
//   C. a fetch missing in the buffered line's set waits behind the buffer and
//      starts its fill in the cycle after the validation: it sees the
//      committed way valid and takes another one (WAYS > 1: both lines
//      resident after it)
// D-side:
//   D-A. a store to the line being filled waits for the commit, then reads the
//        tags again: it lands in the line, a load of the word returns it
//   D-B. CTRL.INV_ALL written around the end of a fill of a set-0 line (after
//        its last few words, at every small delay, whatever the back end's
//        latency): its
//        clear (write-through: every bit at once; write-back: a walk, set 0
//        first) lands in the commit cycle (the validation cancelled) or in the
//        cycle after (the bit cleared after it is set) in some of them, the
//        second required (a walk holds the commit rather than meet it); after
//        each, memory changed, the next load misses and returns the new word
//   D-C. as C, with loads
// D-B and D-C run with the D-side prefetch off (FEAT bit 2): a prefetch fill
// started after the INV_ALL may refill the line before the memory changes.
// Needs the fill buffer (FS_ON); a run without it reports SKIPPED.
integer cv_r, cv_w, cv_t, cv_k, cv_n, cv_held;
integer dv_held, dv_fwait, dv_cancel, dv_after, dv_w2, dv_words, dv_k, dv_d;
reg     cv_on;
initial begin cv_held = 0; dv_held = 0; dv_fwait = 0; dv_cancel = 0; dv_after = 0; end
always @(posedge hclk) if ((u_icache.u_core.vp === 1'b1) && (u_icache.u_core.st_wait === 1'b1)) cv_held = cv_held + 1;
always @(posedge hclk) begin
    if ((u_dcache.u_core.vp === 1'b1) && (u_dcache.u_core.st_wait === 1'b1))  dv_held  = dv_held + 1;
    if ((u_dcache.u_core.vp === 1'b1) && (u_dcache.u_core.st_fwait === 1'b1)) dv_fwait = dv_fwait + 1;
    // INV_ALL: one cycle of clear_all (write-through), or a walk (write-back)
    if ((u_dcache.u_core.fs_commit === 1'b1) && ((u_dcache.u_core.clear_all === 1'b1) ||
        ((u_dcache.u_core.m_clr === 1'b1) && (u_dcache.u_core.m_idx === u_dcache.u_core.fb_idx))))  dv_cancel = dv_cancel + 1;
    if ((u_dcache.u_core.vp === 1'b1) && ((u_dcache.u_core.clear_all === 1'b1) ||
        ((u_dcache.u_core.m_clr === 1'b1) && (u_dcache.u_core.m_idx === u_dcache.u_core.vp_idx)))) dv_after = dv_after + 1;
end

task dv_idle_buffer;                                // the D-cache: no buffered line, no walk
    begin
        cv_t = 0;
        while (((u_dcache.u_core.fb_v !== 1'b0) || (u_dcache.u_core.vp !== 1'b0) || (u_dcache.u_core.m_busy !== 1'b0)) &&
               (cv_t < 8000)) begin tick; cv_t = cv_t + 1; end
        if (cv_t >= 8000) `TB_ERR(("ERROR commit_vp @%0t: the D-cache never went idle", $realtime))
    end
endtask

task cv_idle_buffer;                                // no line left in the buffer (an earlier fill's commit)
    begin
        cv_t = 0;
        while ((u_icache.u_core.fb_v !== 1'b0) && (cv_t < 4000)) begin tick; cv_t = cv_t + 1; end
        if (cv_t >= 4000) `TB_ERR(("ERROR commit_vp @%0t: the fill buffer never emptied", $realtime))
    end
endtask

task cv_quiet;                                      // fills committed and validated: 4 idle cycles in a row
    begin
        cv_t = 0; cv_k = 0;
        while ((cv_k < 4) && (cv_t < 4000)) begin
            tick; cv_t = cv_t + 1;
            if ((u_icache.u_core.st_idle === 1'b1) && (u_icache.u_core.fb_v === 1'b0) &&
                (u_icache.u_core.vp === 1'b0) && (u_icache.u_core.rd_owed === 5'd0)) cv_k = cv_k + 1;
            else cv_k = 0;
        end
        if (cv_t >= 4000) `TB_ERR(("ERROR commit_vp @%0t: the I-cache never went idle", $realtime))
    end
endtask

task cv_commit_wait;                               // to the falling edge of the commit cycle
    begin
        cv_t = 0;
        @(negedge hclk);
        while ((u_icache.u_core.fs_commit !== 1'b1) && (cv_t < 4000)) begin @(negedge hclk); cv_t = cv_t + 1; end
        if (cv_t >= 4000) `TB_ERR(("ERROR commit_vp @%0t: no commit of the buffered line", $realtime))
    end
endtask

task cv_inval_check;                                // pulse (this cycle, or delay cycles later), then the line is refetched
    input integer w;
    input integer delay;
    input [31:0]  v;
    begin
        cv_commit_wait;
        repeat (delay) @(negedge hclk);
        i_inval = 1'b1;
        @(posedge hclk); #1 i_inval = 1'b0;
        i_wait_idle;
        poke(w, v);                                 // a line left valid would return the old word
        i_fetch_exp(A(w), v);
        i_wait_idle;
    end
endtask

initial begin
    wait_ready;
    cv_on = (`FS_ON != 0);
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0; d_idle_pct = 0;
    if (cv_on) begin
        // A. and B.
        for (cv_r = 0; cv_r < 24; cv_r = cv_r + 1) begin
            cv_w = 512 + cv_r * LW * 3;
            fence_w;
            cv_idle_buffer;
            i_fetch(A(cv_w));
            cv_inval_check(cv_w, cv_r % 2, 32'hc0de_0000 + cv_r);
        end

        // C. line X then line Y of the same set, back to back, into an empty cache
        for (cv_r = 0; cv_r < 8; cv_r = cv_r + 1) begin
            fence_i;
            i_wait_idle;
            cv_idle_buffer;
            cv_w = (64 + cv_r * 5) * LW;
            i_fetch(A(cv_w));
            i_fetch(A(cv_w + I_SETS * LW));
            i_wait_idle;
            cv_quiet;                               // the second line committed and validated too
            cv_n = 0;
            for (cv_k = 0; cv_k < WAYS; cv_k = cv_k + 1)
                if (u_icache.u_core.valid[cv_k * I_SETS + ((cv_w / LW) % I_SETS)] === 1'b1) cv_n = cv_n + 1;
            if (cv_n != ((WAYS > 1) ? 2 : 1))
                `TB_ERR(("ERROR commit_vp @%0t: %0d valid ways in set %0d after two misses into it (expected %0d)",
                         $realtime, cv_n, (cv_w / LW) % I_SETS, (WAYS > 1) ? 2 : 1))
            i_fetch_exp(A(cv_w + 1), shadow[cv_w + 1]);
            i_fetch_exp(A(cv_w + I_SETS * LW + 1), shadow[cv_w + I_SETS * LW + 1]);
            i_wait_idle;
        end
        if (cv_held == 0) `TB_ERR(("ERROR commit_vp: no miss waited behind a validation"))
        $display("commit_vp: %0d cycles a miss waited behind a validation", cv_held);

        // D-A. a store to the line being filled, then a load of its word
        for (cv_r = 0; cv_r < 16; cv_r = cv_r + 1) begin
            d_wait_idle;
            dv_idle_buffer;
            cv_w = 8192 + cv_r * LW * 3;
            d_load(A(cv_w + 3), 3'd2);
            d_store(A(cv_w + 5), 3'd2, 32'hd0a0_0000 + cv_r, HART_D);
            d_load_exp(A(cv_w + 5), 3'd2, 32'hd0a0_0000 + cv_r);
            d_wait_idle;
        end

        // D-B. INV_ALL around the end of a fill: after its word dv_k (the last
        // three), dv_d cycles later (the D-side prefetch off from here on)
        d_wait_idle;
        dv_idle_buffer;
        apb_wr(1, R_FEAT, {29'h0, 1'b0, (`PY_ON != 0), (`FS_ON != 0)});
        for (cv_r = 0; cv_r < 3 * 8; cv_r = cv_r + 1) begin
            dv_k = LW - 3 + cv_r / 8;
            dv_d = cv_r % 8;
            d_wait_idle;
            dv_idle_buffer;
            cv_w = ((D_SETS * (2 + cv_r)) * LW) % NW;       // set 0 (the walk's first); the region is a
                                                        // multiple of the sets: the set stays
            d_load(A(cv_w), 3'd2);
            cv_t = 0;
            while ((u_dcache.u_core.fb_v !== 1'b1) && (cv_t < 4000)) begin tick; cv_t = cv_t + 1; end
            dv_words = 0;
            while ((dv_words < dv_k) && (u_dcache.u_core.fb_v === 1'b1) && (cv_t < 8000)) begin
                if (u_dcache.mrvalid_i === 1'b1) dv_words = dv_words + 1;
                tick; cv_t = cv_t + 1;
            end
            repeat (dv_d) tick;
            apb_wr(1, R_CTRL, (wb_want ? 32'h5 : 32'h1) | 32'h2);
            d_wait_idle;
            dv_idle_buffer;
            poke(cv_w + 1, 32'hd0b0_0000 + cv_r);       // a line left valid would return the old word
            d_load_exp(A(cv_w + 1), 3'd2, 32'hd0b0_0000 + cv_r);
            d_wait_idle;
        end

        // D-C. line X then line Y of the same set, back to back
        for (cv_r = 0; cv_r < 8; cv_r = cv_r + 1) begin
            apb_wr(1, R_CTRL, (wb_want ? 32'h5 : 32'h1) | 32'h2);
            d_wait_idle;
            dv_idle_buffer;
            cv_w  = 12288 + (64 + cv_r * 5) * LW;
            dv_w2 = (cv_w + D_SETS * LW) % NW;          // the same set
            d_load(A(cv_w), 3'd2);
            d_load(A(dv_w2), 3'd2);
            d_wait_idle;
            dv_idle_buffer;
            repeat (4) tick;
            cv_n = 0;
            for (cv_k = 0; cv_k < WAYS; cv_k = cv_k + 1)
                if (u_dcache.u_core.valid[cv_k * D_SETS + ((cv_w / LW) % D_SETS)] === 1'b1) cv_n = cv_n + 1;
            if (cv_n != ((WAYS > 1) ? 2 : 1))
                `TB_ERR(("ERROR commit_vp @%0t: D: %0d valid ways in set %0d after two misses into it (expected %0d)",
                         $realtime, cv_n, (cv_w / LW) % D_SETS, (WAYS > 1) ? 2 : 1))
            d_load_exp(A(cv_w + 1), 3'd2, shadow[cv_w + 1]);
            d_load_exp(A(dv_w2 + 1), 3'd2, shadow[dv_w2 + 1]);
            d_wait_idle;
        end
        $display("commit_vp: D: %0d cycles a miss waited behind a validation, %0d a store waited in S_FWAIT,",
                 dv_held, dv_fwait);
        $display("commit_vp: D: INV_ALL cleared the line in the commit cycle %0d times, in the next cycle %0d times",
                 dv_cancel, dv_after);
        if (dv_held == 0)   `TB_ERR(("ERROR commit_vp: D: no miss waited behind a validation"))
        if (dv_after == 0)  `TB_ERR(("ERROR commit_vp: D: INV_ALL never cleared the line in the cycle after the commit"))
        stimulus_done = 1'b1;
    end else begin
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end
end
