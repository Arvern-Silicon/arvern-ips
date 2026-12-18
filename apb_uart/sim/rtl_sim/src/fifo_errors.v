//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    fifo_errors
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : fifo_errors.v
// Module Description : FIFO errors and limits: the transmit FIFO fills to its
//                      depth with TX_EN = 0, a write to a full FIFO drops the byte
//                      and sets TX_OVF, a TXDATA write without byte lane 0 pushes
//                      nothing and sets no flag; reading an empty RXDATA returns 0
//                      and sets RX_UDF; characters arriving at a full receive FIFO
//                      are lost with RX_OVR while the stored ones stay intact.
//                      
//                      Doc "Register map", "Receiver".
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      for (k = 0; k < TX_DEPTH; k = k + 1)
        begin
           wr(R_TXDATA, 32'h30 + k);
           rd(R_STATUS, 32'h0A00_0000 | (k + 1));
        end
      wr(R_TXDATA, 32'h99);
      rd(R_IRQ_PEND, I_TX_OVF | ((TX_DEPTH == 0) ? I_TX_LOW : 0));
      wr(R_IRQ_PEND, 32'h1FF);
      apb_write(1, MACHINE, R_TXDATA + 1, 32'h41, SZ_B, OK);
      apb_write(1, MACHINE, R_TXDATA + 2, 32'h4142, SZ_H, OK);
      rd(R_IRQ_PEND, 32'h0);
      rd(R_STATUS, 32'h0A00_0000 | TX_DEPTH);
      wr(R_ACTION, A_TX_FLUSH);
      rd(R_STATUS, 32'h4A00_0000);
      rd(R_RXDATA, 32'h0);
      rd(R_IRQ_PEND, I_TX_LOW | I_RX_UDF);
      wr(R_IRQ_PEND, 32'h1FF);
      // receive overrun
      uart_setup(50, 8, 0, 0, 0, C_RX_EN);
      for (k = 0; k < RX_DEPTH + 2; k = k + 1)
        u_dev.send(k[7:0] ^ 8'h3C);
      u_dev.idle(2000.0);
      rd(R_IRQ_PEND, I_TX_LOW | I_RX_OVR);
      wr(R_IRQ_PEND, 32'h1FF);
      rd(R_IRQ_PEND, I_TX_LOW);
      for (k = 0; k < RX_DEPTH; k = k + 1)
        rx_exp({3'b000, k[7:0] ^ 8'h3C});
      stimulus_done = 1;
   end
