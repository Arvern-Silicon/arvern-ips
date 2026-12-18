//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    rx_basic
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : rx_basic.v
// Module Description : Receive: the device sends a string at 1 Mbaud, 8N1; each
//                      character reaches RXDATA in order with no flag; RX_ACTIVE
//                      is set during a character; RX_LINE follows the line.
//                      
//                      Doc "Receiver".
//----------------------------------------------------------------------------

integer k, n;
reg [8*16-1:0] msg;
initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_RX_EN);
      msg = "The quick brown!";
      n = 0;
      fork
        u_dev.send_str(msg, 16);
        begin
          for (k = 0; k < 16; k = k + 1)
            begin
               wait_rx_lvl(1, 200);
               rx_exp({3'b000, msg[(15-k)*8 +: 8]});
            end
        end
      join
      chk(cv_rx_char, "characters received");
      stimulus_done = 1;
   end
