// wb_basic (WRITE_BACK = 1; skipped otherwise): the write-back
// D-side (spec 6.4, 7, 8), with exact memory-port counts.
//   + a store miss allocates the line (one fill, no memory write); later loads
//     hit and return the stored bytes
//   + a dirty victim is written back as one LINE_WORDS write when the set
//     overflows, the evicting fill first
//   + MAINT clean of the whole cache writes every dirty line back and keeps the
//     lines (loads hit); flush of a range writes back and invalidates its lines;
//     invalidate writes dirty lines back too (no data lost); CTRL.INV_ALL as well;
//     MAINT_BUSY falls only once the last line written back is in memory; an INV_ALL at any
//     point of a store miss's allocation loses nothing; a store stream to the walked set does not
//     hold a clean
//   + the FENCE.I clean handshake writes every dirty line back before its ack;
//     with nothing dirty the ack follows at once (no write)
//   + a hart reset keeps dirty lines: the walker writes them back afterwards
//   + WT_WB: CTRL.WB = 0 after a clean: stores write through, no allocation
localparam [7:0] WB_MADDR = 8'h10, WB_MSIZE = 8'h14, WB_MCMD = 8'h18;
localparam integer WB_SP = D_SETS * LW;            // words between two lines of one set
integer wb_k, wb_f0, wb_r0, wb_w0, wb_t, wb_l;
reg [31:0] wb_v;
reg        wb_e;
reg        wb_sd;                                  // (3d) the store stream has ended

task wb_mark;                                      // remember the counts
    begin
        d_wait_idle; repeat (8) @(posedge hclk);
        wb_f0 = n_fill[1]; wb_r0 = n_wr_req; wb_w0 = n_wr_words;
    end
endtask

task wb_expect;                                    // fills and line write-backs since wb_mark
    input integer fills;
    input integer lines;
    input integer ph;
    begin
        d_wait_idle;
        wb_t = 0;
        while ((dc_wbuf_empty !== 1'b1) && (wb_t < 20000)) begin @(posedge hclk); wb_t = wb_t + 1; end
        repeat (8) @(posedge hclk);
        if ((n_fill[1] - wb_f0 != fills) || (n_wr_req - wb_r0 != lines) || (n_wr_words - wb_w0 != lines * LW))
            `TB_ERR(("ERROR wb_basic phase %0d: %0d fills, %0d write requests, %0d words; expected %0d, %0d, %0d",
                     ph, n_fill[1] - wb_f0, n_wr_req - wb_r0, n_wr_words - wb_w0, fills, lines, lines * LW))
    end
endtask

task wb_maint;
    input [31:0] addr;
    input [31:0] size;
    input  [2:0] cmd;
    begin
        apb_wr(1, WB_MADDR, addr);
        apb_wr(1, WB_MSIZE, size);
        apb_wr(1, WB_MCMD, {29'h0, cmd});
        wb_t = 0;
        apb_xfer(1, 1'b0, 8'h04, 32'h0, wb_v, wb_e);
        while (wb_v[2] && (wb_t < 20000)) begin apb_xfer(1, 1'b0, 8'h04, 32'h0, wb_v, wb_e); wb_t = wb_t + 1; end
    end
endtask

task wb_lines_store;                               // one word stored in each of n lines (distinct sets)
    input integer w0;
    input integer n;
    integer       k;
    begin
        for (k = 0; k < n; k = k + 1) d_store(A(w0 + k*LW), 3'd2, 32'h5b00_0000 + (w0 + k*LW), HART_D);
    end
endtask

task wb_lines_load;
    input integer w0;
    input integer n;
    integer       k;
    begin
        for (k = 0; k < n; k = k + 1) d_load(A(w0 + k*LW), 3'd2);
    end
endtask

initial begin
    if (!WB_POSSIBLE) begin
        test_skipped  = 1'b1;
        stimulus_done = 1'b1;
    end else begin
        wait_ready;
        cache_en(0, 1'b1); cache_en(1, 1'b1);
        d_idle_pct = 0;
        // 1: store miss allocates, no write; load hits
        wb_mark;
        d_store(A(8192), 3'd2, 32'h1234_5678, HART_D);
        d_store(A(8193) + 1, 3'd0, 32'h0000_9a00, HART_D);
        wb_expect(1, 0, 1);
        wb_mark;
        d_load(A(8192), 3'd2); d_load(A(8193), 3'd2);
        wb_expect(0, 0, 2);
        // 2: WAYS more lines of the same set: the dirty line is the victim
        wb_mark;
        for (wb_k = 1; wb_k <= WAYS; wb_k = wb_k + 1) d_load(A(8192 + wb_k*WB_SP), 3'd2);
        wb_expect(WAYS, 1, 3);
        if (mshadow[8192] !== shadow[8192]) `TB_ERR(("ERROR wb_basic: the victim's word is not in memory after its write-back"))
        // 3: clean all: every dirty line written, lines kept
        wb_lines_store(8192 + 64*LW, 4);
        wb_mark;
        wb_maint(32'h0, 32'h0, 3'b110);
        wb_expect(0, 4, 4);
        wb_mark;
        wb_lines_load(8192 + 64*LW, 4);
        wb_expect(0, 0, 5);
        // 3b: MAINT_BUSY falls once the walk's last line is in memory: one dirty line in the last set
        // (a whole-cache clean), then one dirty line cleaned as a one-line range
        wb_l = 8192 + (D_SETS - 1 - ((8192 / LW) % D_SETS)) * LW;
        for (wb_k = 0; wb_k < 2; wb_k = wb_k + 1) begin
            d_store(A(wb_l + wb_k), 3'd2, 32'h3b00_0000 + wb_k, HART_D);
            d_wait_idle; repeat (8) @(posedge hclk);
            apb_wr(1, WB_MADDR, (wb_k == 0) ? 32'h0 : A(wb_l));
            apb_wr(1, WB_MSIZE, (wb_k == 0) ? 32'h0 : LW*4);
            apb_wr(1, WB_MCMD, (wb_k == 0) ? 32'h6 : 32'h2);
            wb_t = 0;
            while ((u_dcache.maint_busy !== 1'b0) && (wb_t < 20000)) begin @(posedge hclk); wb_t = wb_t + 1; end
            #1;
            if (mshadow[wb_l + wb_k] !== shadow[wb_l + wb_k])
                `TB_ERR(("ERROR wb_basic: MAINT_BUSY low before the cleaned line is in memory (%0s)", (wb_k == 0) ? "whole cache" : "range"))
        end
        // 3c: CTRL.INV_ALL (nothing dirty) at every offset of a store miss's allocation (another manager's
        // register write: the store stalled in its data phase); a load of the word then returns the store
        for (wb_k = 0; wb_k < 3 * LW + 24; wb_k = wb_k + 1) begin
            inv_all(1);
            wb_t = 0;
            while ((u_dcache.maint_busy !== 1'b0) && (wb_t < 20000)) begin @(posedge hclk); wb_t = wb_t + 1; end
            d_wait_idle; repeat (4) @(posedge hclk);
            wb_l = 8192 + (130 + wb_k) * LW + (wb_k % LW);
            fork
                d_store(A(wb_l), 3'd2, 32'h3c00_0000 + wb_k, HART_D);
                begin repeat (wb_k) @(posedge hclk); inv_all(1); end
            join
            d_wait_idle;
            wb_t = 0;
            while ((u_dcache.maint_busy !== 1'b0) && (wb_t < 20000)) begin @(posedge hclk); wb_t = wb_t + 1; end
            d_load(A(wb_l), 3'd2);
            d_wait_idle;
        end
        // (and a store hit: REG / MICROTAG decide the hit in the cycle before the data phase)
        for (wb_k = 0; wb_k < 12; wb_k = wb_k + 1) begin
            inv_all(1);
            wb_t = 0;
            while ((u_dcache.maint_busy !== 1'b0) && (wb_t < 20000)) begin @(posedge hclk); wb_t = wb_t + 1; end
            wb_l = 8192 + (170 + wb_k) * LW + (wb_k % LW);
            d_load(A(wb_l), 3'd2);
            d_wait_idle; repeat (4) @(posedge hclk);
            fork
                d_store(A(wb_l), 3'd2, 32'h3c10_0000 + wb_k, HART_D);
                begin repeat (wb_k) @(posedge hclk); inv_all(1); end
            join
            d_wait_idle;
            wb_t = 0;
            while ((u_dcache.maint_busy !== 1'b0) && (wb_t < 20000)) begin @(posedge hclk); wb_t = wb_t + 1; end
            d_load(A(wb_l), 3'd2);
            d_wait_idle;
        end
        // 3d: a whole-cache clean with a stream of stores to the first set walked: the walk still ends
        // (a store let through does not hold it in that set)
        wb_l = 8192 + ((D_SETS - ((8192 / LW) % D_SETS)) % D_SETS) * LW;
        d_store(A(wb_l), 3'd2, 32'h3d00_0000, HART_D);
        d_wait_idle; repeat (8) @(posedge hclk);
        wb_sd = 1'b0;
        fork
            begin
                apb_wr(1, WB_MCMD, 32'h6);
                wb_t = 0;
                while ((u_dcache.maint_busy !== 1'b0) && (wb_t < 200000)) begin @(posedge hclk); wb_t = wb_t + 1; end
                if (wb_sd) `TB_ERR(("ERROR wb_basic: a store stream to the walked set held the clean until it ended"))
            end
            begin
                repeat (4) @(posedge hclk);
                for (wb_k = 0; wb_k < 2 * D_SETS + 100; wb_k = wb_k + 1)   // (the walk lets about one through per set)
                    d_store(A(wb_l + (wb_k % WAYS) * WB_SP + (wb_k % LW)), 3'd2, 32'h3d10_0000 + wb_k, HART_D);
                d_wait_idle;
                wb_sd = 1'b1;
            end
        join
        wb_maint(32'h0, 32'h0, 3'b110);             // (the stream's lines cleaned)
        // 4: flush of two lines: written back and invalidated; the other two stay
        wb_lines_store(8192 + 64*LW, 4);
        wb_mark;
        wb_maint(A(8192 + 64*LW), 2*LW*4, 3'b011);
        wb_expect(0, 2, 6);
        wb_mark;
        wb_lines_load(8192 + 64*LW, 4);
        wb_expect(2, 0, 7);
        // 5: invalidate of dirty lines writes them back
        wb_mark;
        wb_maint(A(8192 + 66*LW), 2*LW*4, 3'b001);
        wb_expect(0, 2, 8);
        wb_mark;
        wb_lines_load(8192 + 64*LW, 4);
        wb_expect(2, 0, 9);
        // 6: INV_ALL with three dirty lines
        wb_lines_store(8192 + 80*LW, 3);
        wb_mark;
        inv_all(1);
        wb_expect(0, 3, 10);
        // 7: FENCE.I clean: three dirty lines, then nothing dirty
        wb_lines_store(8192 + 96*LW, 3);
        wb_mark;
        clean_hs;
        wb_expect(0, 3, 11);
        wb_mark;
        clean_hs;
        wb_expect(0, 0, 12);
        // 8: hart reset with dirty lines: written back after it
        wb_lines_store(8192 + 112*LW, 3);
        d_wait_idle; repeat (20) @(posedge hclk);
        wb_mark;
        hart_reset_pulse(2);
        repeat (20) @(posedge hclk);
        wb_t = 0;
        while ((u_dcache.maint_busy !== 1'b0) && (wb_t < 50000)) begin @(posedge hclk); wb_t = wb_t + 1; end
        wb_expect(0, 3, 13);
        for (wb_k = 0; wb_k < 3; wb_k = wb_k + 1)
            if (mshadow[8192 + (112 + wb_k)*LW] !== shadow[8192 + (112 + wb_k)*LW])
                `TB_ERR(("ERROR wb_basic: a dirty line kept over the hart reset was not written back"))
        cache_en(0, 1'b1); cache_en(1, 1'b1);
`ifdef WP_WT_WB
        // 9: write-through after a clean: stores write through, no allocation
        clean_hs;
        wb_want = 1'b0;
        apb_wr(1, R_CTRL, 32'h1);
        wb_mark;
        d_store(A(8192 + 120*LW), 3'd2, 32'h7777_0001, HART_D);
        d_store(A(8192 + 121*LW), 3'd2, 32'h7777_0002, HART_D);
        d_wait_idle;
        repeat (40) @(posedge hclk);
        if ((n_fill[1] != wb_f0) || (n_wr_words - wb_w0 != 2))
            `TB_ERR(("ERROR wb_basic: write-through stores made %0d fills, %0d write words (expected 0, 2)", n_fill[1] - wb_f0, n_wr_words - wb_w0))
        // and back to write-back
        wb_want = 1'b1;
        apb_wr(1, R_CTRL, 32'h5);
`endif
        // 10: random traffic, cleans and range maintenance in between
        for (wb_k = 0; wb_k < 6; wb_k = wb_k + 1) begin
            fork
                i_rand(100, 0, 4096, 10, 5, 10);
                d_rand(250, 4096, 12288, 60, 5, 10);
            join
            i_wait_idle; d_wait_idle;
            case (wb_k % 3)
                0: clean_hs;
                1: wb_maint(A(4096 + ($random(tseed) & 32'h1FFF)), (1 + ($random(tseed) & 7))*LW*4, 3'b011);
                default: wb_maint(32'h0, 32'h0, 3'b101);
            endcase
        end
        stimulus_done = 1'b1;
    end
end
