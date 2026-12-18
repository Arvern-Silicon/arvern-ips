// fill_latency: request-to-last-word latency of single reads and of
// 32-byte line fills (8 words, wrapping, critical word first), in hclk
// cycles from the cycle the request is accepted to the cycle the last word
// is presented: bank closed (ACTIVE first), row open (hit), other row open
// (PRECHARGE + ACTIVE). Every access starts with the controller idle, just
// after a refresh, so no refresh falls inside a measurement.
integer fl_k;
integer fl_r;

task automatic measure;
    input [8*16-1:0] what;
    input [AW-1:0]   a;
    input integer    len;
    input            wrap;
    input            prep;                          // open the row of prep_a first
    input [AW-1:0]   prep_a;
    begin
        fl_r = g_chip[0].u_chip.n_ref;
        while (g_chip[0].u_chip.n_ref == fl_r) @(posedge hclk);
        repeat (8) @(posedge hclk);
        if (prep) begin
            port_read(0, prep_a, 1, 0);
            wait_reads;
            repeat (8) @(posedge hclk);
        end
        port_read(0, a, len, wrap);
        wait_reads;
        $display("LATENCY %0s len %0d: %0d hclk cycles", what, len, rd_lat[0]);
    end
endtask

initial begin
    wait_init;
    for (fl_k = 0; fl_k < 8; fl_k = fl_k + 1)
        port_write(0, mk_addr(0, 0, 5, fl_k[8:0]), 1, 0, 32'h1000 + fl_k, 4'hf);
    port_write(0, mk_addr(0, 1, 9, 9'd0), 8, 0, 32'h2000, 4'hf);
    wait_reads;
    measure("closed bank", mk_addr(0, 1, 9, 9'd3), 8, 1, 0, 0);
    measure("row hit", mk_addr(0, 1, 9, 9'd5), 8, 1, 1, mk_addr(0, 1, 9, 9'd0));
    measure("row conflict", mk_addr(0, 1, 10, 9'd0), 8, 1, 1, mk_addr(0, 1, 9, 9'd0));
    measure("closed bank", mk_addr(0, 2, 9, 9'd0), 1, 0, 0, 0);
    measure("row hit", mk_addr(0, 2, 9, 9'd1), 1, 0, 1, mk_addr(0, 2, 9, 9'd0));
    measure("row conflict", mk_addr(0, 2, 11, 9'd1), 1, 0, 1, mk_addr(0, 2, 9, 9'd0));
    // single-word writes to an open row, read back
    for (fl_k = 0; fl_k < 32; fl_k = fl_k + 1)
        port_write(0, mk_addr(0, 3, 4, fl_k[8:0]), 1, 0, 32'h3000 + fl_k, 4'hf);
    port_read(0, mk_addr(0, 3, 4, 9'd0), 16, 0);
    port_read(0, mk_addr(0, 3, 4, 9'd16), 16, 0);
    wait_reads;
    stimulus_done = 1'b1;
end
