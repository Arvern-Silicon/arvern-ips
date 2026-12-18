//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    clock_stretch
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : clock_stretch.v
// Module Description : Clock stretching: target 0x50 holds SCL low after every
//                      falling edge, then after every acknowledge; the controller
//                      waits for SCL (no timeout set), every high phase still
//                      lasts SCL_HIGH, the monitor sees no violation, and writes
//                      and reads complete with the right data.
//                      
//                      Doc "Timing counts" (clock and data).
//----------------------------------------------------------------------------

integer m;
initial
   begin
      wait_reset_done(5);
      for (m = 0; m < 3; m = m + 1)
        begin
           i2c_setup(m);
           u_tgt0.stretch_bit_ns = (m == 0) ? 3000 : 1500;
           u_tgt0.stretch_ack_ns = 0;
           if (m == 2) u_tgt0.stretch_ack_ns = 20000;
           u_mon.clear_log;
           push(E_START | {T0, 1'b0});
           push(32'h70);
           push(E_STOP | (32'hD0 + m));
           wait_idle(5000);
           chk(u_tgt0.mem[8'h70] == 8'hD0 + m, "stretched write");
           push(E_START | {T0, 1'b0});
           push(32'h70);
           push(E_START | {T0, 1'b1});
           push(E_READ | E_STOP | 32'd0);
           rx_wait_exp(8'hD0 + m, 5000);
           wait_idle(500);
        end
      u_tgt0.stretch_bit_ns = 0;
      u_tgt0.stretch_ack_ns = 0;
      stimulus_done = 1;
   end
