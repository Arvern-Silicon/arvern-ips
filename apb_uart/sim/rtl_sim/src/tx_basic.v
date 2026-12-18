//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    tx_basic
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : tx_basic.v
// Module Description : Transmit: a string at 1 Mbaud, 8N1, sent back to back from
//                      the FIFO and checked by the device (format and bit timing);
//                      TX_DONE after the last stop bit only; TX_IDLE and TX_ACTIVE
//                      follow.
//                      
//                      Doc "Transmitter".
//----------------------------------------------------------------------------

integer k;
reg [8*16-1:0] msg;
initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_TX_EN);
      msg = "Hello, aRVern!\r\n";
      wr(R_IRQ_PEND, 32'h1FF);
      for (k = 0; k < 16; k = k + 1)
        begin
           while (apb_uart_inst0.tx_full) @(posedge free_clk);
           #1;
           wr(R_TXDATA, msg[(15-k)*8 +: 8]);
           if (k == 1) chk(!apb_uart_inst0.irq_sticky[0], "no TX_DONE while bytes remain");
        end
      rdv(R_STATUS, msg[31:0]);
      chk((msg[31:0] & S_TX_ACTIVE) != 0, "TX_ACTIVE while sending");
      wait_tx_idle(500);
      u_dev.wait_rx(16, 100000.0);
      msg = "Hello, aRVern!\r\n";
      for (k = 0; k < 16; k = k + 1)
        dev_exp(k, msg[(15-k)*8 +: 8]);
      rd(R_IRQ_PEND, I_TX_LOW | I_TX_DONE);
      rd(R_STATUS, 32'h4A00_0000);       // TX_IDLE, RTS_N (receiver off), RX_LINE
      stimulus_done = 1;
   end
