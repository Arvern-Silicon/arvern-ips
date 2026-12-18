// addr_walk: every word-address bit alone (and all ones under it), in every
// bank, from every port, written with a distinct word and read back, single
// words and 16-word bursts, so every row, bank and chip-select bit reaches the
// pins and every bank's row register. Needs a model that stores every row
// (MEM_ROWB = ROW_W): see the full_mem configs.
integer aw_k, aw_b, aw_p;
reg [AW-1:0] aw_a;
reg [AW-1:0] aw_bank;
initial begin
    if (MROWB < ROW_W) begin
        $display("ERROR: addr_walk needs MEM_ROWB = %0d", ROW_W);
        errors = errors + 1;
    end
    wait_init;
    for (aw_b = 0; aw_b < 4 * NCS; aw_b = aw_b + 1) begin
        aw_bank = aw_b << (AW - CSB - 2);
        aw_p = aw_b % NP;
        port_write(aw_p, aw_bank, 1, 0, 32'h0bad_0000 + aw_b, 4'hf);
        for (aw_k = 0; aw_k < AW - CSB - 2; aw_k = aw_k + 1) begin
            aw_a = aw_bank | ({{(AW-1){1'b0}}, 1'b1} << aw_k);
            port_write(aw_p, aw_a, 1, 0, 32'h1000_0000 + (aw_b << 16) + aw_k, 4'hf);
            aw_a = aw_bank | ((({{(AW-1){1'b0}}, 1'b1} << aw_k) - 1'b1) & ~{{(AW-4){1'b0}}, 4'hf});
            port_write(aw_p, aw_a, 16, 0, 32'h2000_0000 + (aw_b << 16) + (aw_k << 8), 4'hf);
        end
        port_read((aw_p + 1) % NP, aw_bank, 1, 0);
        for (aw_k = 0; aw_k < AW - CSB - 2; aw_k = aw_k + 1) begin
            aw_a = aw_bank | ({{(AW-1){1'b0}}, 1'b1} << aw_k);
            port_read((aw_p + 1) % NP, aw_a, 1, 0);
            aw_a = aw_bank | ((({{(AW-1){1'b0}}, 1'b1} << aw_k) - 1'b1) & ~{{(AW-4){1'b0}}, 4'hf});
            port_read(aw_p, aw_a, 16, 0);
            wait_reads;
        end
    end
    // every port ends on address 0, so each of its address bits also falls
    for (aw_p = 0; aw_p < NP; aw_p = aw_p + 1) port_read(aw_p, {AW{1'b0}}, 1, 0);
    wait_reads;
    stimulus_done = 1'b1;
end
