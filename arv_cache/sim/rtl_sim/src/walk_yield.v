// walk_yield (write-back builds, *Maintenance* in the doc; skipped otherwise): a
// write-back walk lets a waiting transfer through between lines.
//   A. many dirty lines, a whole-cache flush, then at once a load and a store:
//      each completes while MAINT_BUSY still reads 1, within a few line
//      write-backs (not the whole walk); the walk then ends with every line
//      clean (the bench checks memory against its model)
//   B. the same with stores to the lines being walked: the walk still ends,
//      and a FENCE.I clean afterwards leaves nothing dirty
//   C. an INV_ALL written while the walk runs and loads wait: no yield then
//      (the INV_ALL keeps the data side held), every transfer still completes
//   D. during a flush walk over mostly clean sets, a load miss let through, then at once stores to its
//      line while the fill buffer still fills it, loads of the line: one copy
//      of the line (exact load data, memory checked after the walk)
//   E. (UC_WINDOWS) dirty lines, a flush, then at once uncached loads of their
//      words: they wait for the walk (no yield to an uncached transfer)
//   F. during a flush walk over mostly clean sets, a load miss and an INV_ALL
//      written 0..31 cycles later (one of them in the cycle the load is let
//      through): the load completes, the walk and the invalidation end
integer    wy_k, wy_t0, wy_n, wy_j;
localparam [7:0] WY_WIN = 8'h40;
reg [31:0] wy_v;
reg        wy_e, wy_busy;
localparam [7:0] WY_STAT = 8'h04, WY_MCMD = 8'h18;

initial begin
    if (!WB_POSSIBLE) begin
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
`ifdef WP_WT_WB
        wb_want = 1'b1;
`endif
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        d_idle_pct = 0;
        for (wy_n = 0; wy_n < 2; wy_n = wy_n + 1) begin
            // A. / B.: every line of the cache dirty
            for (wy_k = 0; wy_k < D_SETS * WAYS; wy_k = wy_k + 1) d_store(A(16384 + wy_k * LW), 3'd2, $random(tseed), HART_D);
            d_wait_idle;
            apb_wr(1, WY_MCMD, 32'h7);                  // flush, the whole cache
            wy_t0 = hcyc;
            d_load(A(16384 + 3 * LW), 3'd2);
            if (wy_n == 1) for (wy_k = 0; wy_k < 8; wy_k = wy_k + 1) d_store(A(16384 + wy_k * 5 * LW), 3'd2, $random(tseed), HART_D);
            d_store(A(40000), 3'd2, $random(tseed), HART_D);
            d_wait_idle;
            apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e);
            wy_busy = wy_v[2];
            if (D_SETS * WAYS >= 16) begin
                if (!wy_busy) `TB_ERR(("ERROR walk_yield: the transfers waited for the whole walk (%0d cycles)", hcyc - wy_t0))
                if (hcyc - wy_t0 > 40 * (LW + 8) + 400)
                    `TB_ERR(("ERROR walk_yield: %0d cycles for the transfers during the walk", hcyc - wy_t0))
            end
            wy_k = 0;
            while (wy_v[2] && (wy_k < 200000)) begin apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e); wy_k = wy_k + 1; end
            if (wy_v[2]) `TB_ERR(("ERROR walk_yield: the walk never ended"))
            wait_wbuf_empty;
        end
        fence_i;
        // C.
        for (wy_k = 0; wy_k < D_SETS * WAYS; wy_k = wy_k + 1) d_store(A(16384 + wy_k * LW), 3'd2, $random(tseed), HART_D);
        d_wait_idle;
        apb_wr(1, WY_MCMD, 32'h7);
        fork
            begin
                for (wy_k = 0; wy_k < 32; wy_k = wy_k + 1) d_load(A(24576 + wy_k * LW), 3'd2);
                d_wait_idle;
            end
            begin
                repeat (8 * LW) @(posedge hclk);
                inv_all(1);
            end
        join
        wy_k = 0;
        apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e);
        while (wy_v[2] && (wy_k < 200000)) begin apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e); wy_k = wy_k + 1; end
        if (wy_v[2]) `TB_ERR(("ERROR walk_yield: the walk never ended after the INV_ALL"))
        // D.
        // (only the last sets dirty: the walk steps through clean sets, yielding at each)
        for (wy_n = 0; wy_n < 16; wy_n = wy_n + 1) begin
            for (wy_k = D_SETS - 2; wy_k < D_SETS; wy_k = wy_k + 1) d_store(A(16384 + wy_k * LW), 3'd2, $random(tseed), HART_D);
            d_wait_idle;
            apb_wr(1, WY_MCMD, 32'h7);
            repeat (wy_n % 4) @(posedge hclk);
            d_load(A(32768 + wy_n * 7 * LW + (wy_n % LW)), 3'd2);
            for (wy_j = 0; wy_j < 3; wy_j = wy_j + 1)
                d_store(A(32768 + wy_n * 7 * LW + ((wy_n + 2 * wy_j + 1) % LW)), 3'd2, $random(tseed), HART_D);
            for (wy_j = 0; wy_j < LW; wy_j = wy_j + 1) d_load(A(32768 + wy_n * 7 * LW + wy_j), 3'd2);
            d_wait_idle;
            wy_k = 0;
            apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e);
            while (wy_v[2] && (wy_k < 200000)) begin apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e); wy_k = wy_k + 1; end
            wait_wbuf_empty;
        end
        apb_wr(1, WY_MCMD, 32'h7);                      // a last flush: every line copy reaches memory
        wy_k = 0;
        apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e);
        while (wy_v[2] && (wy_k < 200000)) begin apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e); wy_k = wy_k + 1; end
        wait_wbuf_empty;
        // F.
        for (wy_n = 0; wy_n < 32; wy_n = wy_n + 1) begin
            for (wy_k = D_SETS - 2; wy_k < D_SETS; wy_k = wy_k + 1) d_store(A(16384 + wy_k * LW), 3'd2, $random(tseed), HART_D);
            d_wait_idle;
            apb_wr(1, WY_MCMD, 32'h7);
            fork
                begin
                    d_load(A(36864 + wy_n * 5 * LW), 3'd2);
                    d_wait_idle;
                end
                begin
                    repeat (wy_n) @(posedge hclk);
                    inv_all(1);
                end
            join
            wy_k = 0;
            apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e);
            while (wy_v[2] && (wy_k < 200000)) begin apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e); wy_k = wy_k + 1; end
            if (wy_v[2]) `TB_ERR(("ERROR walk_yield: the walk or the INV_ALL never ended (F, delay %0d)", wy_n))
            wait_wbuf_empty;
        end
        // E.
        if (`UC_WINDOWS > 0) begin
            for (wy_k = 0; wy_k < D_SETS * WAYS; wy_k = wy_k + 1) d_store(A(16384 + wy_k * LW), 3'd2, $random(tseed), HART_D);
            d_wait_idle;
            apb_wr(1, WY_WIN + 8'h0, A(16384 + (D_SETS * WAYS - 4) * LW) & ~32'hFF);
            apb_wr(1, WY_WIN + 8'h4, {19'h0, 5'd8, 7'h0, 1'b1});
            apb_wr(1, WY_MCMD, 32'h7);
            for (wy_k = 0; wy_k < 4; wy_k = wy_k + 1) d_load(A(16384 + (D_SETS * WAYS - 4 + wy_k) * LW), 3'd2);
            d_wait_idle;
            apb_wr(1, WY_WIN + 8'h4, 32'h0);
            wy_k = 0;
            apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e);
            while (wy_v[2] && (wy_k < 200000)) begin apb_xfer(1, 1'b0, WY_STAT, 32'h0, wy_v, wy_e); wy_k = wy_k + 1; end
        end
        d_idle_pct = 20;
        stimulus_done = 1'b1;
    end
end
