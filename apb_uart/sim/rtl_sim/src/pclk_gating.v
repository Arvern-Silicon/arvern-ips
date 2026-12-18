//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    pclk_gating
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : pclk_gating.v
// Module Description : Clock request: none while both directions are disabled
//                      or with TX_EN only and nothing to send; requested while a
//                      character is sent and dropped after the last stop bit;
//                      requested for as long as the receiver is enabled; requested
//                      while a byte waits for CTS; a gated clock loses nothing.
//                      
//                      Doc "Clock request".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_TX_EN);
      repeat (5) @(posedge free_clk); #1;
      chk(!pclk_en, "TX enabled, nothing to send: no request");
      wr(R_TXDATA, 32'h55);
      #1;
      chk(pclk_en, "a byte to send: request");
      wait_tx_idle(100);
      repeat (5) @(posedge free_clk); #1;
      chk(!pclk_en, "sent: no request");
      u_dev.wait_rx(1, 50000.0);
      dev_exp(0, 8'h55);
      wr(R_CTRL, C_TX_EN | C_CTS_EN | 32'h0C);
      tb_cts_n = 1'b1;
      wr(R_TXDATA, 32'h66);
      repeat (200) @(posedge free_clk); #1;
      chk(pclk_en && (dev_rx_cnt == 1), "byte held by CTS keeps the clock, nothing sent");
      tb_cts_n = 1'b0;
      wait_tx_idle(100);
      u_dev.wait_rx(2, 50000.0);
      dev_exp(1, 8'h66);
      wr(R_CTRL, C_RX_EN | 32'h0C);
      repeat (200) @(posedge free_clk); #1;
      chk(pclk_en, "receiver enabled: request");
      u_dev.send(8'hC3);
      wait_rx_lvl(1, 100);
      rx_exp(11'h0C3);
      wr(R_CTRL, 32'h0C);
      repeat (5) @(posedge free_clk); #1;
      chk(!pclk_en, "disabled again: no request");
      stimulus_done = 1;
   end
