//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    reset_in_operation
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : reset_in_operation.v
// Module Description : Reset in operation: a reset in the middle of a transmitted
//                      character returns uart_tx_o high at once and restores every
//                      register; the block then sends and receives normally.
//                      
//                      Doc "Ports".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_TX_EN | C_RX_EN);
      tb_allow_dev_err = 1'b1;
      u_dev.quiet = 1'b1;
      wr(R_TXDATA, 32'h00);
      wait (apb_uart_inst0.tx_active);
      repeat (300) @(posedge free_clk);
      cv_reset_busy = apb_uart_inst0.tx_active;
      presetn = 1'b0;
      repeat (3) @(posedge free_clk); #1;
      chk((dut_tx === 1'b1) && (dut_rts_n === 1'b1), "lines idle in reset");
      presetn = 1'b1;
      repeat (5) @(posedge free_clk); #1;
      rd(R_CTRL, 32'h0C);
      rd(R_BAUD, 32'h0);
      u_dev.idle(20000.0);                                // the device finishes the cut character
      u_dev.clear_log;
      u_dev.clear_errors;
      u_dev.quiet = 1'b0;
      tb_allow_dev_err = 1'b0;
      uart_setup(50, 8, 0, 0, 0, C_TX_EN | C_RX_EN);
      wr(R_TXDATA, 32'h3F);
      wait_tx_idle(100);
      u_dev.wait_rx(1, 30000.0);
      dev_exp(0, 8'h3F);
      u_dev.send(8'hF3);
      wait_rx_lvl(1, 100);
      rx_exp(11'h0F3);
      stimulus_done = 1;
   end
