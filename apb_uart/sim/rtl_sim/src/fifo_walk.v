//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    fifo_walk
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : fifo_walk.v
// Module Description : FIFO walk: every storage bit of both FIFOs written 1, then 0.
//                      Transmit FIFO filled with 0xFF, then 0x00 (TX_EN = 0); receive
//                      FIFO filled in 8E1 with 0xFF, breaks, 0x00 with a parity error
//                      and 0x00. The head register takes the first word, so each FIFO
//                      is then drained and refilled to wrap its write pointer onto the
//                      last storage word.
//                      
//                      Doc "Transmitter", "Receiver".
//----------------------------------------------------------------------------

integer k, p;
localparam [31:0] C_8BITS = 32'h00C;              // DBITS = 8
reg [10:0] e;
task send_kind;                                   // 0: 0xFF, 1: break, 2: 0x00 parity error, 3: 0x00
   input integer kind;
   begin
      case (kind)
        0: u_dev.send(8'hFF);
        1: u_dev.send_break(12);
        2: u_dev.send_err(8'h00, 1'b1, 1'b0);
        default: u_dev.send(8'h00);
      endcase
   end
endtask
function [10:0] entry_of;
   input integer kind;
   entry_of = (kind == 0) ? 11'h0FF : (kind == 1) ? 11'h500 : (kind == 2) ? 11'h200 : 11'h000;
endfunction
task tx_drain;
   begin
      wr(R_CTRL, C_TX_EN | C_8BITS);
      wait_tx_idle(5000);
      wr(R_CTRL, C_8BITS);
   end
endtask
initial
   begin
      wait_reset_done(5);
      // transmit FIFO
      uart_setup(16, 8, 0, 0, 0, 0);
      for (p = 0; p < 2; p = p + 1)
        begin
           for (k = 0; k < TX_DEPTH; k = k + 1)
             wr(R_TXDATA, p ? 32'h00 : 32'hFF);
           chk(apb_uart_inst0.tx_level == TX_DEPTH, "transmit FIFO full");
           wr(R_ACTION, A_TX_FLUSH);
        end
      for (p = 0; p < 2; p = p + 1)
        begin
           for (k = 0; k < TX_DEPTH; k = k + 1)
             wr(R_TXDATA, 32'h00);
           tx_drain;
           wr(R_TXDATA, 32'h00);
           wr(R_TXDATA, p ? 32'h00 : 32'hFF);
           chk(apb_uart_inst0.u_tx_fifo.mem_q[TX_DEPTH*8-1 -: 8] == (p ? 8'h00 : 8'hFF), "last transmit word written");
           tx_drain;
           u_dev.clear_log;
        end
      // receive FIFO
      uart_setup(16, 8, 1, 0, 0, C_RX_EN);
      for (p = 0; p < 4; p = p + 1)
        begin
           wr(R_ACTION, A_RX_FLUSH);
           for (k = 0; k < RX_DEPTH; k = k + 1)
             send_kind(p);
           wait_rx_lvl(RX_DEPTH, 10000);
           rx_exp(entry_of(p));
           wr(R_ACTION, A_RX_FLUSH);
           for (k = 0; k < RX_DEPTH; k = k + 1)
             u_dev.send(8'h00);
           wait_rx_lvl(RX_DEPTH, 10000);
           for (k = 0; k < RX_DEPTH; k = k + 1)
             rx_exp(11'h000);
           u_dev.send(8'h00);
           send_kind(p);
           wait_rx_lvl(2, 1000);
           chk(apb_uart_inst0.u_rx_fifo.mem_q[RX_DEPTH*11-1 -: 11] == entry_of(p), "last receive word written");
           rx_exp(11'h000);
           rx_exp(entry_of(p));
        end
      wr(R_IRQ_PEND, 32'h1FF);
      stimulus_done = 1;
   end
