//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    flush
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : flush.v
// Module Description : Flushes: TX_FLUSH while a character is being sent lets it
//                      complete and drops the bytes behind it; RX_FLUSH empties the
//                      receive FIFO and the next characters are received normally.
//                      
//                      Doc "Register map" (ACTION).
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_TX_EN | C_RX_EN);
      for (k = 0; k < TX_DEPTH; k = k + 1)
        wr(R_TXDATA, 32'h40 + k);
      wait (apb_uart_inst0.tx_active);
      repeat (100) @(posedge free_clk); #1;
      wr(R_ACTION, A_TX_FLUSH);
      wait_tx_idle(200);
      u_dev.idle(3000.0);
      chk(dev_rx_cnt <= 2, "only the character in progress completes");
      dev_exp(0, 8'h40);
      u_dev.send(8'h77);
      u_dev.send(8'h78);
      wait_rx_lvl((RX_DEPTH > 1) ? 2 : 1, 100);
      wr(R_ACTION, A_RX_FLUSH);
      rd(R_STATUS, 32'hC200_0000);       // BUSY (RX_EN), TX_IDLE, RX_LINE; RTS_N and CTS_N low
      u_dev.send(8'h79);
      wait_rx_lvl(1, 100);
      rx_exp(11'h079);
      stimulus_done = 1;
   end
