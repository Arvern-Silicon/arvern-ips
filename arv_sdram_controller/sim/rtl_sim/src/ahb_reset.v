// ahb_reset: the AHB port's own reset (hresetn_i, not seen by the
// controller) pulsed at random points while the port reads a preloaded
// region and writes another, and port 0 runs random traffic with gaps in its
// write streams (so read words can arrive long after their request). Every
// AHB read that completes must return the preloaded word on its lanes (a
// word left in flight by a reset must never be returned to a later read),
// no transfer may hang, and every port word is checked by the scoreboard.
`ifndef AHB_PORT
initial begin
    $display("ERROR: ahb_reset needs the AHB_PORT build");
    errors = errors + 1;
    stimulus_done = 1'b1;
end
`else
reg          [31:0] ar_base_a;                      // preloaded, read only by the AHB port
reg          [31:0] ar_base_b;                      // written by the AHB port
integer             ar_k, ar_i, ar_done_n, ar_abort_n, ar_rd_n, ar_stale_n;
reg                 ar_run;
reg          [31:0] ar_r;

function [31:0] ar_pat;
    input [7:0] i;
    begin
        ar_pat = {8'ha5, i, ~i, i ^ 8'h3c};
    end
endfunction

// read words that arrive after a reset dropped their transfer
always @(posedge hclk)
    if (rvalid[NP-1] && !u_ahb_port.rq_done_q) ar_stale_n = ar_stale_n + 1;

task automatic ahb_once;
    input        wr;
    input [31:0] addr;
    input  [2:0] size;
    input [31:0] data;
    reg          aborted;
    reg          done;
    integer      w, c;
    reg    [3:0] lanes;
    reg   [31:0] exp;
    begin
        aborted = 1'b0; done = 1'b0;
        lanes = (size == 3'd2) ? 4'hf : (size == 3'd1) ? (addr[1] ? 4'hc : 4'h3) : (4'h1 << addr[1:0]);
        exp   = ar_pat(addr[9:2]);
        @(posedge hclk); #1;
        ahb_sel = 1'b1; ahb_trans = 2'b10; ahb_write = wr; ahb_addr = addr; ahb_size = size;
        @(posedge hclk);
        if (!ahb_rst_n) aborted = 1'b1;
        #1;
        ahb_sel = 1'b0; ahb_trans = 2'b00; ahb_wdata = data;
        w = 0;
        while (!aborted && !done) begin
            @(posedge hclk);
            if (!ahb_rst_n) aborted = 1'b1;
            else if (ahb_readyout) begin
                done = 1'b1;
                if (!wr) begin
                    ar_rd_n = ar_rd_n + 1;
                    for (c = 0; c < 4; c = c + 1)
                        if (lanes[c] && (ahb_rdata[c*8 +: 8] !== exp[c*8 +: 8])) begin
                            errors = errors + 1;
                            $display("ERROR AHB read @%h lane %0d: %h, expected %h (@%0t)", addr, c,
                                     ahb_rdata[c*8 +: 8], exp[c*8 +: 8], $realtime);
                        end
                end
            end
            w = w + 1;
            if (w > 20000) begin
                errors = errors + 1;
                $display("ERROR AHB transfer hangs @%h", addr);
                aborted = 1'b1;
            end
        end
        if (aborted) ar_abort_n = ar_abort_n + 1; else ar_done_n = ar_done_n + 1;
    end
endtask

initial begin
    ar_done_n = 0; ar_abort_n = 0; ar_rd_n = 0; ar_stale_n = 0; ar_run = 1'b1;
    ar_base_a = {mk_addr(0, 3, 201, 9'd0), 2'b00};
    ar_base_b = {mk_addr(0, 3, 202, 9'd0), 2'b00};
    wait_init;
    for (ar_k = 0; ar_k < 256; ar_k = ar_k + 16)
        for (ar_i = 0; ar_i < 16; ar_i = ar_i + 1)
            port_write(0, mk_addr(0, 3, 201, ar_k + ar_i), 1, 0, ar_pat(ar_k + ar_i), 4'hf);
    wait_reads;
    stall_en = 1'b1;
    fork
        begin
            for (ar_k = 0; ar_k < 1500; ar_k = ar_k + 1) begin
                ar_r = $random(seed);
                if (ar_r[0])
                    ahb_once(1'b1, ar_base_b | {22'd0, ar_r[9:2], 2'b00}, 3'd2, $random(seed));
                else
                    ahb_once(1'b0, ar_base_a | {22'd0, ar_r[9:2], ar_r[11:10] & {ar_r[12], ar_r[12] & ar_r[13]}},
                             ar_r[12] ? (ar_r[13] ? 3'd0 : 3'd1) : 3'd2, 32'h0);
            end
            ar_run = 1'b0;
        end
        begin
            while (ar_run) begin
                ar_r = $random(seed);
                repeat ((4 + ar_r[5:0]) * ((R == 1) ? 3 : 1)) @(posedge hclk);
                #2 ahb_rst_n = 1'b0;
                repeat (1 + ar_r[7:6]) @(posedge hclk);
                #2 ahb_rst_n = 1'b1;
            end
        end
        begin
            while (ar_run) port_random(0, 1);
        end
    join
    wait_reads;
    // a power-on reset of the whole system, then the port works again
    por_pulse(4);
    wait_init;
    for (ar_k = 0; ar_k < 8; ar_k = ar_k + 1) begin
        ahb_once(1'b1, ar_base_a | (ar_k << 2), 3'd2, ar_pat(ar_k));
        ahb_once(1'b0, ar_base_a | (ar_k << 2), 3'd2, 32'h0);
    end
    wait_reads;
    $display("AHB transfers completed %0d (reads checked %0d), aborted by reset %0d, stale words dropped %0d",
             ar_done_n, ar_rd_n, ar_abort_n, ar_stale_n);
    if (ar_abort_n == 0 || ar_rd_n < 100 || ar_stale_n == 0) begin
        errors = errors + 1;
        $display("ERROR: the reset pulses did not exercise the port");
    end
    stimulus_done = 1'b1;
end
`endif
