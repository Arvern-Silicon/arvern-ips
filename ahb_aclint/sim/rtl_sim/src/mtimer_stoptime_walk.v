//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    mtimer_stoptime_walk
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : mtimer_stoptime_walk.v
// Module Description : The dbg_stoptime_i hold at every position of the LF
//                      period:
//                        A. the request raised and dropped d hclk cycles after
//                           an LF edge, for d across a whole period: over a
//                           window of W periods holding H of them, the counter
//                           advances W - H counts, give or take one
//                        B. an MTIME write issued d hclk cycles before the
//                           release, d across three periods, so that its load
//                           lands before, on and after the release edge: the
//                           counter takes the written value exactly once and
//                           counts on from it
//----------------------------------------------------------------------------

reg [63:0] rb;
reg [63:0] m0;
reg [63:0] m1;
reg [63:0] target;
integer    d;
integer    step;
integer    adv;
integer    loads;
reg        count_loads;

`define MTIME_LO_ADDR    32'h0040BFF8
`define MTIME_HI_ADDR    32'h0040BFFC
`define MTIMECMP_LO_ADDR 32'h00404000
`define MTIMECMP_HI_ADDR 32'h00404004
`define MTIME_LF         tb_ahb_aclint.dut.u_mtimer.u_count_lf.mtime_lf
`define LOAD_ACK         tb_ahb_aclint.dut.u_mtimer.load_ack_lf
`define WIN              40
`define HOLD             20

// loads the counter takes (load_ack_lf_o is high on the edge that loads)
initial begin
   loads       = 0;
   count_loads = 1'b0;
   forever begin
      if (`ACLINT_LF_SYNC_EN == 0) @(posedge clk_lf);     // the counter's own clock
      else                         @(posedge hclk_aon);
      if (count_loads && `LOAD_ACK === 1'b1)
         loads = loads + 1;
   end
end

task read_mtime;
   output [63:0] val;
   begin
      ahb_read(1, MACHINE, `MTIME_LO_ADDR, 32'h00000000, 2, 0, OK);
      ahb_read(1, MACHINE, `MTIME_HI_ADDR, 32'h00000000, 2, 0, OK);
      val = tb_ahb_aclint.mtime_shadow_ahb_sim;
   end
endtask

initial
   begin
      @(posedge free_clk);
      @(posedge hresetn);
      @(posedge resetn_lf);
      repeat(`LF_CYCLES(5)) @(posedge free_clk);
      ahb_write(1, MACHINE, `MTIMECMP_HI_ADDR, 32'hFFFFFFFF, 2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, 32'hFFFFFFFF, 2, OK);
      step = (`LF_RATIO >= 20) ? (`LF_RATIO / 10) : 1;

      $display(" ===============================================");
      $display("|   MTIME : DEBUG STOP-TIME, PHASE WALK         |");
      $display(" ===============================================");

      // A. net loss over a window, the request at every phase
      for (d = 0; d < `LF_RATIO; d = d + step) begin
         @(posedge clk_lf);
         repeat(d) @(posedge free_clk);
         m0 = `MTIME_LF;
         dbg_stoptime = 1'b1;
         repeat(`LF_CYCLES(`HOLD)) @(posedge free_clk);
         dbg_stoptime = 1'b0;
         repeat(`LF_CYCLES(`WIN - `HOLD)) @(posedge free_clk);
         m1 = `MTIME_LF;
         adv = m1 - m0;
         if (adv < (`WIN - `HOLD - 1) || adv > (`WIN - `HOLD + 1)) begin
            $display("ERROR: phase %0d: %0d counts over %0d periods holding %0d (expected %0d +/- 1) %t ns",
                     d, adv, `WIN, `HOLD, `WIN - `HOLD, $time);
            error = error + 1;
         end
      end
      $display("PASS:  net loss = hold +/- 1 at every phase checked (step %0d hclk)  %t ns", step, $time);

      // B. a load landing before, on and after the release
      for (d = 0; d < `LF_CYCLES(3); d = d + step) begin
         dbg_stoptime = 1'b1;
         repeat(`LF_CYCLES(4)) @(posedge free_clk);
         target = {32'h00000300 + d, 32'h00100000};
         loads = 0;
         count_loads = 1'b1;
         ahb_write(1, MACHINE, `MTIME_HI_ADDR, target[63:32], 2, OK);
         ahb_write(1, MACHINE, `MTIME_LO_ADDR, target[31:0],  2, OK);
         repeat(d) @(posedge free_clk);
         dbg_stoptime = 1'b0;
         repeat(`LF_CYCLES(12)) @(posedge free_clk);
         count_loads = 1'b0;
         read_mtime(rb);
         if (rb < target || rb > target + 64'd14) begin
            $display("ERROR: write %0d hclk before the release -- wrote 0x%h, read 0x%h %t ns", d, target, rb, $time);
            error = error + 1;
         end
         if (loads != 1) begin
            $display("ERROR: write %0d hclk before the release -- %0d loads (expected 1) %t ns", d, loads, $time);
            error = error + 1;
         end
      end
      $display("PASS:  a write landing around the release loads once, counts on from it  %t ns", $time);

      repeat(21) @(posedge free_clk);
      $display("");
      stimulus_done = 1;
   end
