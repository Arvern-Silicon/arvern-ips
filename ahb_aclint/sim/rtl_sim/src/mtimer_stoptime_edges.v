//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    mtimer_stoptime_edges
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : mtimer_stoptime_edges.v
// Module Description : The edges of the dbg_stoptime_i hold, measured on the
//                      LF counter itself (every change of mtime_lf counted):
//                        1. latency: at most two counts after the request
//                           rises (the synchroniser), counting again within
//                           three LF periods after it falls
//                        2. MTIMECMP at the held count + 1: no MTIP, no wake;
//                           at the held count: MTIP at once, the wake within a
//                           few LF periods, the count still held
//                        3. MTIP pending through the hold; MTIMECMP moved above
//                           the held count clears MTIP and the wake
//                        4. half-writes while held: the other half keeps the
//                           held value (no carry, no step)
//                        5. the Zicntr time port while held: equal snapshots
//                           far apart; the written value after a write
//----------------------------------------------------------------------------

reg [63:0] rb;
reg [63:0] rb2;
reg [63:0] held;
reg [63:0] z0;
reg [63:0] z1;
reg [63:0] target;
integer    changes;
integer    lat;
integer    k;
reg        counting;

`define MTIME_LO_ADDR    32'h0040BFF8
`define MTIME_HI_ADDR    32'h0040BFFC
`define MTIMECMP_LO_ADDR 32'h00404000
`define MTIMECMP_HI_ADDR 32'h00404004
`define MTIME_LF         tb_ahb_aclint.dut.u_mtimer.u_count_lf.mtime_lf

// every change of the LF counter while counting is set
initial begin
   changes  = 0;
   counting = 1'b0;
   forever begin
      @(`MTIME_LF);
      if (counting) changes = changes + 1;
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

// the RV32 three-store MTIMECMP sequence
task write_cmp;
   input [63:0] v;
   begin
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, 32'hFFFFFFFF, 2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_HI_ADDR, v[63:32],     2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, v[31:0],      2, OK);
   end
endtask

task check_irq;
   input        want;
   input [40*8:0] what;
   begin
      if (tb_ahb_aclint.dut.irq_m_timer_o[0] !== want) begin
         $display("ERROR: %0s -- MTIP %b, expected %b %t ns", what, tb_ahb_aclint.dut.irq_m_timer_o[0], want, $time);
         error = error + 1;
      end else begin
         $display("PASS:  %0s -- MTIP %b %t ns", what, want, $time);
      end
   end
endtask

// the LF wake: a real comparator only with LF_SYNC_EN=0 (constant 1 otherwise)
task check_wake;
   input        want;
   input [40*8:0] what;
   begin
      if (`ACLINT_LF_SYNC_EN == 0) begin
         if (tb_ahb_aclint.dut.mtimer_wake_lf_o !== want) begin
            $display("ERROR: %0s -- wake %b, expected %b %t ns", what, tb_ahb_aclint.dut.mtimer_wake_lf_o, want, $time);
            error = error + 1;
         end else begin
            $display("PASS:  %0s -- wake %b %t ns", what, want, $time);
         end
      end
   end
endtask

initial
   begin
      @(posedge free_clk);
      @(posedge hresetn);
      @(posedge resetn_lf);
      repeat(`LF_CYCLES(5)) @(posedge free_clk);
      write_cmp(64'hFFFFFFFF_FFFFFFFF);

      $display(" ===============================================");
      $display("|   MTIME : DEBUG STOP-TIME, EDGES              |");
      $display(" ===============================================");

      // 1. latency of the hold, then of the release
      repeat(`LF_CYCLES(3)) @(posedge free_clk);
      changes  = 0;
      counting = 1'b1;
      dbg_stoptime = 1'b1;
      repeat(`LF_CYCLES(20)) @(posedge free_clk);
      counting = 1'b0;
      if (changes > 2) begin
         $display("ERROR: %0d counts after the hold request (at most 2) %t ns", changes, $time);
         error = error + 1;
      end else begin
         $display("PASS:  %0d count(s) after the hold request, then held over 20 LF periods %t ns", changes, $time);
      end
      changes  = 0;
      counting = 1'b1;
      dbg_stoptime = 1'b0;
      lat = 0;
      while (changes == 0 && lat < `LF_CYCLES(6)) begin
         @(posedge free_clk);
         lat = lat + 1;
      end
      counting = 1'b0;
      if (lat > `LF_CYCLES(3)) begin
         $display("ERROR: counting again %0d hclk after the release (at most %0d) %t ns", lat, `LF_CYCLES(3), $time);
         error = error + 1;
      end else begin
         $display("PASS:  counting again %0d hclk after the release (<= 3 LF periods) %t ns", lat, $time);
      end

      // 2. MTIMECMP at held + 1, then at held
      dbg_stoptime = 1'b1;
      repeat(`LF_CYCLES(4)) @(posedge free_clk);
      read_mtime(held);
      write_cmp(held + 64'd1);
      repeat(`LF_CYCLES(12)) @(posedge free_clk);
      check_irq(1'b0, "held, MTIMECMP = held + 1");
      check_wake(1'b0, "held, MTIMECMP = held + 1");
      write_cmp(held);
      repeat(20) @(posedge free_clk);
      check_irq(1'b1, "held, MTIMECMP = held");
      repeat(`LF_CYCLES(4)) @(posedge free_clk);
      check_wake(1'b1, "held, MTIMECMP = held");
      read_mtime(rb);
      if (rb != held) begin
         $display("ERROR: MTIME moved while held (0x%h then 0x%h) %t ns", held, rb, $time);
         error = error + 1;
      end

      // 3. MTIP pending through the hold, then cleared by MTIMECMP above the count
      for (k = 0; k < 5; k = k + 1) begin
         repeat(`LF_CYCLES(4)) @(posedge free_clk);
         if (tb_ahb_aclint.dut.irq_m_timer_o[0] !== 1'b1) begin
            $display("ERROR: MTIP dropped while held at MTIMECMP %t ns", $time);
            error = error + 1;
         end
      end
      write_cmp(held + 64'd1);
      repeat(20) @(posedge free_clk);
      check_irq(1'b0, "held, MTIMECMP moved to held + 1");
      repeat(`LF_CYCLES(4)) @(posedge free_clk);
      check_wake(1'b0, "held, MTIMECMP moved to held + 1");

      // 4. half-writes while held
      write_cmp(64'hFFFFFFFF_FFFFFFFF);
      read_mtime(held);
      ahb_write(1, MACHINE, `MTIME_LO_ADDR, 32'hFFFFFFFE, 2, OK);
      repeat(`LF_CYCLES(8)) @(posedge free_clk);
      read_mtime(rb);
      if (rb != {held[63:32], 32'hFFFFFFFE}) begin
         $display("ERROR: LO-only write while held -- expected 0x%h_FFFFFFFE, read 0x%h %t ns", held[63:32], rb, $time);
         error = error + 1;
      end else begin
         $display("PASS:  LO-only write while held: HI kept, LO exact, no carry %t ns", $time);
      end
      ahb_write(1, MACHINE, `MTIME_HI_ADDR, 32'h00000077, 2, OK);
      repeat(`LF_CYCLES(8)) @(posedge free_clk);
      read_mtime(rb);
      if (rb != 64'h00000077_FFFFFFFE) begin
         $display("ERROR: HI-only write while held -- expected 0x00000077_FFFFFFFE, read 0x%h %t ns", rb, $time);
         error = error + 1;
      end else begin
         $display("PASS:  HI-only write while held: LO kept %t ns", $time);
      end

      // 5. the Zicntr time port while held
      zicntr_time_read(z0, "held #1");
      repeat(`LF_CYCLES(20)) @(posedge free_clk);
      zicntr_time_read(z1, "held #2");
      if (z1 != z0 || z0 != 64'h00000077_FFFFFFFE) begin
         $display("ERROR: Zicntr time while held -- 0x%h then 0x%h (expected 0x00000077_FFFFFFFE) %t ns", z0, z1, $time);
         error = error + 1;
      end else begin
         $display("PASS:  Zicntr time equal while held %t ns", $time);
      end
      target = 64'h00000200_00001000;
      ahb_write(1, MACHINE, `MTIME_HI_ADDR, target[63:32], 2, OK);
      ahb_write(1, MACHINE, `MTIME_LO_ADDR, target[31:0],  2, OK);
      repeat(`LF_CYCLES(8)) @(posedge free_clk);
      zicntr_time_read(z0, "held #3");
      if (z0 != target) begin
         $display("ERROR: Zicntr time after a write while held -- 0x%h, expected 0x%h %t ns", z0, target, $time);
         error = error + 1;
      end else begin
         $display("PASS:  Zicntr time returns the value written while held %t ns", $time);
      end

      // released: counting from the written value through the LO -> HI carry
      dbg_stoptime = 1'b0;
      repeat(`LF_CYCLES(10)) @(posedge free_clk);
      read_mtime(rb);
      if (rb <= target) begin
         $display("ERROR: MTIME not counting after the release -- 0x%h %t ns", rb, $time);
         error = error + 1;
      end else begin
         $display("PASS:  counting on from the written value after the release %t ns", $time);
      end

      repeat(21) @(posedge free_clk);
      $display("");
      stimulus_done = 1;
   end
