//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    glitch
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : glitch.v
// Module Description : Glitches: low pulses shorter than half a bit on an idle
//                      line start no character (the start bit is not confirmed at
//                      its middle); a character right after is received intact.
//                      
//                      Doc "Receiver".
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_RX_EN);
      for (k = 0; k < 4; k = k + 1)
        u_dev.glitch(100.0 + k * 80.0);
      chk(apb_uart_inst0.rx_level == 0, "no character from glitches");
      chk(cv_glitch, "start bit rejected at its middle");
      u_dev.send(8'h4B);
      wait_rx_lvl(1, 100);
      rx_exp(11'h04B);
      stimulus_done = 1;
   end
