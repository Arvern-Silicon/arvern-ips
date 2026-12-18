// ahb_attrs: the AHB attributes the caches do not act on, driven at random
// (HSIZE on fetches, HPROT, SEQ vs NONSEQ, HWDATA on the I side), transfers
// from other managers than the core (any HMASTER but the snooped one on the D
// side, any on the I side: no discard notice applies to them), and writes to
// the I-cache: each answered with a two-cycle ERROR (the I-cache takes no
// writes), nothing reaches memory and the next transfers are unaffected.
integer    aa_k;
reg [31:0] aa_x;
reg  [3:0] aa_m;

initial begin
    wait_ready;
    cache_en(0, 1'b1); cache_en(1, 1'b1);
    attr_rand = 1'b1;
    for (aa_k = 0; aa_k < 400; aa_k = aa_k + 1) begin
        aa_x = $random(tseed);
        aa_m = aa_x[7:4];
        case (aa_x[2:0])
            3'd0, 3'd1: i_fetch(A(aa_x[19:8]));
            3'd2:       i_push_x(A(aa_x[19:8]) | aa_x[21:20], aa_m, -1, 1'b0, 32'h0, 1, 0);   // any byte offset
            3'd3:       i_write(A(aa_x[19:8]), aa_m);
            3'd4:       d_load(A(4096 + aa_x[19:8]), 3'd2);
            3'd5:       d_push_x(A(4096 + aa_x[19:8]), 1'b0, 3'd2, 32'h0, (aa_m == SNOOP_HM) ? HART_D : aa_m, 1'b0, 32'h0, 1);
            default:    d_store(A(4096 + aa_x[19:8]), 3'd2, $random(tseed), (aa_m == SNOOP_HM) ? HART_D : aa_m);
        endcase
    end
    i_wait_idle; d_wait_idle;
    fork
        i_rand(200, 0, 4096, 20, 5, 5);
        d_rand(200, 4096, 8192, 60, 10, 5);
    join
    i_wait_idle; d_wait_idle;
    if (n_i_wr == 0) `TB_ERR(("ERROR ahb_attrs: no I-side write issued"))
    attr_rand = 1'b0;
    wait_wbuf_empty;
    stimulus_done = 1'b1;
end
