//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    w1c_race
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : w1c_race.v
// Module Description : A W1C of TX_DONE in the cycle the transmitter raises it:
//                      back-to-back IRQ_PEND writes around the end of a stop bit,
//                      the phase shifted by one cycle from one try to the next, until
//                      a write lands in the raising cycle; the bench checks that the
//                      event wins there.
//                      
//                      Doc "Register map" (IRQ_PEND).
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      uart_setup(16, 8, 0, 0, 0, C_TX_EN);
      for (k = 0; (k < 8) && !cv_w1c_race; k = k + 1)
        begin
           wr(R_IRQ_PEND, 32'h1FF);
           wr(R_TXDATA, 32'h5A);
           wait ((apb_uart_inst0.u_core.t_st == 3'd4) && (apb_uart_inst0.u_core.t_tk == 4'h8));
           @(posedge free_clk);
           if (k % 2) @(posedge free_clk);
           #1;
           while (apb_uart_inst0.tx_active)
             apb_write(0, MACHINE, R_IRQ_PEND, I_TX_DONE, SZ_W, OK);
           apb_write(1, MACHINE, R_IRQ_PEND, 32'h0, SZ_W, OK);
        end
      chk(cv_w1c_race, "a W1C landed in the raising cycle");
      tb_allow_dev_err = 1'b1;                            // characters are cut short by the polling, not checked
      stimulus_done = 1;
   end
