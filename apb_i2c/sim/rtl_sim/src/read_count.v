//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    read_count
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : read_count.v
// Module Description : Reads with one entry: START and address+R, then a
//                      read entry of 1, 5 and 8 bytes with STOP (the last byte
//                      NACKed, the others ACKed); the bytes come from the
//                      target's pointer and reach RXDATA in order; a read split
//                      over two entries (NACK_LAST on the second only) gives the
//                      same stream.
//                      
//                      Doc "Entries".
//----------------------------------------------------------------------------

integer n, k, base;
initial
   begin
      wait_reset_done(5);
      i2c_setup(1);
      base = 0;
      for (n = 1; n <= 8; n = n + ((n == 1) ? 4 : 3))
        begin
           u_tgt0.ptr = 8'h40 + base;
           u_mon.clear_log;
           wr(R_IRQ_PEND, 32'hFF);
           push(E_START | {T0, 1'b1});
           push(E_READ | E_STOP | (n - 1));
           if (n <= RX_DEPTH)
             begin
                wait_done(2000);
                rd(R_STATUS, S_IDLE | S_SCL | S_SDA | (n << 16));
             end
           for (k = 0; k < n; k = k + 1)
             rx_wait_exp((8'h40 + base + k) ^ 8'hA5, 2000);
           wait_done(2000);
           exp_ev(1, EV_B, {T0, 1'b1}, 0);
           for (k = 0; k < n; k = k + 1)
             exp_ev(2 + k, EV_B, (8'h40 + base + k) ^ 8'hA5, (k == n - 1));
           exp_ev(2 + n, EV_P, 0, 0);
           base = base + n;
        end
      // the same stream over two read entries
      u_tgt0.ptr = 8'h80;
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b1});
      push(E_READ | 32'd2);
      push(E_READ | E_STOP | E_NACKL | 32'd1);
      for (k = 0; k < 5; k = k + 1)
        rx_wait_exp((8'h80 + k) ^ 8'hA5, 2000);
      wait_done(2000);
      for (k = 0; k < 5; k = k + 1)
        exp_ev(2 + k, EV_B, (8'h80 + k) ^ 8'hA5, (k == 4));
      stimulus_done = 1;
   end
