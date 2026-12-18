//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    random_stress
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : random_stress.v
// Module Description : Random stress: transactions with random length, target,
//                      pointer and mode (writes, register reads with repeated
//                      START, probes of absent addresses), random clock stretching,
//                      several transactions queued back to back, the receive FIFO
//                      drained as bytes arrive; the target memories end equal to
//                      a mirror of every write, and every read returns the mirror.
//                      
//                      Doc "Commands".
//----------------------------------------------------------------------------

reg  [7:0] mir0 [0:255];
reg  [7:0] mir1 [0:255];
integer    it, k, n, t, kind, p, q;
reg  [6:0] ad;
reg  [7:0] b;
initial
   begin
      for (k = 0; k < 256; k = k + 1) begin mir0[k] = k ^ 8'hA5; mir1[k] = k ^ 8'hA5; end
      wait_reset_done(5);
      i2c_setup(2);
      for (it = 0; it < 40; it = it + 1)
        begin
           if (it % 10 == 0)
             begin                                              // timing changes only while IDLE
                wait_idle(3000);
                i2c_setup(1 + ($urandom % 2));
             end
           t    = $urandom % 2;
           ad   = t ? T1 : T0;
           kind = $urandom % 4;
           p    = $urandom % 256;
           n    = 1 + ($urandom % 6);
           u_tgt0.stretch_bit_ns = ($urandom % 4 == 0) ? 400 : 0;
           u_tgt1.stretch_ack_ns = ($urandom % 4 == 0) ? 2000 : 0;
           if (kind <= 1)
             begin                                              // write n bytes
                push(E_START | {ad, 1'b0});
                push(p);
                for (k = 0; k < n; k = k + 1)
                  begin
                     b = $urandom;
                     push(((k == n - 1) ? E_STOP : 0) | b);
                     if (t) mir1[(p + k) % 256] = b; else mir0[(p + k) % 256] = b;
                  end
             end
           else if (kind == 2)
             begin                                              // register read
                push(E_START | {ad, 1'b0});
                push(p);
                push(E_START | {ad, 1'b1});
                push(E_READ | E_STOP | (n - 1));
                for (k = 0; k < n; k = k + 1)
                  rx_wait_exp(t ? mir1[(p + k) % 256] : mir0[(p + k) % 256], 2000);
             end
           else
             begin                                              // probe an absent address
                ad = 7'h40 + ($urandom % 8);
                push(E_START | E_STOP | {ad, 1'b0});
             end
           if ($urandom % 3 == 0) wait_idle(3000);
        end
      wait_idle(5000);
      u_tgt0.stretch_bit_ns = 0;
      u_tgt1.stretch_ack_ns = 0;
      for (k = 0; k < 256; k = k + 1)
        begin
           chk(u_tgt0.mem[k] == mir0[k], "target 0x50 memory equals the mirror");
           chk(u_tgt1.mem[k] == mir1[k], "target 0x68 memory equals the mirror");
        end
      stimulus_done = 1;
   end
