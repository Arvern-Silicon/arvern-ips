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
// Module Description : A W1C of DONE in the cycle the controller raises it:
//                      DONE is cleared by back-to-back IRQ_PEND writes while a
//                      STOP completes, the phase shifted by one cycle from one
//                      try to the next, until a write lands in the raising
//                      cycle; the bench checks that the event wins there.
//
// Doc "Register map" (IRQ_PEND).
//----------------------------------------------------------------------------
integer k;
initial
   begin
      wait_reset_done(5);
      i2c_setup(2);
      for (k = 0; (k < 8) && !cv_w1c_race; k = k + 1)
        begin
           wr(R_IRQ_PEND, 32'hFF);
           push(E_START | E_STOP | {T0, 1'b0});
           wait (apb_i2c_inst0.u_core.st == 3'd7);
           @(posedge free_clk);
           if (k % 2) @(posedge free_clk);
           #1;
           while (apb_i2c_inst0.u_core.st == 3'd7)
             apb_write(0, MACHINE, R_IRQ_PEND, I_DONE, SZ_W, OK);
           apb_write(1, MACHINE, R_IRQ_PEND, 32'h0, SZ_W, OK);
           wait_idle(100);
        end
      chk(cv_w1c_race, "a W1C landed in the raising cycle");
      stimulus_done = 1;
   end
