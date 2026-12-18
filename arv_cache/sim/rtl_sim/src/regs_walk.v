// regs_walk: every register field and access path of both register blocks
// (spec 7), beyond regs_maint. ERR_ADDR, CNT_WBUF_STALL, LOCK, STATUS.LATE_ERR
// clear; misaligned and unmapped offsets (read 0); MDELEG: every write / read
// minimum privilege and RESP against user, supervisor and machine accesses
// (random reserved PPROT bits); the window registers (walking ones and zeros on
// BASE, every CFG size); HPM_SEL 0-7 with traffic; the 32-bit counters loaded
// with all ones (back door), read, then wrapped by one more event and read again;
// counters 4-6 where built (prefetch, write-back) all ones, read, cleared by a write.
localparam [7:0] RW_CTRL = 8'h00, RW_STAT = 8'h04, RW_ERR = 8'h08, RW_MD = 8'h0C, RW_LOCK = 8'h1C,
                 RW_CNT0 = 8'h20, RW_CWBS = 8'h2C;
integer    rw_s, rw_k, rw_n, rw_w, rw_r, rw_l, rw_p, rw_t, rw_q;
reg [31:0] rw_v, rw_x;
reg        rw_e, rw_ok;

task rw_lvl;                                        // 0 user, 1 supervisor, 3 machine; random reserved PPROT bits
    input integer l;
    begin
        rw_x = $random;
        apb_pprot_v  = {rw_x[1:0], (l != 0)};
        apb_psmode_v = (l == 1) ? 1'b1 : rw_x[2] & (l == 0);
    end
endtask

task rw_traffic;                                    // misses, hits, stores, uncached accesses on both sides
    input integer base;
    begin
        for (rw_q = 0; rw_q < 3*LW; rw_q = rw_q + 1) begin
            i_fetch(A(base + rw_q));
            if (rw_q % 3) d_store(A(base + 4096 + rw_q), 3'd2, $random, HART_D);
            else          d_load(A(base + 4096 + rw_q), 3'd2);
        end
        i_wait_idle; d_wait_idle;
    end
endtask

// counters 4-6 where built (prefetch fills / first uses, line write-backs): all ones by the
// back door, read, then cleared by a write
reg rw_hi_go = 1'b0;
generate
if (PF_I) begin : g_rw_pfi
    always @(posedge rw_hi_go) begin
        u_icache.u_apb.g_cnt[4].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
        u_icache.u_apb.g_cnt[5].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    end
end
if (PF_D) begin : g_rw_pfd
    always @(posedge rw_hi_go) begin
        u_dcache.u_apb.g_cnt[4].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
        u_dcache.u_apb.g_cnt[5].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    end
end
if (WB_POSSIBLE) begin : g_rw_wbc
    always @(posedge rw_hi_go) u_dcache.u_apb.g_cnt[6].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
end
endgenerate

initial begin
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    i_idle_pct = 0; d_idle_pct = 0;

    // ERR_ADDR, CNT_WBUF_STALL, LATE_ERR clear, misaligned / unmapped offsets
    for (rw_s = 0; rw_s < 2; rw_s = rw_s + 1) begin
        apb_rd_check(rw_s, RW_ERR, 32'h0, 32'hFFFF_FFFF);
        apb_rd_check(rw_s, RW_CWBS, 32'h0, 32'h0);
        apb_wr(rw_s, RW_CWBS, 32'h0);
        apb_wr(rw_s, RW_STAT, 32'h8);
        apb_rd_check(rw_s, RW_STAT, 32'h0, 32'h8);
        apb_rd_check(rw_s, 8'h80, 32'h0, 32'hFFFF_FFFF);
        apb_rd_check(rw_s, 8'hFC, 32'h0, 32'hFFFF_FFFF);
        apb_wr(rw_s, 8'hC0, 32'hFFFF_FFFF);
        apb_xfer(rw_s, 1'b0, 8'h03, 32'h0, rw_v, rw_e);   // misaligned: the word at 0x00
        if (rw_e !== 1'b0) `TB_ERR(("ERROR regs_walk: misaligned read answered PSLVERR"))
        apb_xfer(rw_s, 1'b0, 8'h82, 32'h0, rw_v, rw_e);
        if (rw_v !== 32'h0) `TB_ERR(("ERROR regs_walk: unmapped 0x82 read %h", rw_v))
    end

    // LOCK: every pattern, read back (WAYS > 1)
    if (WAYS > 1)
        for (rw_s = 0; rw_s < 2; rw_s = rw_s + 1) begin
            for (rw_k = 0; rw_k < (1 << WAYS); rw_k = rw_k + 1) begin
                apb_wr(rw_s, RW_LOCK, rw_k);
                apb_rd_check(rw_s, RW_LOCK, rw_k, 32'hFFFF_FFFF);
            end
            apb_wr(rw_s, RW_LOCK, 32'h0);
            lockm[rw_s] = 4'h0;
        end

    // MDELEG: every minimum privilege and RESP, against every access level
    if (`SU_MODE_EN != 0) begin
        for (rw_s = 0; rw_s < 2; rw_s = rw_s + 1)
            for (rw_p = 0; rw_p < 32; rw_p = rw_p + 1) begin
                rw_w = rw_p % 4; rw_r = (rw_p / 4) % 4;
                rw_lvl(3);
                apb_wr(rw_s, RW_MD, {23'h0, rw_p[4], 4'h0, rw_r[1:0], rw_w[1:0]});
                apb_rd_check(rw_s, RW_MD, {23'h0, rw_p[4], 4'h0, (rw_r == 2) ? 2'd3 : rw_r[1:0], (rw_w == 2) ? 2'd3 : rw_w[1:0]}, 32'hFFFF_FFFF);
                for (rw_l = 0; rw_l < 4; rw_l = rw_l + 1) if (rw_l != 2) begin
                    rw_lvl(rw_l);
                    // read: STATUS (allowed when the level reaches the minimum)
                    rw_ok = (rw_l >= ((rw_r == 2) ? 3 : rw_r));
                    apb_xfer(rw_s, 1'b0, RW_LOCK, 32'h0, rw_v, rw_e);
                    if (rw_ok ? (rw_e !== 1'b0) : (rw_e !== rw_p[4]) || (rw_v !== 32'h0))
                        `TB_ERR(("ERROR regs_walk %0s: MDELEG %h level %0d read: PSLVERR %b data %h", rw_s ? "D" : "I", rw_p, rw_l, rw_e, rw_v))
                    // write: LOCK with its current value (0)
                    rw_ok = (rw_l >= ((rw_w == 2) ? 3 : rw_w));
                    apb_xfer(rw_s, 1'b1, RW_LOCK, 32'h0, rw_v, rw_e);
                    if (rw_ok ? (rw_e !== 1'b0) : (rw_e !== rw_p[4]))
                        `TB_ERR(("ERROR regs_walk %0s: MDELEG %h level %0d write: PSLVERR %b", rw_s ? "D" : "I", rw_p, rw_l, rw_e))
                    // MDELEG itself: machine only
                    apb_xfer(rw_s, 1'b1, RW_MD, 32'h0, rw_v, rw_e);
                    if ((rw_l == 3) ? (rw_e !== 1'b0) : (rw_e !== rw_p[4]))
                        `TB_ERR(("ERROR regs_walk %0s: MDELEG write at level %0d: PSLVERR %b", rw_s ? "D" : "I", rw_l, rw_e))
                    if (rw_l == 3) begin
                        rw_lvl(3);
                        apb_wr(rw_s, RW_MD, {23'h0, rw_p[4], 4'h0, rw_r[1:0], rw_w[1:0]});
                    end
                end
            end
        rw_lvl(3);
        apb_wr(0, RW_MD, 32'h10F); apb_wr(1, RW_MD, 32'h10F);
    end else begin
        // M-only: every access is a machine access, MDELEG reads its reset value
        for (rw_s = 0; rw_s < 2; rw_s = rw_s + 1)
            for (rw_l = 0; rw_l < 4; rw_l = rw_l + 1) begin
                rw_lvl(rw_l);
                apb_xfer(rw_s, 1'b1, RW_MD, 32'h0, rw_v, rw_e);
                apb_rd_check(rw_s, RW_MD, 32'h10F, 32'hFFFF_FFFF);
                apb_wr(rw_s, RW_LOCK, 32'h0);
            end
    end
    rw_lvl(3); apb_pprot_v = 3'b001; apb_psmode_v = 1'b0;

    // window registers (D): walking ones / zeros on BASE, every CFG size, enable
    for (rw_n = 0; rw_n < `UC_WINDOWS; rw_n = rw_n + 1) begin
        for (rw_k = 0; rw_k < 32; rw_k = rw_k + 1) begin
            apb_wr(1, 8'h40 + 8*rw_n, 32'h1 << rw_k);
            apb_rd_check(1, 8'h40 + 8*rw_n, 32'h1 << rw_k, 32'hFFFF_FFFF);
            apb_wr(1, 8'h40 + 8*rw_n, ~(32'h1 << rw_k));
            apb_rd_check(1, 8'h40 + 8*rw_n, ~(32'h1 << rw_k), 32'hFFFF_FFFF);
        end
        apb_wr(1, 8'h40 + 8*rw_n, 32'h7000_0000);       // outside the bench's address map: never hit
        for (rw_k = 0; rw_k < 32; rw_k = rw_k + 1) begin
            apb_wr(1, 8'h44 + 8*rw_n, {19'h0, rw_k[4:0], 7'h0, rw_k[0]});
            apb_rd_check(1, 8'h44 + 8*rw_n, {19'h0, (rw_k < 2) ? 5'd2 : rw_k[4:0], 7'h0, rw_k[0]}, 32'hFFFF_FFFF);
        end
        apb_wr(1, 8'h44 + 8*rw_n, 32'h0);
        apb_wr(1, 8'h40 + 8*rw_n, 32'h0);
    end

    // HPM_SEL 0-7 on both sides, traffic behind each
    for (rw_k = 0; rw_k < 8; rw_k = rw_k + 1) begin
        apb_wr(0, RW_CTRL, {25'h0, rw_k[2:0], 3'b000, 1'b1});
        apb_wr(1, RW_CTRL, {25'h0, rw_k[2:0], 1'b0, wb_want, 1'b0, 1'b1});
        rw_traffic(rw_k * 8 * LW);
        if (!WB_POSSIBLE) begin                         // uncached accesses (a write-back build would clean first)
            apb_wr(1, RW_CTRL, {25'h0, rw_k[2:0], 1'b0, wb_want, 1'b0, 1'b0});
            for (rw_t = 0; rw_t < 4; rw_t = rw_t + 1) d_load(A(9000 + rw_t), 3'd2);
            d_wait_idle;
            cache_en(1, 1'b1);
        end
    end
    cache_en(0, 1'b1); cache_en(1, 1'b1);

    // maintenance ranges of every magnitude (1 B to 2 GB, any start), any
    // command, both sides, resident lines around them
    for (rw_t = 0; rw_t < 24; rw_t = rw_t + 1) begin
        rw_x = $random(tseed);
        rw_traffic((rw_x[15:4] % 1536) * 8);           // I below word 12336: the counter traffic misses
        rw_s = rw_x[0];
        rw_v = $random(tseed);
        apb_wr(rw_s, 8'h10, A(rw_v[13:0]) | rw_v[15:14]);
        rw_v = $random(tseed);
        apb_wr(rw_s, 8'h14, ((32'h1 << rw_x[20:16]) - 32'h1) & rw_v | (32'h1 << rw_x[20:16]));
        apb_wr(rw_s, 8'h18, {29'h0, (rw_t % 5 == 4), (rw_x[22:21] == 2'd0) ? 2'd1 : rw_x[22:21]});
        rw_n = 0;
        apb_xfer(rw_s, 1'b0, RW_STAT, 32'h0, rw_v, rw_e);
        while (rw_v[2] && (rw_n < 100000)) begin apb_xfer(rw_s, 1'b0, RW_STAT, 32'h0, rw_v, rw_e); rw_n = rw_n + 1; end
        if (rw_n >= 100000) `TB_ERR(("ERROR regs_walk: MAINT_BUSY never cleared"))
    end
    i_wait_idle; d_wait_idle;

    // counters 0-3: all ones (back door), read, one more event wraps them
    u_icache.u_apb.g_cnt[0].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    u_icache.u_apb.g_cnt[1].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    u_icache.u_apb.g_cnt[2].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    u_dcache.u_apb.g_cnt[0].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    u_dcache.u_apb.g_cnt[1].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    u_dcache.u_apb.g_cnt[2].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    u_dcache.u_apb.g_cnt[3].g_c.u_cnt.q_o = 32'hFFFF_FFFF;
    for (rw_s = 0; rw_s < 2; rw_s = rw_s + 1)
        for (rw_k = 0; rw_k < (rw_s ? 4 : 3); rw_k = rw_k + 1)
            apb_rd_check(rw_s, RW_CNT0 + 4*rw_k, 32'hFFFF_FFFF, 32'hFFFF_F000);
    rw_traffic(12800);                              // lines no earlier traffic touched
    for (rw_t = 0; rw_t < 48; rw_t = rw_t + 1) d_store(A(30000 + 64*rw_t), 3'd2, $random, HART_D);
    d_wait_idle; wait_wbuf_empty;
    for (rw_s = 0; rw_s < 2; rw_s = rw_s + 1)
        for (rw_k = 0; rw_k < 3; rw_k = rw_k + 1)
            apb_rd_check(rw_s, RW_CNT0 + 4*rw_k, 32'h0, 32'hFFFF_F000);
    for (rw_s = 0; rw_s < 2; rw_s = rw_s + 1)
        for (rw_k = 0; rw_k < 4; rw_k = rw_k + 1)
            apb_wr(rw_s, RW_CNT0 + 4*rw_k, 32'h0);
    i_wait_idle; d_wait_idle; wait_wbuf_empty;
    rw_hi_go = 1'b1;
    #1;
    if (PF_I) begin
        apb_rd_check(0, 8'h34, 32'hFFFF_FFFF, 32'hFFFF_F000); apb_rd_check(0, 8'h38, 32'hFFFF_FFFF, 32'hFFFF_F000);
        apb_wr(0, 8'h34, 32'h0); apb_wr(0, 8'h38, 32'h0);
        apb_rd_check(0, 8'h34, 32'h0, 32'hFFFF_F000); apb_rd_check(0, 8'h38, 32'h0, 32'hFFFF_F000);
    end
    if (PF_D) begin
        apb_rd_check(1, 8'h34, 32'hFFFF_FFFF, 32'hFFFF_F000); apb_rd_check(1, 8'h38, 32'hFFFF_FFFF, 32'hFFFF_F000);
        apb_wr(1, 8'h34, 32'h0); apb_wr(1, 8'h38, 32'h0);
        apb_rd_check(1, 8'h34, 32'h0, 32'hFFFF_F000); apb_rd_check(1, 8'h38, 32'h0, 32'hFFFF_F000);
    end
    if (WB_POSSIBLE) begin
        apb_rd_check(1, 8'h60, 32'hFFFF_FFFF, 32'hFFFF_F000);
        apb_wr(1, 8'h60, 32'h0);
        apb_rd_check(1, 8'h60, 32'h0, 32'hFFFF_F000);
    end
    stimulus_done = 1'b1;
end
