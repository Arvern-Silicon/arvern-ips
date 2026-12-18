//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    mtimer_stoptime
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : mtimer_stoptime.v
// Module Description : dbg_stoptime_i (the core's dcsr.stoptime in Debug
//                      Mode) holds MTIME:
//                        1. MTIME counts with dbg_stoptime_i low
//                        2. held: two reads far apart return the same count,
//                           and an MTIMECMP just above it does not raise MTIP
//                        3. a write while held lands and stays exact (a
//                           debugger setting MTIME during a halt)
//                        4. released: MTIME counts on from the written value
//                           and reaches MTIMECMP (MTIP rises)
//----------------------------------------------------------------------------

reg [63:0] rb;
reg [63:0] rb2;
reg [63:0] target;

`define MTIME_LO_ADDR    32'h0040BFF8
`define MTIME_HI_ADDR    32'h0040BFFC
`define MTIMECMP_LO_ADDR 32'h00404000
`define MTIMECMP_HI_ADDR 32'h00404004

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
      repeat(100) @(posedge free_clk);

      ahb_write(1, MACHINE, `MTIMECMP_HI_ADDR, 32'hFFFFFFFF, 2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, 32'hFFFFFFFF, 2, OK);

      $display(" ===============================================");
      $display("|      MTIME : DEBUG STOP-TIME                  |");
      $display(" ===============================================");

      // 1. counting
      read_mtime(rb);
      repeat(`LF_CYCLES(20)) @(posedge free_clk);
      read_mtime(rb2);
      if (rb2 <= rb) begin
         $display("ERROR: MTIME not counting with dbg_stoptime_i low -- 0x%h then 0x%h %t ns", rb, rb2, $time);
         error = error + 1;
      end else begin
         $display("PASS:  MTIME counts with dbg_stoptime_i low %t ns", $time);
      end

      // 2. held (the synchroniser's latency first), MTIP held off
      dbg_stoptime = 1'b1;
      repeat(`LF_CYCLES(4)) @(posedge free_clk);
      read_mtime(rb);
      target = rb + 64'd3;
      ahb_write(1, MACHINE, `MTIMECMP_HI_ADDR, target[63:32], 2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, target[31:0],  2, OK);
      repeat(`LF_CYCLES(40)) @(posedge free_clk);
      read_mtime(rb2);
      if (rb2 != rb) begin
         $display("ERROR: MTIME moved while held -- 0x%h then 0x%h %t ns", rb, rb2, $time);
         error = error + 1;
      end else begin
         $display("PASS:  MTIME held at 0x%h_%h over 40 LF periods %t ns", rb[63:32], rb[31:0], $time);
      end
      if (tb_ahb_aclint.dut.irq_m_timer_o[0] !== 1'b0) begin
         $display("ERROR: MTIP raised while MTIME was held below MTIMECMP %t ns", $time);
         error = error + 1;
      end else begin
         $display("PASS:  no MTIP while held below MTIMECMP %t ns", $time);
      end

      // 3. a write while held lands, exact
      ahb_write(1, MACHINE, `MTIMECMP_HI_ADDR, 32'hFFFFFFFF, 2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, 32'hFFFFFFFF, 2, OK);
      target = 64'h00000123_FFFFFFF0;
      ahb_write(1, MACHINE, `MTIME_HI_ADDR, target[63:32], 2, OK);
      ahb_write(1, MACHINE, `MTIME_LO_ADDR, target[31:0],  2, OK);
      repeat(`LF_CYCLES(20)) @(posedge free_clk);
      read_mtime(rb);
      if (rb != target) begin
         $display("ERROR: MTIME write while held -- wrote 0x%h, read 0x%h %t ns", target, rb, $time);
         error = error + 1;
      end else begin
         $display("PASS:  MTIME write while held lands exactly %t ns", $time);
      end

      // 4. released: counts on from the written value (through the LO->HI carry) and reaches MTIMECMP
      target = target + 64'd40;
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, 32'hFFFFFFFF, 2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_HI_ADDR, target[63:32], 2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, target[31:0],  2, OK);
      repeat(`LF_CYCLES(4)) @(posedge free_clk);
      dbg_stoptime = 1'b0;
      repeat(`LF_CYCLES(80)) @(posedge free_clk);
      read_mtime(rb2);
      if (rb2 <= 64'h00000123_FFFFFFF0) begin
         $display("ERROR: MTIME not counting after release -- 0x%h %t ns", rb2, $time);
         error = error + 1;
      end else begin
         $display("PASS:  MTIME counts on after release (0x%h_%h) %t ns", rb2[63:32], rb2[31:0], $time);
      end
      if (tb_ahb_aclint.dut.irq_m_timer_o[0] !== 1'b1) begin
         $display("ERROR: MTIP not raised after release past MTIMECMP %t ns", $time);
         error = error + 1;
      end else begin
         $display("PASS:  MTIP raised after release past MTIMECMP %t ns", $time);
      end

      ahb_write(1, MACHINE, `MTIMECMP_HI_ADDR, 32'hFFFFFFFF, 2, OK);
      ahb_write(1, MACHINE, `MTIMECMP_LO_ADDR, 32'hFFFFFFFF, 2, OK);
      repeat(21) @(posedge free_clk);
      $display("");
      stimulus_done = 1;
   end
