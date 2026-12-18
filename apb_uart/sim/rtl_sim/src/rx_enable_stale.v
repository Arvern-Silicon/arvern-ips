//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    rx_enable_stale
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : rx_enable_stale.v
// Module Description : Receiver enable with stale input samples: the clock last
//                      stopped right after the receive line was sampled low, so the
//                      synchroniser holds a falling pair; enabling the receiver
//                      on an idle line must start no character (RX_ACTIVE stays 0),
//                      and a character sent right after is received intact.
//                      
//                      Doc "Receiver", "Clock request".
//----------------------------------------------------------------------------

integer k, act;
initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, 32'h0);
      repeat (20) @(posedge free_clk); #1;
      // one read: the line low at its last clock edge only
      fork
        rd(R_INFO, INFO_VALUE);
        begin
          @(posedge pclk); #2 tb_rx_low = 1'b1;
          @(posedge pclk); #2 tb_rx_low = 1'b0;
        end
      join
      repeat (50) @(posedge free_clk); #1;
      act = 0;
      fork
        wr(R_CTRL, C_RX_EN | 32'h0C);
        begin
          for (k = 0; k < 200; k = k + 1)
            begin
               @(posedge free_clk); #1;
               if (apb_uart_inst0.rx_active) act = act + 1;
            end
        end
      join
      chk(act == 0, "no phantom start on an idle line");
      u_dev.send(8'hB4);
      wait_rx_lvl(1, 100);
      rx_exp(11'h0B4);
      stimulus_done = 1;
   end
