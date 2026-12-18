//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    flow_ctrl
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : flow_ctrl.v
// Module Description : Flow control: with CTS_EN and cts_n_i high the transmitter
//                      starts nothing; the character in progress when CTS falls away
//                      completes; with RTS_EN a sender obeying RTS fills the receive
//                      FIFO to depth - 2 (or 1 with a 2-entry FIFO) at most and
//                      never overruns, and RTS returns low as software drains it.
//                      
//                      Doc "Transmitter", "Flow control".
//----------------------------------------------------------------------------

integer k, j, n;
reg [31:0] v;
initial
   begin
      wait_reset_done(5);
      // CTS
      uart_setup(50, 8, 0, 0, 0, C_TX_EN | C_CTS_EN);
      tb_cts_n = 1'b1;
      repeat (5) @(posedge free_clk);
      wr(R_TXDATA, 32'h61);
      repeat (500) @(posedge free_clk); #1;
      chk(!apb_uart_inst0.tx_active && (dev_rx_cnt == 0), "CTS high: nothing sent");
      rdv(R_STATUS, v);
      chk(v[26], "STATUS.CTS_N reads the high line");
      tb_cts_n = 1'b0;
      wait (apb_uart_inst0.tx_active);
      repeat (50) @(posedge free_clk);
      tb_cts_n = 1'b1;                                     // the character in progress completes
      wr(R_TXDATA, 32'h62);
      wait (!apb_uart_inst0.tx_active);                   // the second byte stays queued
      u_dev.wait_rx(1, 30000.0);
      repeat (500) @(posedge free_clk); #1;
      chk(dev_rx_cnt == 1, "second byte held by CTS");
      dev_exp(0, 8'h61);
      tb_cts_n = 1'b0;
      wait_tx_idle(100);
      u_dev.wait_rx(2, 30000.0);
      dev_exp(1, 8'h62);
      // RTS
      uart_setup(50, 8, 0, 0, 0, C_RX_EN | C_RTS_EN);
      u_dev.obey_rts = 1'b1;
      wr(R_IRQ_PEND, 32'h1FF);
      n = RX_DEPTH + 4;
      fork
        begin
          for (k = 0; k < n; k = k + 1)
            u_dev.send(8'h20 + k);
        end
        begin
          wait (apb_uart_inst0.rx_level + 2 > RX_DEPTH);   // the RTS threshold
          repeat (3) @(posedge free_clk); #1;
          chk(dut_rts_n === 1'b1, "RTS high with the FIFO near full");
          repeat (1600) @(posedge free_clk); #1;          // three character times: the sender holds off
          chk(apb_uart_inst0.rx_level <= RX_DEPTH, "sender held off");
          chk(!apb_uart_inst0.irq_sticky[3], "no overrun while held off");
          for (j = 0; j < n; j = j + 1)
            begin
               wait_rx_lvl(1, 200);
               rx_exp({3'b000, 8'h20 + j[7:0]});
            end
        end
      join
      chk(!apb_uart_inst0.irq_sticky[3], "no overrun");
      u_dev.obey_rts = 1'b0;
      stimulus_done = 1;
   end
