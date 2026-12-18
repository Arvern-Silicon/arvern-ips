//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    write_read_rs
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : write_read_rs.v
// Module Description : Register read with a repeated START: address+W,
//                      pointer, Sr, address+R, two bytes with STOP, on target
//                      0x68 then 0x50; the monitor logs S, the bytes, Sr, the
//                      read bytes and P; a read entry without STOP followed by
//                      an entry with START uses NACK_LAST.
//                      
//                      Doc "Entries", "Timing counts".
//----------------------------------------------------------------------------

integer m;
initial
   begin
      wait_reset_done(5);
      for (m = 0; m < 3; m = m + 1)
        begin
           i2c_setup(m);
           u_mon.clear_log;
           wr(R_IRQ_PEND, 32'hFF);
           push(E_START | {T1, 1'b0});
           push(32'h20);
           push(E_START | {T1, 1'b1});
           push(E_READ | E_STOP | 32'd1);
           wait_done(2000);
           exp_ev(0, EV_S, 0, 0);
           exp_ev(1, EV_B, {T1, 1'b0}, 0);
           exp_ev(2, EV_B, 8'h20, 0);
           exp_ev(3, EV_SR, 0, 0);
           exp_ev(4, EV_B, {T1, 1'b1}, 0);
           exp_ev(5, EV_B, 8'h20 ^ 8'hA5, 0);
           exp_ev(6, EV_B, 8'h21 ^ 8'hA5, 1);
           exp_ev(7, EV_P, 0, 0);
           rx_exp(8'h20 ^ 8'hA5);
           rx_exp(8'h21 ^ 8'hA5);
        end
      // read, NACK_LAST, then a repeated START to the other target
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      u_tgt1.ptr = 8'h30;
      push(E_START | {T1, 1'b1});
      push(E_READ | E_NACKL | 32'd0);
      push(E_START | {T0, 1'b0});
      push(32'h33);
      push(E_STOP | 32'h5A);
      wait_done(2000);
      exp_ev(2, EV_B, 8'h30 ^ 8'hA5, 1);
      exp_ev(3, EV_SR, 0, 0);
      exp_ev(4, EV_B, {T0, 1'b0}, 0);
      exp_ev(7, EV_P, 0, 0);
      chk(u_tgt0.mem[8'h33] == 8'h5A, "byte written after the repeated START");
      rx_exp(8'h30 ^ 8'hA5);
      stimulus_done = 1;
   end
