//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    write_basic
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : write_basic.v
// Module Description : Writes in each mode (Standard, Fast, Fast-mode Plus):
//                      START, address, pointer, three data bytes, STOP to target
//                      0x50; the monitor sees exactly that sequence with every
//                      byte acknowledged and no timing violation; the target
//                      memory holds the bytes; DONE set, IDLE again, no other
//                      cause pending.
//                      
//                      Doc "Entries", "Timing counts".
//----------------------------------------------------------------------------

integer m, k;
initial
   begin
      wait_reset_done(5);
      for (m = 0; m < 3; m = m + 1)
        begin
           i2c_setup(m);
           u_mon.clear_log;
           wr(R_IRQ_PEND, 32'hFF);
           push(E_START | {T0, 1'b0});
           push(32'h10 + m);
           push(32'hC1 + m);
           push(32'hC2 + m);
           push(E_STOP | (32'hC3 + m));
           wait_done(2000);
           wait_idle(100);
           rd(R_IRQ_PEND, I_DONE | I_CMD_LOW);
           exp_ev(0, EV_S, 0, 0);
           exp_ev(1, EV_B, {T0, 1'b0}, 0);
           exp_ev(2, EV_B, 8'h10 + m, 0);
           exp_ev(3, EV_B, 8'hC1 + m, 0);
           exp_ev(4, EV_B, 8'hC2 + m, 0);
           exp_ev(5, EV_B, 8'hC3 + m, 0);
           exp_ev(6, EV_P, 0, 0);
           chk(mon_ev == 7, "seven bus events");
           for (k = 0; k < 3; k = k + 1)
             chk(u_tgt0.mem[8'h10 + m + k] == 8'hC1 + m + k, "target memory holds the bytes");
        end
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);
      stimulus_done = 1;
   end
