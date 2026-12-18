// regs_maint (build stage 4): the register block of both caches (spec 7).
// Reset values and unmapped offsets; MDELEG (privilege of the other registers,
// RESP selecting PSLVERR or ignore; with SU_MODE_EN = 0 every access is a
// machine access); the event counters against the bench's own counts (D-side
// read accesses and fills exact, write clears); hpm_event_o with HPM_SEL = 0
// (one pulse per fill) and 1 (one per read access); MAINT range invalidate,
// flush (write-through: same as invalidate), clean (no effect), whole cache and
// a range covering every set, ranges crossing the top of the address space
// (D_PREFETCH off: exact fill counts); a WT_WB build
// in write-through mode: INV_ALL and a whole-cache invalidate never walk; then
// random traffic with maintenance commands.
localparam [7:0] RM_CTRL = 8'h00, R_STAT = 8'h04, R_MDELEG = 8'h0C, R_MADDR = 8'h10, R_MSIZE = 8'h14,
                 R_MCMD = 8'h18, R_CACC = 8'h20, R_CMISS = 8'h24, R_CFILL = 8'h28;
integer rm_k, rm_f0, rm_h0, rm_j, rm_s, rm_n;
reg [31:0] rm_v;
reg        rm_e;

task rm_maint;                                      // command, then wait for MAINT_BUSY low
    input integer s;
    input [31:0]  addr;
    input [31:0]  size;
    input [2:0]   cmd;
    integer       t;
    begin
        apb_wr(s, R_MADDR, addr);
        apb_wr(s, R_MSIZE, size);
        apb_wr(s, R_MCMD, {29'h0, cmd});
        t = 0;
        apb_xfer(s, 1'b0, R_STAT, 32'h0, rm_v, rm_e);
        while (rm_v[2] && (t < 10000)) begin apb_xfer(s, 1'b0, R_STAT, 32'h0, rm_v, rm_e); t = t + 1; end
        if (t >= 10000) `TB_ERR(("ERROR regs_maint: MAINT_BUSY never cleared"))
    end
endtask

task rm_lines;                                      // load n lines from word w, count fills
    input integer w;
    input integer n;
    input integer exp;
    integer       k;
    begin
        rm_f0 = n_fill[1];
        for (k = 0; k < n*LW; k = k + 1) d_load(A(w + k), 3'd2);
        d_wait_idle;
        if ((exp >= 0) && (n_fill[1] - rm_f0 != exp))
            `TB_ERR(("ERROR regs_maint @%0t: %0d fills for %0d lines at word %0d, expected %0d", $realtime, n_fill[1] - rm_f0, n, w, exp))
    end
endtask

initial begin
    wait_ready;
    // reset values, unmapped offsets
    for (rm_s = 0; rm_s < 2; rm_s = rm_s + 1) begin
        apb_rd_check(rm_s, RM_CTRL,   32'h0,   32'hFFFF_FFFF);
        apb_rd_check(rm_s, R_MDELEG, 32'h10F, 32'hFFFF_FFFF);
        apb_rd_check(rm_s, 8'h7C,    32'h0,   32'hFFFF_FFFF);
        apb_wr(rm_s, 8'h7C, 32'hFFFF_FFFF);
        apb_rd_check(rm_s, 8'h7C,    32'h0,   32'hFFFF_FFFF);
    end
    // MDELEG
    apb_pprot_v = 3'b000; apb_psmode_v = 1'b0;               // user
    apb_xfer(1, 1'b0, RM_CTRL, 32'h0, rm_v, rm_e);
    if (rm_e !== ((`SU_MODE_EN != 0) ? 1'b1 : 1'b0)) `TB_ERR(("ERROR regs_maint: user CTRL read PSLVERR=%b", rm_e))
    apb_xfer(1, 1'b1, R_MDELEG, 32'h0, rm_v, rm_e);         // a user write to MDELEG
    apb_pprot_v = 3'b001;
    apb_rd_check(1, R_MDELEG, (`SU_MODE_EN != 0) ? 32'h10F : 32'h10F, 32'hFFFF_FFFF);
    if (`SU_MODE_EN != 0) begin
        apb_wr(1, R_MDELEG, 32'h0000_0107);                  // reads from supervisor, writes M
        apb_pprot_v = 3'b001; apb_psmode_v = 1'b1;           // supervisor
        apb_xfer(1, 1'b0, RM_CTRL, 32'h0, rm_v, rm_e);
        if (rm_e !== 1'b0) `TB_ERR(("ERROR regs_maint: supervisor read denied"))
        apb_xfer(1, 1'b1, RM_CTRL, 32'h1, rm_v, rm_e);
        if (rm_e !== 1'b1) `TB_ERR(("ERROR regs_maint: supervisor write allowed"))
        apb_xfer(1, 1'b0, R_MDELEG, 32'h0, rm_v, rm_e);
        if (rm_e !== 1'b1) `TB_ERR(("ERROR regs_maint: supervisor MDELEG read allowed"))
        apb_pprot_v = 3'b001; apb_psmode_v = 1'b0;
        apb_wr(1, R_MDELEG, 32'h0000_000B);                  // RESP 0, reads M, writes reserved 2 -> 3
        apb_rd_check(1, R_MDELEG, 32'h0000_000F, 32'hFFFF_FFFF);
        apb_pprot_v = 3'b000;
        apb_xfer(1, 1'b1, RM_CTRL, 32'h1, rm_v, rm_e);         // ignored, no error
        if (rm_e !== 1'b0) `TB_ERR(("ERROR regs_maint: ignored write answered PSLVERR"))
        apb_xfer(1, 1'b0, R_MDELEG, 32'h0, rm_v, rm_e);
        if ((rm_e !== 1'b0) || (rm_v !== 32'h0)) `TB_ERR(("ERROR regs_maint: ignored read %h err %b", rm_v, rm_e))
        apb_pprot_v = 3'b001;
        apb_rd_check(1, RM_CTRL, 32'h0, 32'h1);
        apb_wr(1, R_MDELEG, 32'h0000_010F);
    end
    apb_pprot_v = 3'b001; apb_psmode_v = 1'b0;

    cache_en(0, 1'b1); cache_en(1, 1'b1);
    d_idle_pct = 0; i_idle_pct = 0;
    // counters: clear, then exact D-side accesses and fills
    apb_wr(1, R_CACC, 0); apb_wr(1, R_CMISS, 0); apb_wr(1, R_CFILL, 0);
    rm_f0 = n_fill[1];
    for (rm_k = 0; rm_k < 4*LW; rm_k = rm_k + 1) d_load(A(8192 + rm_k), 3'd2);
    d_wait_idle;
    apb_rd_check(1, R_CACC,  4*LW,                32'hFFFF_FFFF);
    apb_rd_check(1, R_CMISS, n_fill[1] - rm_f0,   32'hFFFF_FFFF);
    apb_xfer(1, 1'b0, R_CFILL, 32'h0, rm_v, rm_e);
    if (rm_v < 4) `TB_ERR(("ERROR regs_maint: CNT_FILL_CYC %0d after 4 misses", rm_v))
    apb_wr(1, R_CMISS, 0);
    apb_rd_check(1, R_CMISS, 0, 32'hFFFF_FFFF);
    // hpm_event_o: misses, then read accesses
    rm_h0 = n_hpm[1]; rm_f0 = n_fill[1];
    for (rm_k = 0; rm_k < 4*LW; rm_k = rm_k + 1) d_load(A(8192 + 64*LW + rm_k), 3'd2);
    d_wait_idle; repeat (4) @(posedge hclk);
    if (n_hpm[1] - rm_h0 != n_fill[1] - rm_f0)
        `TB_ERR(("ERROR regs_maint: %0d HPM miss pulses for %0d fills", n_hpm[1] - rm_h0, n_fill[1] - rm_f0))
    apb_wr(1, RM_CTRL, 32'h0000_0011);                        // EN, HPM_SEL = 1
    apb_rd_check(1, RM_CTRL, 32'h0000_0011, 32'h0000_007F);
    repeat (4) @(posedge hclk);
    rm_h0 = n_hpm[1];
    for (rm_k = 0; rm_k < 3*LW; rm_k = rm_k + 1) d_load(A(8192 + rm_k), 3'd2);
    d_wait_idle; repeat (4) @(posedge hclk);
    if (n_hpm[1] - rm_h0 != 3*LW) `TB_ERR(("ERROR regs_maint: %0d HPM access pulses, expected %0d", n_hpm[1] - rm_h0, 3*LW))
    apb_wr(1, RM_CTRL, 32'h0000_0001);
    rm_h0 = n_hpm[0];
    i_fetch(A(0)); i_wait_idle; repeat (4) @(posedge hclk);
    if (n_hpm[0] == rm_h0) `TB_ERR(("ERROR regs_maint: no I-side HPM miss pulse"))

    // maintenance (D-side): 4 resident lines at word 8192
    // (exact fill counts: D_PREFETCH off here, back on for the random traffic)
    apb_wr(1, R_FEAT, feat_on(1'b1) & ~32'hC);
    rm_lines(8192, 4, -1);                                   // make them resident
    rm_lines(8192, 4, 0);
    rm_maint(1, A(8192 + LW), 2*LW*4, 3'b001);               // invalidate lines 1-2
    rm_lines(8192, 4, 2);
    rm_maint(1, A(8192) + 4, 4, 3'b011);                     // flush, inside line 0
    rm_lines(8192, 4, 1);
    rm_maint(1, A(8192), 4*LW*4, 3'b010);                    // clean: no effect
    rm_lines(8192, 4, 0);
    rm_maint(1, 32'h0, 32'h0, 3'b101);                       // the whole cache
    rm_lines(8192, 4, 4);
    rm_maint(1, A(8192), `D_SIZE_KB*1024, 3'b001);           // a range covering every set
    rm_lines(8192, 4, 4);
    rm_maint(1, A(8192), 32'h0, 3'b001);                     // empty range
    rm_lines(8192, 4, 0);
    // ranges crossing the top of the address space: from byte 2, 0xFFFF_FFFF bytes (every set);
    // the last line and the first two (their three sets only)
    rm_maint(1, 32'h2, 32'hFFFF_FFFF, 3'b001);
    rm_lines(8192, 4, 4);
    rm_n = 0;
    for (rm_k = 0; rm_k < 4; rm_k = rm_k + 1) begin
        rm_j = (A(8192 + rm_k*LW) >> (LWB + 2)) % D_SETS;
        if ((rm_j == D_SETS - 1) || (rm_j == 0) || (rm_j == 1)) rm_n = rm_n + 1;
    end
    rm_maint(1, 32'h0 - LW*4, 3*LW*4, 3'b001);
    rm_lines(8192, 4, rm_n);
    // I-side whole-cache invalidate
    for (rm_k = 0; rm_k < LW; rm_k = rm_k + 1) i_fetch(A(rm_k));
    i_wait_idle;
    rm_maint(0, 32'h0, 32'h0, 3'b101);
    rm_f0 = n_fill[0];
    i_fetch(A(0)); i_wait_idle;
    if (n_fill[0] == rm_f0) `TB_ERR(("ERROR regs_maint: I fetch hit after the whole-cache invalidate"))

`ifdef WP_WT_WB
    // a write-back-capable D-cache in write-through mode (nothing ever dirty): INV_ALL and a
    // whole-cache invalidate clear at once, MAINT_BUSY never reads 1
    if (!wbm_m) begin
        d_wait_idle; wait_wbuf_empty;
        inv_all(1);
        apb_xfer(1, 1'b0, R_STAT, 32'h0, rm_v, rm_e);
        if (rm_v[2]) `TB_ERR(("ERROR regs_maint: INV_ALL with nothing dirty still walks (MAINT_BUSY)"))
        apb_wr(1, R_MCMD, 32'h5);
        apb_xfer(1, 1'b0, R_STAT, 32'h0, rm_v, rm_e);
        if (rm_v[2]) `TB_ERR(("ERROR regs_maint: a whole-cache invalidate with nothing dirty still walks (MAINT_BUSY)"))
        rm_lines(8192, 4, 4);
    end
`endif

    // random traffic, maintenance in between
    apb_wr(1, R_FEAT, feat_on(1'b1));
    for (rm_j = 0; rm_j < 6; rm_j = rm_j + 1) begin
        fork
            i_rand(120, 0, 6144, 15, 5, 10);
            d_rand(200, 4096, 12288, 45, 5, 10);
        join
        i_wait_idle; d_wait_idle;
        rm_n = 1 + ($random(tseed) & 7);
        rm_maint(rm_j & 1, A(4096 + ($random(tseed) & 32'h1FFF)), rm_n*LW*4, 3'b001);
    end
    stimulus_done = 1'b1;
end
