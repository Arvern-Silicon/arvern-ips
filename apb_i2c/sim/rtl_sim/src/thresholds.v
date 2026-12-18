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
// Module Description : Thresholds and interrupt: CMD_LOW follows level <= CMD_THR,
//                      RX_HIGH follows level >= RX_THR >= 1 (never with RX_THR = 0),
//                      the sticky causes set and clear, and irq_o is the OR of
//                      IRQ_PEND & IRQ_EN for each cause.
//                      
//                      Doc "Register map" (IRQ_PEND).
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      wr(R_THRESH, 32'h0000_0001);
      wr(R_IRQ_EN, I_CMD_LOW);
      chk(irq === 1'b1, "CMD_LOW with an empty FIFO");
      push(E_START | E_STOP | {T0, 1'b0});
      chk(irq === 1'b1, "CMD_LOW at level 1, threshold 1");
      push(E_START | E_STOP | {T0, 1'b0});
      #1;
      chk((irq === 1'b0) || (CMD_DEPTH < 2), "CMD_LOW clears above the threshold");
      wr(R_ACTION, A_CMD_FLUSH);
      // RX_HIGH
      i2c_setup(2);
      wr(R_IRQ_EN, I_RX_HIGH);
      wr(R_THRESH, 32'h0000_0000);
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | 32'd1);
      wait_done(500);
      chk(irq === 1'b0, "RX_HIGH off with RX_THR = 0");
      wr(R_THRESH, 32'h0002_0000);
      chk(irq === 1'b1, "RX_HIGH at level 2, threshold 2");
      rd(R_RXDATA, {24'h0, apb_i2c_inst0.rx_head});
      chk(irq === 1'b0, "RX_HIGH clears below the threshold");
      wr(R_ACTION, A_RX_FLUSH);
      // sticky causes reach irq_o one at a time
      wr(R_IRQ_PEND, 32'hFF);
      wr(R_THRESH, 32'h0);
      for (k = 2; k < 8; k = k + 1)
        begin
           wr(R_IRQ_EN, 32'h1 << k);
           chk(irq === 1'b0, "sticky cause clear");
        end
      wr(R_IRQ_EN, I_DONE | I_NACK);
      push(E_START | E_STOP | {7'h33, 1'b0});
      wait_done(500);
      chk(irq === 1'b1, "DONE and NACK raise irq_o");
      wr(R_IRQ_EN_CLR, I_DONE);
      chk(irq === 1'b1, "NACK alone");
      wr(R_IRQ_PEND, I_NACK);
      chk(irq === 1'b0, "cleared");
      wr(R_IRQ_EN, I_RX_HIGH);
      wr(R_THRESH, 32'h0001_0000);
      chk(irq === 1'b0, "no receive level cause");
      wr(R_IRQ_EN, 32'h0);
      wr(R_IRQ_PEND, 32'hFF);
      stimulus_done = 1;
   end
