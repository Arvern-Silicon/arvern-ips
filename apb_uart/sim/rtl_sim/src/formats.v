//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    formats
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : formats.v
// Module Description : Frame formats: every combination of 5-8 data bits, no /
//                      even / odd parity and 1 / 2 stop bits, two characters each
//                      way; the device checks what the block sends, the block's
//                      entries carry the bytes without flags, truncated to the
//                      data bits.
//                      
//                      Doc "Frames".
//----------------------------------------------------------------------------

integer db, pm, st, k;
reg [7:0] b, m;
initial
   begin
      wait_reset_done(5);
      k = 0;
      for (db = 5; db <= 8; db = db + 1)
        for (pm = 0; pm < 3; pm = pm + 1)
          for (st = 0; st < 2; st = st + 1)
            begin
               uart_setup(50, db, pm != 0, pm == 2, st, C_TX_EN | C_RX_EN);
               m = (8'hFF >> (8 - db));
               u_dev.clear_log;
               b = $urandom;
               wr(R_TXDATA, b);
               wr(R_TXDATA, ~b);
               wait_tx_idle(200);
               u_dev.wait_rx(2, 50000.0);
               dev_exp(0, b & m);
               dev_exp(1, ~b & m);
               u_dev.send(b ^ 8'h5A);
               wait_rx_lvl(1, 100);
               rx_exp({3'b000, (b ^ 8'h5A) & m});
               k = k + 1;
            end
      chk(k == 24, "24 formats");
      stimulus_done = 1;
   end
