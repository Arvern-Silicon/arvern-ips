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
// Module Description : Reset values: during and after reset both lines are
//                      released and irq_o is low; every register, alias and
//                      unmapped offset reads its documented value; no clock is
//                      requested while idle.
//                      
//                      Doc "Register map", "Ports", "Clock request".
//----------------------------------------------------------------------------

integer a;
initial
   begin
      wait (presetn === 1'b0);
      repeat (3) @(posedge free_clk); #1;
      chk(!dut_scl_pd && !dut_sda_pd && (irq === 1'b0), "lines released and irq low during reset");
      wait_reset_done(5);
      chk(!dut_scl_pd && !dut_sda_pd && (irq === 1'b0), "lines released and irq low after reset");
      repeat (5) @(posedge free_clk); #1;
      chk(!pclk_en, "no clock requested while idle");
      rd(R_INFO,       INFO_VALUE);
      rd(R_CTRL,       32'h0);
      rd(R_TIMING0,    32'hFFFF_FFFF);
      rd(R_TIMING1,    32'h0000_0000);
      rd(R_TIMEOUT,    32'h0);
      rd(R_STATUS,     32'h4C00_0000);
      rd(R_THRESH,     32'h0);
      rd(R_IRQ_EN,     32'h0);
      rd(R_IRQ_EN_SET, 32'h0);
      rd(R_IRQ_EN_CLR, 32'h0);
      rd(R_IRQ_PEND,   I_CMD_LOW);
      rd(R_CMD,        32'h0);
      rd(R_ACTION,     32'h0);
      rd(R_MDELEG,     MDELEG_RST_WORD);
      for (a = 32'h08; a < WIN_SIZE; a = a + ((a < 32'h80) ? 4 : 32'h40))
        if ((a == 32'h08) || (a == 32'h0C) || (a >= 32'h40 && a != 32'h60))
          rd(I2C_BASE + a, 32'h0);
      rd(R_RXDATA,     32'h0);
      rd(R_IRQ_PEND,   I_CMD_LOW | I_RX_UDF);
      stimulus_done = 1;
   end
