//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    slow_counts
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : slow_counts.v
// Module Description : Long counts: at BAUD 16 an idle receiver counts 4 080 ticks to
//                      an RXTO of 255 and saturates its idle count; at the largest
//                      BAUD (DIV 0xFFFF, FRAC 15) a start edge runs the receiver's tick
//                      counter through a whole tick before RX_EN is cleared.
//                      
//                      Doc "Baud rate", "Timeout".
//----------------------------------------------------------------------------

reg [31:0] v;
initial
   begin
      wait_reset_done(5);
      uart_setup(16, 8, 0, 0, 0, C_RX_EN);
      wr(R_RXTO, 32'd255);
      wr(R_IRQ_PEND, 32'h1FF);
      u_dev.send(8'h5A);
      wait_rx_lvl(1, 100);
      repeat (3800) @(posedge free_clk); #1;
      chk(!apb_uart_inst0.irq_sticky[6], "no timeout before 255 bit times");
      repeat (500) @(posedge free_clk); #1;
      chk(apb_uart_inst0.irq_sticky[6], "timeout after 255 bit times");
      repeat (300) @(posedge free_clk); #1;
      chk(apb_uart_inst0.u_core.r_idle == 12'hFFF, "the idle count saturates");
      u_dev.send(8'hA5);
      wait_rx_lvl(2, 100);
      rx_exp(11'h05A);
      rx_exp(11'h0A5);
      wr(R_IRQ_PEND, 32'h1FF);
      // a whole tick at the largest BAUD
      wr(R_BAUD, 32'hFFFFF);
      u_dev.glitch(200.0);
      repeat (140000) @(posedge free_clk); #1;
      chk(apb_uart_inst0.rx_active, "receiving at the largest BAUD");
      wr(R_CTRL, 32'h0);
      repeat (5) @(posedge free_clk); #1;
      chk(apb_uart_inst0.rx_level == 0, "nothing received");
      stimulus_done = 1;
   end
