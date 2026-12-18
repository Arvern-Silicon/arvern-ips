// reset_cycle: power-on reset pulses in operation, between requests and in
// the middle of random traffic on every port: the controller must initialise
// the device again (the model checks the sequence) and serve requests
// correctly afterwards.
integer rc_k;
initial begin
    wait_init;
    port_random(0, 40);
    wait_reads;
    por_pulse(5);
    wait_init;
    for (rc_k = 0; rc_k < 3; rc_k = rc_k + 1) begin
        fork
            port_random(0, 60);
            if (NP > 1) port_random(1, 60);
            begin
                repeat (80 + 37 * rc_k) @(posedge hclk);
                por_pulse(3 + rc_k);
            end
        join
        wait_init;
        fork
            port_random(0, 60);
            if (NP > 1) port_random(1, 60);
        join
        wait_reads;
    end
    stimulus_done = 1'b1;
end
