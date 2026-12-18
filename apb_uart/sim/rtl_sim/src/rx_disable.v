//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    rx_disable
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : rx_disable.v
// Module Description : Receiver disabled in the middle of a character: the
//                      character is lost, nothing is pushed, RX_ACTIVE drops at once;
//                      re-enabled, the receiver takes the next character cleanly.
//                      
//                      Doc "Register map" (CTRL).
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_RX_EN);
      fork
        u_dev.send(8'h91);
        begin
          wait (apb_uart_inst0.rx_active);
          repeat (200) @(posedge free_clk); #1;
          wr(R_CTRL, 32'h0C);
          @(posedge free_clk); #1;                          // the engine sees RX_EN on the next edge
          chk(!apb_uart_inst0.rx_active, "RX_ACTIVE drops with RX_EN");
          repeat (20) @(posedge free_clk); #1;
          chk(dut_rts_n === 1'b1, "RTS rises with RX_EN cleared, the clock gated");
        end
      join
      u_dev.idle(2000.0);
      chk(apb_uart_inst0.rx_level == 0, "the character is lost");
      wr(R_CTRL, C_RX_EN | 32'h0C);
      u_dev.send(8'h92);
      wait_rx_lvl(1, 100);
      rx_exp(11'h092);
      stimulus_done = 1;
   end
