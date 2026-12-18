// write_stall: a write burst whose data stream stops for four refresh
// intervals in the middle (the engine waits inside the request for the next
// word); refresh must still run on time (the model flags a gap longer than
// REFI_MAX), the other port keeps being refused until the burst completes,
// and the data written before and after the gap reads back. Then random
// traffic with random gaps in every write stream.
integer ws_k;
initial begin
    wait_init;
    fork
        begin
            port_write(0, mk_addr(0, 1, 7, 9'd100), 16, 0, 32'h5a000000, 4'hf);
        end
        begin
            // stop presenting words after the first few
            repeat (4) @(posedge hclk);
            #2 hold_w = 1'b1;
            repeat (4 * `T_REFI / R) @(posedge hclk);
            #2 hold_w = 1'b0;
        end
        begin
            repeat (8) @(posedge hclk);
            port_read(NP - 1, mk_addr(0, 1, 7, 9'd100), 16, 0);
        end
    join
    wait_reads;
    port_read(0, mk_addr(0, 1, 7, 9'd100), 16, 0);
    wait_reads;
    stall_en = 1'b1;
    fork
        port_random(0, 200);
        if (NP > 1) port_random(1, 200);
        if (NP > 2) port_random(2, 200);
        if (NP > 3) port_random(3, 200);
    join
    wait_reads;
    $display("refreshes: %0d", g_chip[0].u_chip.n_ref);
    stimulus_done = 1'b1;
end
