//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    reset_values
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : reset_values.v
// Module Description : Reset values: during and after reset uart_tx_o and rts_n_o
//                      are high and irq_o low; every register, alias and unmapped
//                      offset reads its documented value; no clock is requested
//                      while both directions are disabled.
//                      
//                      Doc "Register map", "Ports", "Clock request".
//----------------------------------------------------------------------------

integer a;
initial
   begin
      wait (presetn === 1'b0);
      repeat (3) @(posedge free_clk); #1;
      chk((dut_tx === 1'b1) && (dut_rts_n === 1'b1) && (irq === 1'b0), "lines idle and irq low during reset");
      wait_reset_done(5);
      repeat (5) @(posedge free_clk); #1;
      chk((dut_tx === 1'b1) && (dut_rts_n === 1'b1) && (irq === 1'b0), "lines idle and irq low after reset");
      chk(!pclk_en, "no clock requested while disabled");
      rd(R_INFO,       INFO_VALUE);
      rd(R_CTRL,       32'h0000_000C);
      rd(R_BAUD,       32'h0000_0000);
      rd(R_RXTO,       32'h0);
      rd(R_STATUS,     32'h4A00_0000);   // TX_IDLE, RTS_N, RX_LINE; CTS_N low (tied 0 by the bench)
      rd(R_THRESH,     32'h0);
      rd(R_IRQ_EN,     32'h0);
      rd(R_IRQ_EN_SET, 32'h0);
      rd(R_IRQ_EN_CLR, 32'h0);
      rd(R_IRQ_PEND,   I_TX_LOW);
      rd(R_TXDATA,     32'h0);
      rd(R_ACTION,     32'h0);
      rd(R_MDELEG,     MDELEG_RST_WORD);
      for (a = 32'h08; a < WIN_SIZE; a = a + ((a < 32'h80) ? 4 : 32'h40))
        if ((a == 32'h08) || (a == 32'h0C) || (a == 32'h18) || (a >= 32'h40 && a != 32'h60))
          rd(UART_BASE + a, 32'h0);
      rd(R_RXDATA,     32'h0);
      rd(R_IRQ_PEND,   I_TX_LOW | I_RX_UDF);
      stimulus_done = 1;
   end
