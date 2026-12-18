// write_rate: sustained rate of single-word writes from one port, request and
// word offered in every cycle (what a write-through D-side buffer drains),
// to one open row and alternating between two banks; then read back. Prints
// hclk cycles per accepted write.
integer wr_k, wr_t0, wr_n;
task automatic stream_writes;
    input [8*24-1:0] what;
    input integer    n;
    input integer    two_banks;
    begin
        @(posedge hclk); #1;
        wr_n = 0; wr_t0 = hcyc;
        req_valid[0] = 1'b1; req_write[0] = 1'b1; req_wrap[0] = 1'b0; req_len[0 +: 5] = 5'd1;
        wvalid[0] = 1'b1; wstrb[0 +: 4] = 4'hf;
        req_addr[0 +: AW] = two_banks ? mk_addr(0, 0, 6, 9'd0) : mk_addr(0, 1, 6, 9'd0);
        wdata[0 +: 32] = 32'h6000_0000;
        while (wr_n < n) begin
            @(posedge hclk);
            if (req_valid[0] && req_ready[0]) begin
                wr_n = wr_n + 1;
                #1;
                req_addr[0 +: AW] = two_banks ? mk_addr(0, wr_n[0] ? 2 : 0, 6, wr_n[9:1]) : mk_addr(0, 1, 6, wr_n[8:0]);
                wdata[0 +: 32] = 32'h6000_0000 + wr_n;
            end
        end
        #1 req_valid[0] = 1'b0; wvalid[0] = 1'b0;
        $display("WRITE RATE %0s: %0d writes in %0d hclk cycles (%0.2f cycles per write)",
                 what, n, hcyc - wr_t0, (hcyc - wr_t0) * 1.0 / n);
    end
endtask

initial begin
    wait_init;
    stream_writes("one open row", 256, 0);
    wait_reads;
    stream_writes("two banks", 256, 1);
    for (wr_k = 0; wr_k < 256; wr_k = wr_k + 16) port_read(0, mk_addr(0, 1, 6, wr_k[8:0]), 16, 0);
    for (wr_k = 0; wr_k < 128; wr_k = wr_k + 16) port_read(0, mk_addr(0, 0, 6, wr_k[8:0]), 16, 0);
    wait_reads;
    stimulus_done = 1'b1;
end
