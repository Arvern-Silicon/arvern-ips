// trunc: the truncate hint (rtrunc_i, *Request ports* in the doc).
//   A. on each request port, reads of 2, 4, 8 and 16 words, incrementing and
//      wrapping, the hint raised after 0 .. len words have arrived (0: as soon
//      as the request is accepted, possibly still queued), held to rlast,
//      dropped; the port's next read follows at the earliest cycle the
//      contract allows and returns its full length. The scoreboard checks
//      every word and rlast: a read ends at most at its length, with rlast on
//      its last word, and no word follows it
//   B. the same on port 0 while the other request ports run random traffic (their
//      requests queued around the truncated one: never shortened)
// The hint shortens the reads it meets early (n_trunc counted, and a 16-word
// read with the hint from its first word returns fewer than 16 words).
`ifdef AHB_PORT
localparam TR_AHB = 1;
`else
localparam TR_AHB = 0;
`endif
integer tr_p, tr_l, tr_k, tr_w, tr_np, tr_n0, tr_short;
reg     tr_wrap, tr_bdone;

task automatic tr_read;                             // one read with the hint after k words, then a full read
    input integer  p;
    input [AW-1:0] a;
    input integer  len;
    input          wrap;
    input integer  k;
    output integer got;
    integer        n;
    reg            last;
    begin
        got = 0;
        port_read(p, a, len, wrap);
        n = 0; last = 1'b0;
        if (k == 0) begin #1 rtrunc[p] = 1'b1; end
        while (!last) begin
            @(posedge hclk);
            if (rvalid[p] === 1'b1) begin
                n = n + 1;
                last = rlast[p];
                if (!last && (n == k)) begin #1 rtrunc[p] = 1'b1; end
            end
        end
        #1 rtrunc[p] = 1'b0;
        got = n;
        if ((n < 1) || (n > len)) begin
            $display("ERROR trunc: port %0d read of %0d returned %0d words", p, len, n);
            errors = errors + 1;
        end
        port_read(p, a, len, wrap);                 // (one cycle after the hint dropped: full length)
        wait_port(p);
    end
endtask

task automatic wait_port;                           // until every expected word of port p has arrived
    input integer p;
    integer       t;
    begin
        t = 0;
        while ((exp_rp[p] != exp_wp[p]) && (t < 100000)) begin @(posedge hclk); t = t + 1; end
        if (t >= 100000) begin $display("ERROR trunc: port %0d read data missing", p); errors = errors + 1; end
    end
endtask

initial begin
    wait_init;
    tr_np = TR_AHB ? NP - 1 : NP;
    tr_short = 0;
    // known data in the blocks read
    for (tr_p = 0; tr_p < NP; tr_p = tr_p + 1)
        for (tr_l = 0; tr_l < 8; tr_l = tr_l + 1)
            port_write(0, mk_addr(0, tr_p[1:0], 8'd20 + tr_l[7:0], 9'd0), 16, 0, 32'h5a000000 + 32'h10000 * tr_p + tr_l, 4'hf);
    wait_reads;
    tr_n0 = n_trunc;
    // A.
    for (tr_p = 0; tr_p < tr_np; tr_p = tr_p + 1)
        for (tr_l = 2; tr_l <= 16; tr_l = tr_l * 2)
            for (tr_k = 0; tr_k <= tr_l; tr_k = tr_k + 1) begin
                tr_wrap = tr_k[0];
                tr_read(tr_p, mk_addr(0, tr_p[1:0], 8'd20 + tr_l[7:0] / 2, 9'd0) + (tr_wrap ? tr_k % tr_l : 0), tr_l, tr_wrap, tr_k, tr_w);
                if ((tr_l == 16) && (tr_k <= 1) && (tr_w < 16)) tr_short = tr_short + 1;
            end
    if (n_trunc == tr_n0) begin $display("ERROR trunc: no read was shortened by the hint"); errors = errors + 1; end
    if (tr_short == 0) begin $display("ERROR trunc: a 16-word read with the hint from its start returned 16 words"); errors = errors + 1; end
    // B.
    if (tr_np > 0) begin
        tr_bdone = 1'b0;
        fork
            begin
                for (tr_k = 0; tr_k < 40; tr_k = tr_k + 1)
                    tr_read(0, mk_addr(0, 2'd0, 8'd20 + tr_k[2:0], 9'd0) + tr_k[3:0], 8 << tr_k[1], tr_k[2], tr_k % 9, tr_w);
                tr_bdone = 1'b1;
            end
            if (tr_np > 1) port_random(1, 150);
            if (tr_np > 2) port_random(2, 150);
            if (tr_np > 3) port_random(3, 150);
        join
    end
    wait_reads;
    $display(" trunc: %0d reads shortened", n_trunc - tr_n0);
    stimulus_done = 1'b1;
end
