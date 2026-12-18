//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    break_tx
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : break_tx.v
// Module Description : Break transmit: BREAK set during a character lets it
//                      complete, then holds uart_tx_o low until BREAK clears; one bit
//                      time of mark follows before the next character; the device
//                      logs one break of the expected length and the characters.
//                      
//                      Doc "Break".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_TX_EN);
      wr(R_TXDATA, 32'h6A);
      wait (apb_uart_inst0.tx_active);
      repeat (100) @(posedge free_clk);
      wr(R_CTRL, C_TX_EN | C_BREAK | 32'h0C);
      wr(R_TXDATA, 32'h6B);
      repeat (2500) @(posedge free_clk); #1;                // 50 us: 50 bits of break
      chk(dut_tx === 1'b0, "line held low during the break");
      wr(R_CTRL, C_TX_EN | 32'h0C);
      wait_tx_idle(200);
      u_dev.wait_rx(3, 50000.0);
      dev_exp(0, 8'h6A);
      chk(u_dev.rx_brk[1] && (u_dev.brk_cnt == 1), "one break");
      dev_exp(2, 8'h6B);
      stimulus_done = 1;
   end
