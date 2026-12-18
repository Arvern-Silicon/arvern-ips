// ahb_port: arv_sdram_ahb_port on the last request port (build with
// AHB_PORT). Pipelined AHB-Lite transfers, back to back: word, halfword and
// byte writes, reads of every size, read-after-write to the same word, idle
// cycles between transfers, while port 0 runs random traffic. HRDATA is
// checked on the active byte lanes against a byte model of the AHB space;
// every port word is also checked by the scoreboard.
`ifndef AHB_PORT
initial begin
    $display("ERROR: ahb_port needs the AHB_PORT build");
    errors = errors + 1;
    stimulus_done = 1'b1;
end
`else
localparam          NT = 400;
reg                 t_wr   [0:NT-1];
reg          [31:0] t_addr [0:NT-1];
reg           [2:0] t_size [0:NT-1];
reg          [31:0] t_data [0:NT-1];
reg          [31:0] t_exp  [0:NT-1];
reg           [3:0] t_lane [0:NT-1];
reg                 t_idle [0:NT-1];                // an idle cycle before this transfer
reg          [31:0] t_upper [0:NT-1];               // address bits above the controller's window (ignored)
reg           [7:0] bmem   [0:1023];                // bytes of the AHB window used
reg                 bknown [0:1023];
integer             ak, ab, ar, ai, ad;
reg          [31:0] aw;

task ahb_gen;                                       // build the transfer list and its expected data
    begin
        for (ab = 0; ab < 1024; ab = ab + 1) bknown[ab] = 1'b0;
        for (ak = 0; ak < NT; ak = ak + 1) begin
            ar = $random(seed);
            t_size[ak] = (ak < 32) ? 3'd2 : (ar[1:0] == 2'd3 ? 3'd2 : {1'b0, ar[1:0]});
            t_addr[ak] = (ak < 32) ? {ak[4:0], 2'b00} : {22'd0, ar[9:2], 2'b00};
            if (t_size[ak] == 3'd1) t_addr[ak][1] = ar[10];
            if (t_size[ak] == 3'd0) t_addr[ak][1:0] = ar[11:10];
            t_wr[ak]   = (ak < 16) ? 1'b1 : (ak < 32) ? 1'b0 : ar[12];
            t_idle[ak] = (ak >= 32) && (ar[15:13] == 3'd0);
            t_data[ak] = $random(seed);
            t_upper[ak] = $random(seed);
            t_lane[ak] = (t_size[ak] == 3'd2) ? 4'hf :
                         (t_size[ak] == 3'd1) ? (t_addr[ak][1] ? 4'hc : 4'h3) : (4'h1 << t_addr[ak][1:0]);
            if (!t_wr[ak]) begin
                // a read of bytes never written is not checked
                for (ab = 0; ab < 4; ab = ab + 1)
                    if (t_lane[ak][ab] && !bknown[{t_addr[ak][9:2], ab[1:0]}]) t_lane[ak][ab] = 1'b0;
                for (ab = 0; ab < 4; ab = ab + 1)
                    t_exp[ak][ab*8 +: 8] = bmem[{t_addr[ak][9:2], ab[1:0]}];
            end else begin
                for (ab = 0; ab < 4; ab = ab + 1)
                    if (t_lane[ak][ab]) begin
                        bmem[{t_addr[ak][9:2], ab[1:0]}]   = t_data[ak][ab*8 +: 8];
                        bknown[{t_addr[ak][9:2], ab[1:0]}] = 1'b1;
                    end
            end
        end
    end
endtask

integer             n_ahb_rd;
integer             ahb_n;                          // transfers in the list
initial ahb_n = NT;
reg          [31:0] ahb_base;                       // bank 3, row 200: not used by port_random
initial begin
    n_ahb_rd = 0;
    ahb_base = {mk_addr(0, 3, 200, 9'd0), 2'b00};
end

task ahb_run;                                       // pipelined master over the list
    integer issued;                                 // next transfer to put in an address phase
    integer dk;                                     // transfer in its data phase, -1 = none
    integer ck;
    begin
        issued = 0; dk = -1;
        @(posedge hclk); #1;
        while (issued < ahb_n || dk >= 0) begin
            // address phase of transfer 'issued' (unless an idle cycle is due)
            if (issued < ahb_n && !t_idle[issued]) begin
                ahb_sel = 1'b1; ahb_write = t_wr[issued];
                ahb_trans = (dk >= 0 && t_addr[issued] == t_addr[dk] + 4) ? 2'b11 : 2'b10;   // SEQ when it continues
                ahb_addr = ahb_base | t_addr[issued] | (t_upper[issued] & ~((32'd1 << (AW + 2)) - 1));
                ahb_size = t_size[issued];
            end else begin
                ahb_sel = 1'b0; ahb_trans = 2'b00;
                if (issued < ahb_n) t_idle[issued] = 1'b0;
            end
            @(posedge hclk);
            while (!ahb_readyout) @(posedge hclk);
            // the data phase dk completes at this edge
            if (dk >= 0 && !t_wr[dk]) begin
                n_ahb_rd = n_ahb_rd + 1;
                for (ck = 0; ck < 4; ck = ck + 1)
                    if (t_lane[dk][ck] && (ahb_rdata[ck*8 +: 8] !== t_exp[dk][ck*8 +: 8])) begin
                        errors = errors + 1;
                        $display("ERROR AHB read #%0d @%h lane %0d: %h, expected %h", dk, t_addr[dk], ck,
                                 ahb_rdata[ck*8 +: 8], t_exp[dk][ck*8 +: 8]);
                    end
            end
            ck = ahb_trans[1] ? issued : -1;
            if (ahb_trans[1]) issued = issued + 1;
            dk = ck;
            #1;
            if (dk >= 0 && t_wr[dk]) ahb_wdata = t_data[dk] ; else ahb_wdata = 32'hdead_beef;
            if (issued >= ahb_n) begin ahb_sel = 1'b0; ahb_trans = 2'b00; end
        end
        ahb_sel = 1'b0; ahb_trans = 2'b00;
    end
endtask

initial begin
    wait_init;
    ahb_gen;
    fork
        ahb_run;
        port_random(0, 200);
        if (NP > 2) port_random(1, 200);
    join
    wait_reads;
    // with the full-size model: an AHB address walk over every word-address bit
    if (MROWB == ROW_W) begin
        for (ak = 0; ak < AW; ak = ak + 1) begin
            t_wr[ak] = 1'b1; t_size[ak] = 3'd2; t_lane[ak] = 4'hf; t_idle[ak] = 1'b0; t_upper[ak] = 32'h0;
            t_data[ak] = 32'h7700_0000 + ak;
            t_wr[AW + ak] = 1'b0; t_size[AW + ak] = 3'd2; t_lane[AW + ak] = 4'hf; t_idle[AW + ak] = 1'b0;
            t_upper[AW + ak] = 32'h0; t_exp[AW + ak] = 32'h7700_0000 + ak;
        end
        for (ak = 0; ak < 2 * AW; ak = ak + 1)
            t_addr[ak] = {({{(AW-1){1'b0}}, 1'b1} << (ak % AW)), 2'b00} ^ ahb_base;
        ahb_base = 32'h0;
        ahb_n = 2 * AW;
        ahb_run;
    end
    $display("AHB reads checked: %0d", n_ahb_rd);
    stimulus_done = 1'b1;
end
`endif
