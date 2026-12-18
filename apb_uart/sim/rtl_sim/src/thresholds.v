//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    thresholds
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : thresholds.v
// Module Description : Thresholds and interrupt: TX_LOW follows level <= TX_THR,
//                      RX_HIGH follows level >= RX_THR >= 1 (never with RX_THR = 0),
//                      each sticky cause reaches irq_o through IRQ_EN, and the
//                      _SET / _CLR aliases mask and unmask single causes.
//                      
//                      Doc "Register map" (IRQ_PEND).
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      wr(R_THRESH, 32'h0000_0001);
      wr(R_IRQ_EN, I_TX_LOW);
      chk(irq === 1'b1, "TX_LOW with an empty FIFO");
      wr(R_TXDATA, 32'h11);
      chk(irq === 1'b1, "TX_LOW at level 1, threshold 1");
      if (TX_DEPTH > 1)
        begin
           wr(R_TXDATA, 32'h12);
           #1;
           chk(irq === 1'b0, "TX_LOW clears above the threshold");
        end
      wr(R_ACTION, A_TX_FLUSH);
      // RX_HIGH
      uart_setup(50, 8, 0, 0, 0, C_RX_EN);
      wr(R_IRQ_EN, I_RX_HIGH);
      wr(R_THRESH, 32'h0000_0000);
      u_dev.send(8'h21);
      if (RX_DEPTH > 1) u_dev.send(8'h22);
      u_dev.idle(1000.0);
      chk(irq === 1'b0, "RX_HIGH off with RX_THR = 0");
      wr(R_THRESH, (RX_DEPTH > 1) ? 32'h0002_0000 : 32'h0001_0000);
      chk(irq === 1'b1, "RX_HIGH at the threshold");
      rd(R_RXDATA, 32'h21);
      chk(irq === 1'b0, "RX_HIGH clears below the threshold");
      wr(R_ACTION, A_RX_FLUSH);
      // sticky causes one at a time
      wr(R_IRQ_PEND, 32'h1FF);
      wr(R_THRESH, 32'h0);
      for (k = 2; k < 9; k = k + 1)
        begin
           wr(R_IRQ_EN, 32'h1 << k);
           chk(irq === 1'b0, "sticky cause clear");
        end
      wr(R_IRQ_EN, I_RX_UDF | I_TX_OVF);
      rd(R_RXDATA, 32'h0);
      chk(irq === 1'b1, "RX_UDF raises irq_o");
      wr(R_IRQ_EN_CLR, I_RX_UDF);
      chk(irq === 1'b0, "masked");
      wr(R_IRQ_EN_SET, I_RX_UDF);
      chk(irq === 1'b1, "unmasked");
      wr(R_IRQ_PEND, I_RX_UDF);
      chk(irq === 1'b0, "cleared");
      wr(R_IRQ_EN, 32'h0);
      stimulus_done = 1;
   end
