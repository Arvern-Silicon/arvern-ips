//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    random_stress
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : random_stress.v
// Module Description : Random stress: random formats and rates (fractional too),
//                      bursts of random bytes both ways at once, the transmit FIFO
//                      fed as it drains and the receive FIFO drained as it fills;
//                      everything arrives in order, unflagged, with no overrun.
//                      
//                      Doc "Frames".
//----------------------------------------------------------------------------

integer it, k, n, db, ti, ri;
reg [7:0] txq [0:63];
reg [7:0] rxq [0:63];
reg [7:0] m;
reg [19:0] bv;
initial
   begin
      wait_reset_done(5);
      for (it = 0; it < 12; it = it + 1)
        begin
           db = 5 + ($urandom % 4);
           bv = 20 + ($urandom % 120);
           uart_setup(bv, db, $urandom % 2, $urandom % 2, $urandom % 2, C_TX_EN | C_RX_EN);
           m = 8'hFF >> (8 - db);
           n = 4 + ($urandom % 28);
           for (k = 0; k < n; k = k + 1) begin txq[k] = $urandom; rxq[k] = $urandom; end
           u_dev.clear_log;
           fork
             begin                                   // device -> block
               for (k = 0; k < n; k = k + 1)
                 u_dev.send(rxq[k]);
             end
             begin                                   // one APB process: feed the transmit FIFO, drain the receive FIFO
               ti = 0;
               ri = 0;
               while ((ti < n) || (ri < n))
                 begin
                    if ((ti < n) && !apb_uart_inst0.tx_full)
                      begin
                         wr(R_TXDATA, txq[ti]);
                         ti = ti + 1;
                      end
                    else if ((ri < n) && apb_uart_inst0.rx_valid_h)
                      begin
                         rx_exp({3'b000, rxq[ri] & m});
                         ri = ri + 1;
                      end
                    else
                      begin
                         @(posedge free_clk);
                         #1;
                      end
                 end
             end
           join
           wait_tx_idle(5000);
           u_dev.wait_rx(n, 3000000.0);
           for (k = 0; k < n; k = k + 1)
             dev_exp(k, txq[k] & m);
           chk(!apb_uart_inst0.irq_sticky[3], "no overrun");
        end
      stimulus_done = 1;
   end
