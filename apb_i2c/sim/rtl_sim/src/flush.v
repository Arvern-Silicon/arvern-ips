//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    flush
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : flush.v
// Module Description : Flushes: CMD_FLUSH empties the command FIFO (EN = 0) and,
//                      during a transfer, the entry in progress completes but
//                      nothing after it is sent (the bus stays owned, stalled);
//                      RX_FLUSH empties the receive FIFO, including while a read
//                      continues into it.
//                      
//                      Doc "Actions".
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      for (k = 0; k < CMD_DEPTH; k = k + 1)
        push(E_START | E_STOP | {T0, 1'b0});
      wr(R_ACTION, A_CMD_FLUSH);
      rd(R_STATUS, 32'h4C00_0000);
      i2c_setup(0);
      u_mon.clear_log;
      push(E_START | {T0, 1'b0});
      push(32'hE0);
      push(32'hE1);
      wait (u_mon.ev_cnt_o == 1);
      wr(R_ACTION, A_CMD_FLUSH);
      repeat (8000) @(posedge free_clk); #1;
      exp_ev(1, EV_B, {T0, 1'b0}, 0);
      chk(mon_ev == 2, "nothing after the entry in progress");
      stat_exp(S_STALL | S_OWNED);
      push(E_STOP | 32'hE2);
      wait_done(1000);
      // RX_FLUSH while a read fills the FIFO
      i2c_setup(2);
      u_tgt0.ptr = 8'h00;
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | (RX_DEPTH - 1));
      wr(R_IRQ_PEND, 32'hFF);
      rx_wait_exp(8'h00 ^ 8'hA5, 500);
      wr(R_ACTION, A_RX_FLUSH);
      wait_done(RX_DEPTH * 40 + 200);
      chk(apb_i2c_inst0.rx_level < RX_DEPTH, "flushed bytes are gone");
      wr(R_ACTION, A_RX_FLUSH);
      rd(R_STATUS, 32'h4C00_0000);
      stimulus_done = 1;
   end
