//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    rx_errors
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : rx_errors.v
// Module Description : Receive errors: a wrong parity bit gives an entry with PE
//                      and RX_ERR; a 0 stop bit gives FE and RX_ERR; a break of 20
//                      bit times gives exactly one entry (byte 0, FE and BRK), the
//                      BREAK and RX_ERR causes; a character after each is received
//                      cleanly.
//                      
//                      Doc "Receiver".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 1, 0, 0, C_RX_EN);
      wr(R_IRQ_PEND, 32'h1FF);
      u_dev.send_err(8'h55, 1'b1, 1'b0);
      u_dev.send(8'h56);
      wait_rx_lvl((RX_DEPTH > 1) ? 2 : 1, 100);
      rx_exp(11'h255);
      if (RX_DEPTH > 1) rx_exp(11'h056);
      rd(R_IRQ_PEND, I_TX_LOW | I_RX_ERR | ((RX_DEPTH > 1) ? 0 : I_RX_OVR));
      wr(R_IRQ_PEND, 32'h1FF);
      uart_setup(50, 8, 0, 0, 0, C_RX_EN);
      u_dev.send_err(8'h81, 1'b0, 1'b1);
      wait_rx_lvl(1, 100);
      rx_exp(11'h181);
      rd(R_IRQ_PEND, I_TX_LOW | I_RX_ERR);
      wr(R_IRQ_PEND, 32'h1FF);
      u_dev.send_break(20);
      u_dev.idle(500.0);
      chk(apb_uart_inst0.rx_level == 1, "one entry for a break");
      rx_exp(11'h500);
      rd(R_IRQ_PEND, I_TX_LOW | I_RX_ERR | I_BREAK);
      wr(R_IRQ_PEND, 32'h1FF);
      rd(R_IRQ_PEND, I_TX_LOW);
      u_dev.send(8'hE7);
      wait_rx_lvl(1, 100);
      rx_exp(11'h0E7);
      stimulus_done = 1;
   end
