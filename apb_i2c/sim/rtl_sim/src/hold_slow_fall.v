//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    hold_slow_fall
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : hold_slow_fall.v
// Module Description : Data hold with a slow SCL fall: with SDA_HOLD = 1 and SCL
//                      falling several cycles slower than SDA, SDA changes only once SCL
//                      is seen low, never while it is still high (which a target
//                      would decode as a START or a STOP); the bytes arrive and
//                      the monitor sees no violation. Needs the slow_scl build
//                      (SCL falls 40 ns or more slower than SDA).
//                      
//                      Doc "Timing counts".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      if (TF_SCL < TF + 40)
        tb_skip("needs SCL to fall at least 40 ns slower than SDA");
      i2c_setup(0);
      wr(R_TIMING1, {12'h000, 4'd3, 16'd1});
      u_mon.clear_log;
      push(E_START | {T0, 1'b0});
      push(32'h44);
      push(E_STOP | 32'h3C);
      wait_done(2000);
      exp_ev(1, EV_B, {T0, 1'b0}, 0);
      exp_ev(2, EV_B, 8'h44, 0);
      exp_ev(3, EV_B, 8'h3C, 0);
      exp_ev(4, EV_P, 0, 0);
      chk(u_tgt0.mem[8'h44] == 8'h3C, "byte written");
      stimulus_done = 1;
   end
