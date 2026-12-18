//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    loopback
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : loopback.v
// Module Description : Loopback: with LOOPBACK the receiver gets the transmitter's
//                      characters (all formats of one sample), uart_tx_o stays high
//                      (the device receives nothing), and CTS follows RTS.
//                      
//                      Doc "Loopback".
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      uart_setup(37, 7, 1, 1, 1, C_TX_EN | C_RX_EN | C_LOOPBACK | C_CTS_EN | C_RTS_EN);
      for (k = 0; k < 4; k = k + 1)                        // RTS holds the transmitter (CTS = RTS) until drained
        begin
           wr(R_TXDATA, 32'h10 * k + 3);
           wait_rx_lvl(1, 200);
           rx_exp({3'b000, (8'h10 * k[7:0] + 8'h03) & 8'h7F});
        end
      chk(dev_rx_cnt == 0, "nothing on uart_tx_o");
      stimulus_done = 1;
   end
