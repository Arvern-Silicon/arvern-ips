// regs_strb (the register block, *Registers* in the doc): APB write strobes.
//   A. MAINT_ADDR and MAINT_SIZE on each side: a write updates only the byte lanes
//      its PSTRB marks; a write with no strobe changes nothing
//   B. D-cache with uncached windows: WIN[0].BASE the same; WIN[0].CFG: a byte write
//      to lane 0 changes the enable only, a byte write to lane 1 the size only
//   C. a counter (CNT_ACC): a write with no strobe does not clear it, a write with
//      any strobe does
localparam [7:0] RS_MADDR = 8'h10, RS_MSIZE = 8'h14, RS_CACC = 8'h20, RS_WBASE = 8'h40, RS_WCFG = 8'h44;
integer    rs_s, rs_k;
reg [31:0] rs_v;
reg        rs_e;

task rs_lanes;                                      // the lane sequence on one read / write register
    input        side;
    input [7:0]  ad;
    begin
        apb_pstrb_v = 4'hf; apb_wr(side, ad, 32'h0000_0000);
        apb_pstrb_v = 4'b0010; apb_wr(side, ad, 32'hFFFF_FFFF);
        apb_rd_check(side, ad, 32'h0000_FF00, 32'hFFFF_FFFF);
        apb_pstrb_v = 4'b1100; apb_wr(side, ad, 32'h1234_5678);
        apb_rd_check(side, ad, 32'h1234_FF00, 32'hFFFF_FFFF);
        apb_pstrb_v = 4'b0001; apb_wr(side, ad, 32'hA5A5_A5A5);
        apb_rd_check(side, ad, 32'h1234_FFA5, 32'hFFFF_FFFF);
        apb_pstrb_v = 4'b0000; apb_wr(side, ad, 32'hFFFF_FFFF);
        apb_rd_check(side, ad, 32'h1234_FFA5, 32'hFFFF_FFFF);
        apb_pstrb_v = 4'hf; apb_wr(side, ad, 32'h0000_0000);
    end
endtask

initial begin
    wait_ready;
    // A.
    for (rs_s = 0; rs_s < 2; rs_s = rs_s + 1) begin
        rs_lanes(rs_s, RS_MADDR);
        rs_lanes(rs_s, RS_MSIZE);
    end
    // B.
    if (`UC_WINDOWS > 0) begin
        rs_lanes(1, RS_WBASE);
        apb_pstrb_v = 4'hf;    apb_wr(1, RS_WCFG, 32'h0000_0C00);         // size 12, disabled
        apb_pstrb_v = 4'b0001; apb_wr(1, RS_WCFG, 32'h0101_0101);         // a byte store of 1 (lane 0)
        apb_rd_check(1, RS_WCFG, 32'h0000_0C01, 32'hFFFF_FFFF);
        apb_pstrb_v = 4'b0010; apb_wr(1, RS_WCFG, 32'h1010_1010);         // a byte store of 0x10 (lane 1)
        apb_rd_check(1, RS_WCFG, 32'h0000_1001, 32'hFFFF_FFFF);
        apb_pstrb_v = 4'b0000; apb_wr(1, RS_WCFG, 32'h0000_0000);
        apb_rd_check(1, RS_WCFG, 32'h0000_1001, 32'hFFFF_FFFF);
        apb_pstrb_v = 4'hf;    apb_wr(1, RS_WCFG, 32'h0000_0000);
        apb_rd_check(1, RS_WCFG, 32'h0000_0200, 32'hFFFF_FFFF);         // size below 2 reads 2
    end
    // C.
    apb_pstrb_v = 4'hf;
    cache_en(1, 1'b1);
    apb_wr(1, RS_CACC, 32'h0);
    for (rs_k = 0; rs_k < 16; rs_k = rs_k + 1) d_load(A(4096 + rs_k), 3'd2);
    d_wait_idle;
    repeat (4) @(posedge hclk);
    apb_xfer(1, 1'b0, RS_CACC, 32'h0, rs_v, rs_e);
    if (rs_v == 32'h0) `TB_ERR(("ERROR regs_strb: CNT_ACC did not count"))
    apb_pstrb_v = 4'b0000; apb_wr(1, RS_CACC, 32'h0);
    apb_xfer(1, 1'b0, RS_CACC, 32'h0, rs_v, rs_e);
    if (rs_v == 32'h0) `TB_ERR(("ERROR regs_strb: a write with no strobe cleared CNT_ACC"))
    apb_pstrb_v = 4'b0100; apb_wr(1, RS_CACC, 32'h0);
    apb_rd_check(1, RS_CACC, 32'h0, 32'hFFFF_FFFF);
    apb_pstrb_v = 4'hf;
    stimulus_done = 1'b1;
end
