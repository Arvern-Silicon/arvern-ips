//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    baud_frac
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : baud_frac.v
// Module Description : Fractional baud: for BAUD values with and without FRAC
//                      (16, 37, 101, 434, 1000) a character each way; the device's
//                      bit-timing check (one cycle of tolerance per edge) confirms
//                      that every bit lasts BAUD cycles on average, and DIV = 0
//                      acts as 1.
//                      
//                      Doc "Baud rate".
//----------------------------------------------------------------------------

integer i;
reg [19:0] bv;
initial
   begin
      wait_reset_done(5);
      for (i = 0; i < 6; i = i + 1)
        begin
           bv = (i == 0) ? 20'd16 : (i == 1) ? 20'd37 : (i == 2) ? 20'd101 : (i == 3) ? 20'd434 : (i == 4) ? 20'd1000 : 20'd5;
           uart_setup(bv, 8, 1, 0, 0, C_TX_EN | C_RX_EN);
           if (i == 5)                                   // DIV = 0, FRAC = 5: acts as DIV 1 -> 21 cycles
             begin
                u_dev.tx_bit_ns = 21 * PCLK_NS;
                u_dev.rx_bit_ns = 21 * PCLK_NS;
                u_dev.tol_frac  = 0.1;
             end
           u_dev.clear_log;
           wr(R_TXDATA, 32'hA5 ^ i);
           wait_tx_idle(2000);
           u_dev.wait_rx(1, 200000.0);
           dev_exp(0, 8'hA5 ^ i);
           u_dev.send(8'h3C ^ i);
           wait_rx_lvl(1, 2000);
           rx_exp({3'b000, 8'h3C ^ i[7:0]});
        end
      stimulus_done = 1;
   end
