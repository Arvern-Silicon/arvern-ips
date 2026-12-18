// basic: initialisation, single words with byte strobes, every burst length
// incrementing and wrapping on port 0, then mixed random traffic on all ports.
integer bk, bl;
initial begin
    wait_init;
    // single words, all strobe patterns on top of a known word
    port_write(0, mk_addr(0, 0, 1, 9'd0), 1, 0, 32'h11223344, 4'hf);
    for (bk = 1; bk < 16; bk = bk + 1) begin
        port_write(0, mk_addr(0, 0, 1, bk[8:0]), 1, 0, 32'hffffffff, 4'hf);
        port_write(0, mk_addr(0, 0, 1, bk[8:0]), 1, 0, 32'ha5a5a5a5 ^ bk, bk[3:0]);
    end
    for (bk = 0; bk < 16; bk = bk + 1) port_read(0, mk_addr(0, 0, 1, bk[8:0]), 1, 0);
    wait_reads;
    // every length, incrementing; wrap lengths 2..16 starting mid-block
    for (bl = 1; bl <= 16; bl = bl + 1) begin
        port_write(0, mk_addr(0, 1, 2, 9'd32 * bl[8:0]), bl, 0, 32'h01000000 * bl, 4'hf);
        port_read (0, mk_addr(0, 1, 2, 9'd32 * bl[8:0]), bl, 0);
    end
    for (bl = 2; bl <= 16; bl = bl * 2) begin
        port_write(0, mk_addr(0, 2, 3, 9'd64 + bl[8:0] - 1), bl, 1, 32'h0a000000 * bl, 4'hf);
        port_read (0, mk_addr(0, 2, 3, 9'd64), bl, 0);
        port_read (0, mk_addr(0, 2, 3, 9'd64 + 1), bl, 1);
    end
    wait_reads;
    // random traffic, every port concurrently
    fork
        port_random(0, 300);
        if (NP > 1) port_random(1, 300);
        if (NP > 2) port_random(2, 300);
        if (NP > 3) port_random(3, 300);
    join
    wait_reads;
    stimulus_done = 1'b1;
end
