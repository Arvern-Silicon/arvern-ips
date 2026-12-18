// prog_init (PROG_CFG builds; skipped otherwise): the controller programmed by
// software through APB. The DUT's reset values are not the device's.
//   A. AUTO_INIT = 0: a request is queued and waits; no command, no read data,
//      INIT_DONE low, until CTRL.EN (the request then completes)
//   B. every register reads its reset value; WARL clamps at both ends; a write
//      without privilege or with a partial strobe is PSLVERR and ignored;
//      unmapped offsets read 0
//   C. the device's geometry and timings programmed and read back, CTRL.EN:
//      the programmed power-up wait from CTRL.EN, initialisation, then
//      traffic (the model checks every timing, the scoreboard every word);
//      CTRL.EN cannot be cleared
//   D. under traffic, CL 3 -> 2 with RD_LAT - 1, a longer RCD and a short
//      power-up wait, CTRL.REINIT:
//      the accepted requests drain, the device is initialised again, traffic
//      goes on with exact data
//   E. every register written with alternating bit patterns (unused PADDR[1:0]
//      and PPROT[2:1] set) and read, then the values of D restored
//   F. two more REINITs under traffic: RAS, RC, RP, RFC one cycle longer, then
//      RAS, RC, RP, RCD, RFC at the device's values (each timing's parity both
//      ways in the engine's copy); a REINIT to RD_LAT 8 with no traffic and back
//   G. a REINIT to the smallest geometry (2 column bits, 11 row bits): every
//      port writes then reads words whose address bits above that size walk and
//      vary (ignored by the controller: each write / read pair still exact; the
//      low bits differ per port and step), then a REINIT to the device's
//   H. CTRL.REINIT written twice under traffic: one re-initialisation with the registers' values
//   I. CTRL.REINIT at every phase of a refresh with a bank open (RANK_SEQ: both chips' copies)
//   J. a REINIT at every column-bits and row-bits value and the other chip setting, then the
//      device's geometry with traffic
//   K. (PROG_RDL_ADJ only) every RD_LAT from 2 to 15, a two-word read from every port at each
//   L. a REINIT with unchanged timings and a power-up wait longer than both the refresh interval and
//      tRAS(max), rows open: the rows are closed first and the refreshes go on through the wait (the
//      model checks both); the words written before read back exact
// PROG_RDL_ADJ (wrong capture latency) and PROG_REFI (refresh interval) are the
// negative controls' knobs.
`ifndef PROG_RDL_ADJ
 `define PROG_RDL_ADJ 0
`endif
`ifndef PROG_REFI
 `define PROG_REFI `T_REFI
`endif
localparam [7:0] PI_CTRL = 8'h00, PI_STAT = 8'h04, PI_GEOM = 8'h08, PI_TIM0 = 8'h0C,
                 PI_TIM1 = 8'h10, PI_TIM2 = 8'h14, PI_EMRS = 8'h18;
localparam [31:0] PI_TWO = (NCS > 1) ? 1 : 0;
localparam  [4:0] PI_RRD = `T_RRD, PI_RAS = `T_RAS, PI_RC = `T_RC, PI_RP = `T_RP, PI_RCD = `T_RCD,
                  PI_RDWR = `T_RDWR, PI_MRD = `T_MRD, PI_RFC = `T_RFC, PI_WR = `T_WR, PI_RCD1 = `T_RCD + 1;
localparam  [3:0] PI_ROWW = ROW_W, PI_DEVR = DEV_ROWB, PI_COLW = COL_W, PI_DCOL = DUT_COLW,
                  PI_RDL0 = `RD_LAT + 2, PI_RDL = `RD_LAT + `PROG_RDL_ADJ, PI_RDLM = `RD_LAT - 1 + `PROG_RDL_ADJ;
localparam [15:0] PI_IW = INIT_W;
localparam [11:0] PI_REFI = `PROG_REFI;
localparam        PI_EE = (`EMRS_EN != 0), PI_RS = (NCS > 1) && (`RANK_SEQ != 0);
integer    pi_k;
reg [31:0] pi_v, pi_w;
reg        pi_busy_seen;

task pi_chk;
    input  [7:0] a;
    input [31:0] exp;
    begin
        apb_read(a, pi_v);
        if (pi_v !== exp) begin
            $display("ERROR prog_init @%0t: register %h reads %h, expected %h", $realtime, a, pi_v, exp);
            errors = errors + 1;
        end
    end
endtask

task pi_wr_err;                                     // a write that must be refused
    input  [7:0] a;
    input [31:0] d;
    input  [2:0] prot;
    input  [3:0] strb;
    reg          e;
    begin
        @(posedge hclk); #1;
        apb_sel = 1'b1; apb_wr = 1'b1; apb_addr = a; apb_wdata = d; apb_prot = prot; apb_strb = strb;
        @(posedge hclk); #1;
        apb_en = 1'b1;
        #1 e = apb_err;
        @(posedge hclk); #1;
        apb_sel = 1'b0; apb_en = 1'b0; apb_wr = 1'b0; apb_prot = 3'b001; apb_strb = 4'hF;
        if (e !== 1'b1) begin
            $display("ERROR prog_init @%0t: write to %h (PPROT %b, PSTRB %h) without PSLVERR", $realtime, a, prot, strb);
            errors = errors + 1;
        end
    end
endtask

function [31:0] pi_tim0;
    input [3:0] cl;
    input [4:0] rcd;
    begin
        pi_tim0 = {3'h0, PI_RRD, PI_RAS, PI_RC, PI_RP, rcd, cl};
    end
endfunction
function [31:0] pi_tim0x;                           // CL 2, RRD as the device, the others given
    input [4:0] rcd;
    input [4:0] ras;
    input [4:0] rc;
    input [4:0] rp;
    begin
        pi_tim0x = {3'h0, PI_RRD, ras, rc, rp, rcd, 4'd2};
    end
endfunction
function [31:0] pi_tim1x;
    input [3:0] rdl;
    input [4:0] rfc;
    begin
        pi_tim1x = {8'h0, rdl, PI_RDWR, PI_MRD, rfc, PI_WR};
    end
endfunction
task pi_reinit;                                     // CTRL.REINIT under traffic, then traffic
    input [31:0] t0;
    input [31:0] t1;
    begin
        fork
            begin
                port_random(0, 120);
                if (NP > 1) port_random(1, 40);
            end
            begin
                repeat (200) @(posedge hclk);
                apb_write(PI_TIM0, t0);
                apb_write(PI_TIM1, t1);
                apb_write(PI_CTRL, 32'h2);
                apb_read(PI_STAT, pi_v);
                pi_k = 0;
                while (pi_v[1] && (pi_k < 100000)) begin apb_read(PI_STAT, pi_v); pi_k = pi_k + 1; end
                if (pi_v[1:0] !== 2'b01) begin
                    $display("ERROR prog_init @%0t: STATUS %h after the re-initialisation", $realtime, pi_v);
                    errors = errors + 1;
                end
            end
        join
        port_random(0, 100);
        wait_reads;
    end
endtask
task pi_reinit_geom;                                // GEOM, CTRL.REINIT, no traffic
    input [31:0] g;
    begin
        wait_reads;
        apb_write(PI_GEOM, g);
        apb_write(PI_CTRL, 32'h2);
        apb_read(PI_STAT, pi_v);
        pi_w = 0;
        while (pi_v[1] && (pi_w < 100000)) begin apb_read(PI_STAT, pi_v); pi_w = pi_w + 1; end
        if (pi_v[1:0] !== 2'b01) begin
            $display("ERROR prog_init @%0t: STATUS %h after the re-initialisation", $realtime, pi_v);
            errors = errors + 1;
        end
    end
endtask
task automatic pi_alias;                            // (G) one port: write, then read, each address
    input integer pp;
    integer       ab, ar;
    reg  [AW-1:0] aa;
    begin
        for (ab = 15; ab < AW + 24; ab = ab + 1) begin
            ar = $random;
            aa = (ab < AW) ? ({{(AW-1){1'b0}}, 1'b1} << ab) : ar;
            aa = (aa & ~{{(AW-15){1'b0}}, 15'h7FFF}) | {pp[1:0], 7'h0, ab[4:0], 1'b0};
            port_write(pp, aa, 1, 0, $random, 4'hf);
            port_read(pp, aa, 1, 0);
        end
    end
endtask
localparam  [4:0] PI_RAS1 = `T_RAS + 1, PI_RC1 = `T_RC + 1, PI_RP1 = `T_RP + 1, PI_RFC1 = `T_RFC + 1;
reg  [31:0] pi_keep [0:6];

function [31:0] pi_tim1;
    input [3:0] rdl;
    begin
        pi_tim1 = {8'h0, rdl, PI_RDWR, PI_MRD, PI_RFC, PI_WR};
    end
endfunction

initial begin
`ifndef PROG_CFG
    $display(" prog_init: PROG_CFG builds only, SKIPPED");
    stimulus_done = 1'b1;
`else
    while ((hrst_n !== 1'b1) || (mrst_n !== 1'b1)) @(posedge hclk);
    // A. (a request is queued, then waits: no read data, no command, until CTRL.EN)
    @(posedge hclk); #1;
    req_valid[0] = 1'b1; req_write[0] = 1'b0; req_wrap[0] = 1'b0; req_len[0 +: 5] = 5'd1; req_addr[0 +: AW] = {AW{1'b0}};
    @(posedge hclk);
    while (req_ready[0] !== 1'b1) @(posedge hclk);
    #1 req_valid[0] = 1'b0;
    for (pi_k = 0; pi_k < 3000; pi_k = pi_k + 1) begin
        @(posedge hclk);
        if ((init_done !== 1'b0) || (cs_n_o !== {NCS{1'b1}}) || (rvalid[0] !== 1'b0)) begin
            $display("ERROR prog_init @%0t: before CTRL.EN: init_done %b, cs_n %b, rvalid %b", $realtime, init_done, cs_n_o, rvalid[0]);
            errors = errors + 1;
            pi_k = 3000;
        end
    end
    pi_chk(PI_STAT, 32'h2);
    // B. reset values
    pi_chk(PI_CTRL, 32'h0);
    pi_chk(PI_GEOM, {14'h0, PI_RS, PI_TWO[0], 4'h0, PI_ROWW, 4'h0, PI_DCOL});
    pi_chk(PI_TIM0, {3'h0, 5'd2, 5'd5, 5'd7, 5'd3, 5'd3, 4'd3});
    pi_chk(PI_TIM1, {8'h0, PI_RDL0, 5'd8, 5'd2, 5'd9, 5'd2});
    pi_chk(PI_TIM2, {16'd20, 4'h0, 12'd793});
    pi_chk(PI_EMRS, {PI_EE, 31'h0});
    pi_chk(8'h1C, 32'h0);
    pi_chk(8'h40, 32'h0);
    pi_chk(8'hFC, 32'h0);
    // WARL
    apb_write(PI_TIM0, 32'h0);          pi_chk(PI_TIM0, {3'h0, 5'd1, 5'd1, 5'd1, 5'd1, 5'd1, 4'd2});
    apb_write(PI_TIM0, 32'hFFFF_FFFF);  pi_chk(PI_TIM0, {3'h0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 4'd3});
    apb_write(PI_TIM1, 32'h0);          pi_chk(PI_TIM1, {8'h0, 4'd2, 5'd1, 5'd1, 5'd1, 5'd1});
    apb_write(PI_TIM1, 32'hFFFF_FFFF);  pi_chk(PI_TIM1, {8'h0, 4'd15, 5'd31, 5'd31, 5'd31, 5'd30});
    apb_write(PI_TIM2, 32'h0);          pi_chk(PI_TIM2, {16'd1, 4'h0, 12'd64});
    apb_write(PI_TIM2, 32'hFFFF_FFFF);  pi_chk(PI_TIM2, {16'hFFFF, 4'h0, 12'hFFF});
    apb_write(PI_GEOM, 32'h0);          pi_chk(PI_GEOM, {14'h0, 2'b00, 4'h0, 4'd11, 4'h0, 4'd2});
    apb_write(PI_GEOM, 32'hFFFF_FFFF);  pi_chk(PI_GEOM, {14'h0, PI_TWO[0], PI_TWO[0], 4'h0, PI_ROWW, 4'h0, PI_DCOL});
    apb_write(PI_EMRS, 32'h0);          pi_chk(PI_EMRS, 32'h0);
    apb_write(PI_CTRL, 32'h0);          pi_chk(PI_CTRL, 32'h0);
    // refused writes
    apb_write(PI_TIM2, {16'd300, 4'h0, 12'd500});
    pi_wr_err(PI_TIM2, 32'h1234_5678, 3'b000, 4'hF);
    pi_wr_err(PI_TIM2, 32'h1234_5678, 3'b001, 4'h3);
    pi_wr_err(PI_TIM2, 32'h1234_5678, 3'b001, 4'h0);
    pi_wr_err(PI_CTRL, 32'h1,         3'b000, 4'hF);
    pi_chk(PI_TIM2, {16'd300, 4'h0, 12'd500});
    pi_chk(PI_CTRL, 32'h0);
    if (init_done !== 1'b0) begin $display("ERROR prog_init: an unprivileged CTRL.EN started the controller"); errors = errors + 1; end
    // C.
    pi_w = {14'h0, PI_RS, PI_TWO[0], 4'h0, PI_DEVR, 4'h0, PI_COLW};
    apb_write(PI_GEOM, pi_w);                       pi_chk(PI_GEOM, pi_w);
    apb_write(PI_TIM0, pi_tim0(4'd3, PI_RCD));      pi_chk(PI_TIM0, pi_tim0(4'd3, PI_RCD));
    apb_write(PI_TIM1, pi_tim1(PI_RDL)); pi_chk(PI_TIM1, pi_tim1(PI_RDL));
    pi_w = {PI_IW, 4'h0, PI_REFI};
    apb_write(PI_TIM2, pi_w);                       pi_chk(PI_TIM2, pi_w);
    apb_write(PI_EMRS, {PI_EE, 31'h0});   pi_chk(PI_EMRS, {PI_EE, 31'h0});
    apb_write(PI_CTRL, 32'h1);
    // (the power-up wait runs from CTRL.EN, with the programmed value)
    pi_k = 0;
    while (cs_n_o === {NCS{1'b1}}) begin @(posedge clk_mem); pi_k = pi_k + 1; end
    if ((pi_k < PI_IW - 4) || (pi_k > PI_IW + 8)) begin
        $display("ERROR prog_init: %0d memory cycles from CTRL.EN to the first command, power-up wait %0d", pi_k, PI_IW);
        errors = errors + 1;
    end
    pi_chk(PI_CTRL, 32'h1);
    while (init_done !== 1'b1) @(posedge hclk);
    repeat (2) @(posedge hclk);
    pi_chk(PI_STAT, 32'h1);
    apb_write(PI_CTRL, 32'h0);
    pi_chk(PI_CTRL, 32'h1);
    pi_chk(PI_STAT, 32'h1);
    port_write(0, mk_addr(0, 0, 1, 9'd0), 1, 0, 32'h11223344, 4'hf);
    for (pi_k = 1; pi_k < 16; pi_k = pi_k + 1)
        port_write(0, mk_addr(0, 0, 1, pi_k[8:0]), 1, 0, 32'ha5a5a5a5 ^ pi_k, pi_k[3:0]);
    for (pi_k = 0; pi_k < 16; pi_k = pi_k + 1) port_read(0, mk_addr(0, 0, 1, pi_k[8:0]), 1, 0);
    for (pi_k = 1; pi_k <= 16; pi_k = pi_k + 1) begin
        port_write(0, mk_addr(pi_k[0], pi_k[2:1], pi_k[7:0], 9'd16), pi_k, 0, 32'h01000000 * pi_k, 4'hf);
        port_read (0, mk_addr(pi_k[0], pi_k[2:1], pi_k[7:0], 9'd16), pi_k, 0);
    end
    wait_reads;
    fork
        port_random(0, 200);
        if (NP > 1) port_random(1, 200);
    join
    wait_reads;
    // D.
    pi_busy_seen = 1'b0;
    fork
        begin
            port_random(0, 150);
            if (NP > 1) port_random(1, 50);
        end
        begin
            repeat (300) @(posedge hclk);
            apb_write(PI_TIM0, pi_tim0(4'd2, PI_RCD1));
            apb_write(PI_TIM1, pi_tim1(PI_RDLM));
            apb_write(PI_TIM2, {16'd2, 4'h0, PI_REFI});   // the device is powered: a short wait
            apb_write(PI_CTRL, 32'h2);
            apb_read(PI_STAT, pi_v);
            pi_busy_seen = pi_v[1];
            pi_chk(PI_CTRL, 32'h1);
            pi_k = 0;
            while (pi_v[1] && (pi_k < 100000)) begin apb_read(PI_STAT, pi_v); pi_k = pi_k + 1; end
            if (pi_v[1:0] !== 2'b01) begin
                $display("ERROR prog_init @%0t: STATUS %h after the re-initialisation", $realtime, pi_v);
                errors = errors + 1;
            end
        end
    join
    if (!pi_busy_seen) begin $display("ERROR prog_init: STATUS.BUSY not set by CTRL.REINIT"); errors = errors + 1; end
    if (dut.u_engine.c_cl !== 2'd2) begin $display("ERROR prog_init: the engine runs CL %0d after the re-initialisation", dut.u_engine.c_cl); errors = errors + 1; end
    fork
        port_random(0, 200);
        if (NP > 1) port_random(1, 200);
    join
    wait_reads;
    // E. (CTRL not written: bit 1 would start a REINIT)
    for (pi_k = 2; pi_k <= 6; pi_k = pi_k + 1) apb_read(pi_k * 4, pi_keep[pi_k]);
    apb_prot = 3'b111;
    for (pi_k = 2; pi_k <= 6; pi_k = pi_k + 1) begin
        apb_write(pi_k * 4 + 3, 32'h5555_5555); apb_read(pi_k * 4 + 1, pi_v);
        apb_write(pi_k * 4 + 2, 32'hAAAA_AAAA); apb_read(pi_k * 4 + 3, pi_v);
        apb_write(pi_k * 4 + 1, 32'h5555_5555); apb_read(pi_k * 4 + 2, pi_v);
    end
    apb_prot = 3'b001;
    for (pi_k = 2; pi_k <= 6; pi_k = pi_k + 1) begin
        apb_write(pi_k * 4, pi_keep[pi_k]);
        pi_chk(pi_k * 4, pi_keep[pi_k]);
    end
    // F.
    pi_reinit(pi_tim0x(PI_RCD1, PI_RAS1, PI_RC1, PI_RP1), pi_tim1x(PI_RDLM, PI_RFC1));
    pi_reinit(pi_tim0x(PI_RCD, PI_RAS, PI_RC, PI_RP), pi_tim1x(PI_RDLM, PI_RFC));
    // (a capture latency of 8 in the engine, no traffic: then back)
    for (pi_k = 0; pi_k < 2; pi_k = pi_k + 1) begin
        apb_write(PI_TIM1, pi_tim1x((pi_k == 0) ? 4'd8 : PI_RDLM, PI_RFC));
        apb_write(PI_CTRL, 32'h2);
        apb_read(PI_STAT, pi_v);
        pi_w = 0;
        while (pi_v[1] && (pi_w < 100000)) begin apb_read(PI_STAT, pi_v); pi_w = pi_w + 1; end
        if (dut.u_engine.c_rdl !== ((pi_k == 0) ? 4'd8 : PI_RDLM)) begin
            $display("ERROR prog_init: the engine runs RD_LAT %0d", dut.u_engine.c_rdl); errors = errors + 1;
        end
    end
    port_random(0, 100);
    wait_reads;
    // H. CTRL.REINIT written twice under traffic (the second while the first is pending): one
    // re-initialisation, with the registers' values
    apb_write(PI_TIM0, pi_tim0(4'd3, PI_RCD));
    apb_write(PI_TIM1, pi_tim1(PI_RDL));
    fork
        begin
            port_random(0, 150);
            if (NP > 1) port_random(1, 50);
        end
        begin
            repeat (200) @(posedge hclk);
            apb_write(PI_CTRL, 32'h2);
            apb_write(PI_CTRL, 32'h2);
            apb_read(PI_STAT, pi_v);
            pi_k = 0;
            while (pi_v[1] && (pi_k < 100000)) begin apb_read(PI_STAT, pi_v); pi_k = pi_k + 1; end
        end
    join
    wait_reads;
    if ((dut.u_engine.c_cl !== 2'd3) || (dut.u_engine.c_rdl !== PI_RDL)) begin
        $display("ERROR prog_init: after two REINIT writes the engine runs CL %0d RD_LAT %0d (registers: 3, %0d)", dut.u_engine.c_cl, dut.u_engine.c_rdl, PI_RDL);
        errors = errors + 1;
    end
    // I. CTRL.REINIT at every phase of a refresh, a bank open (the precharge and refresh of
    // every chip complete before the re-initialisation; the model checks tRFC per chip)
    for (pi_k = 0; pi_k < 12; pi_k = pi_k + 1) begin
        port_write(0, mk_addr(0, 0, pi_k[7:0], 9'd0), 1, 0, 32'h5100_0000 + pi_k, 4'hf);
        wait_reads;
        while (dut.u_engine.refc_q !== 12'd0) @(posedge clk_mem);
        repeat (pi_k) @(posedge clk_mem);
        apb_write(PI_CTRL, 32'h2);
        apb_read(PI_STAT, pi_v);
        pi_w = 0;
        while (pi_v[1] && (pi_w < 100000)) begin apb_read(PI_STAT, pi_v); pi_w = pi_w + 1; end
        port_read(0, mk_addr(0, 0, pi_k[7:0], 9'd0), 1, 0);
        wait_reads;
    end
    // G.
    pi_reinit_geom({pi_keep[2][31:16], 4'h0, 4'd11, 4'h0, 4'd2});
    fork
        pi_alias(0);
        if (NP > 1) pi_alias(1);
        if (NP > 2) pi_alias(2);
    join
    wait_reads;
    pi_reinit_geom(pi_keep[2]);
    pi_alias(0);                                    // (contents not kept across a geometry change: pairs again)
    wait_reads;
    // J. every column-bits value (11 row bits), every row-bits value (the build's column bits), the
    // other chip setting: each a REINIT, no traffic; then the device's geometry with traffic
    for (pi_k = 2; pi_k <= DUT_COLW; pi_k = pi_k + 1)
        pi_reinit_geom({pi_keep[2][31:16], 4'h0, 4'd11, 4'h0, pi_k[3:0]});
    for (pi_k = 11; pi_k <= ROW_W; pi_k = pi_k + 1)
        pi_reinit_geom({pi_keep[2][31:16], 4'h0, pi_k[3:0], 4'h0, PI_DCOL});
    if (NCS > 1) pi_reinit_geom({pi_keep[2][31:17], ~pi_keep[2][16], pi_keep[2][15:0]});
    pi_reinit_geom(pi_keep[2]);
    pi_alias(0);
    wait_reads;
    // K. (the wrong-latency control only: its capture fails anyway) every RD_LAT from 2 to 15, a
    // two-word read from every port at each: every stage injects and carries each port's tag
    if (`PROG_RDL_ADJ != 0) begin
        for (pi_k = 2; pi_k < 16; pi_k = pi_k + 1) begin
            apb_write(PI_TIM1, pi_tim1(pi_k[3:0]));
            apb_write(PI_CTRL, 32'h2);
            apb_read(PI_STAT, pi_v);
            pi_w = 0;
            while (pi_v[1] && (pi_w < 100000)) begin apb_read(PI_STAT, pi_v); pi_w = pi_w + 1; end
            for (pi_w = 0; pi_w < NP; pi_w = pi_w + 1)
                port_read(pi_w, mk_addr(0, 0, 8'd1, 9'd0), 2, 0);
            wait_reads;
        end
    end
    // L.
    for (pi_k = 0; pi_k < 4; pi_k = pi_k + 1)
        port_write(0, mk_addr(0, pi_k[1:0], 8'd3, 9'd4), 1, 0, 32'h4C00_0000 + pi_k, 4'hf);
    wait_reads;
    apb_write(PI_TIM2, {16'd12000, 4'h0, PI_REFI});
    apb_write(PI_CTRL, 32'h2);
    apb_read(PI_STAT, pi_v);
    pi_w = 0;
    while (pi_v[1] && (pi_w < 100000)) begin apb_read(PI_STAT, pi_v); pi_w = pi_w + 1; end
    if (pi_v[1:0] !== 2'b01) begin
        $display("ERROR prog_init @%0t: STATUS %h after the long re-initialisation", $realtime, pi_v);
        errors = errors + 1;
    end
    for (pi_k = 0; pi_k < 4; pi_k = pi_k + 1)
        port_read(0, mk_addr(0, pi_k[1:0], 8'd3, 9'd4), 1, 0);
    wait_reads;
    apb_write(PI_TIM2, {16'd2, 4'h0, PI_REFI});
    stimulus_done = 1'b1;
`endif
end
