//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    rx_timeout
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : rx_timeout.v
// Module Description : Receive timeout: with RXTO = 4 and three characters below
//                      the threshold, RX_TO rises after four idle bit times, once;
//                      it does not rise while the FIFO is empty; the next character
//                      re-arms it; RXTO = 0 disables it.
//                      
//                      Doc "Timeout".
//----------------------------------------------------------------------------

integer t0;
initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_RX_EN);
      wr(R_RXTO, 32'd4);
      wr(R_THRESH, 32'h0010_0000);
      wr(R_IRQ_PEND, 32'h1FF);
      u_dev.send(8'h01);
      u_dev.send(8'h02);
      u_dev.send(8'h03);
      chk(!apb_uart_inst0.irq_sticky[6], "no timeout during the stream");
      t0 = free_cnt;
      while (!apb_uart_inst0.irq_sticky[6] && (free_cnt - t0 < 2000)) @(posedge free_clk);
      chk(apb_uart_inst0.irq_sticky[6], "RX_TO after the pause");
      chk((free_cnt - t0) >= 150 && (free_cnt - t0) <= 260, "after about four bit times (plus half a stop bit)");
      wr(R_IRQ_PEND, I_RX_TO);
      repeat (1000) @(posedge free_clk); #1;
      chk(!apb_uart_inst0.irq_sticky[6], "once per pause");
      wr(R_ACTION, A_RX_FLUSH);
      u_dev.send(8'h04);
      wr(R_ACTION, A_RX_FLUSH);
      repeat (1000) @(posedge free_clk); #1;
      chk(!apb_uart_inst0.irq_sticky[6], "no timeout with an empty FIFO");
      u_dev.send(8'h05);
      repeat (1000) @(posedge free_clk); #1;
      chk(apb_uart_inst0.irq_sticky[6], "re-armed by the next character");
      wr(R_IRQ_PEND, I_RX_TO);
      wr(R_RXTO, 32'd0);
      u_dev.send(8'h06);
      repeat (1000) @(posedge free_clk); #1;
      chk(!apb_uart_inst0.irq_sticky[6], "RXTO = 0: no timeout");
      stimulus_done = 1;
   end
