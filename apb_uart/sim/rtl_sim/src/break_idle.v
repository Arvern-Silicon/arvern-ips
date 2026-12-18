//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    break_idle
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : break_idle.v
// Module Description : Break from idle: with both directions idle (the clock
//                      gated), writing BREAK takes uart_tx_o low on the edge that
//                      ends the write's ACCESS cycle, with no further transfer;
//                      clearing it gives the one-bit mark and the block goes idle.
//                      
//                      Doc "Break", "Clock request".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, 32'h0);
      repeat (20) @(posedge free_clk); #1;
      wr(R_CTRL, C_BREAK | 32'h0C);
      repeat (2000) @(posedge free_clk); #1;
      chk(dut_tx === 1'b0, "break from idle takes the line low");
      wr(R_CTRL, 32'h0C);
      repeat (2000) @(posedge free_clk); #1;
      chk((dut_tx === 1'b1) && !apb_uart_inst0.tx_active, "mark, then idle");
      chk(u_dev.brk_cnt == 1, "one break seen");
      stimulus_done = 1;
   end
