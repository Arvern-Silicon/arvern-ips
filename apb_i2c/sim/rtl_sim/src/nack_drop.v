//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    nack_drop
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : nack_drop.v
// Module Description : Not-acknowledge: an absent address (0x33) and target
//                      0x50 refusing its address, each NACKed address ends with
//                      a STOP, NACK and DONE set, and the rest of the transaction
//                      is dropped while the next one runs; a data byte NACKed by
//                      the target (nack_byte) drops the following entries; a drop
//                      waiting for its STOP entry across an empty FIFO (STATUS.
//                      DROP) ends on the STOP entry, or on CMD_FLUSH.
//                      
//                      Doc "Not-acknowledge".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      i2c_setup(2);

      // absent address, then a transaction that must run
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {7'h33, 1'b0});
      push(32'h01);
      push(E_STOP | 32'h02);
      push(E_START | {T0, 1'b0});
      push(E_STOP | 32'h05);
      wait_idle(500);
      exp_ev(0, EV_S, 0, 0);
      exp_ev(1, EV_B, {7'h33, 1'b0}, 1);
      exp_ev(2, EV_P, 0, 0);
      exp_ev(3, EV_S, 0, 0);
      exp_ev(4, EV_B, {T0, 1'b0}, 0);
      exp_ev(5, EV_B, 8'h05, 0);
      exp_ev(6, EV_P, 0, 0);
      chk(mon_ev == 7, "dropped entries never reach the bus");
      rd(R_IRQ_PEND, I_DONE | I_NACK | I_CMD_LOW);
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);

      // the target refuses its own address
      u_tgt0.nack_addr = 1'b1;
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | 32'd3);
      wait_idle(500);
      exp_ev(1, EV_B, {T0, 1'b1}, 1);
      exp_ev(2, EV_P, 0, 0);
      chk(mon_ev == 3, "read dropped after the address NACK");
      rd(R_IRQ_PEND, I_DONE | I_NACK | I_CMD_LOW);
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);
      u_tgt0.nack_addr = 1'b0;

      // a data byte NACKed: the next entries up to the STOP are dropped
      u_tgt0.nack_byte = 2;
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b0});
      push(32'h60);
      push(32'hA1);
      push(32'hA2);
      push(E_STOP | 32'hA3);
      push(E_START | E_STOP | {T1, 1'b0});
      wait_idle(500);
      exp_ev(2, EV_B, 8'h60, 0);
      exp_ev(3, EV_B, 8'hA1, 1);
      exp_ev(4, EV_P, 0, 0);
      exp_ev(5, EV_S, 0, 0);
      exp_ev(6, EV_B, {T1, 1'b0}, 0);
      exp_ev(7, EV_P, 0, 0);
      chk(mon_ev == 8, "data NACK drops the rest");
      u_tgt0.nack_byte = 0;

      // the drop waits for its STOP entry across an empty FIFO
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {7'h33, 1'b0});
      push(32'h01);
      wait_idle(500);
      rd(R_STATUS, S_IDLE | S_DROP | S_SCL | S_SDA);
      u_mon.clear_log;
      push(32'h02);
      push(E_STOP | 32'h03);
      wait_idle(100);
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);
      chk(mon_ev == 0, "late entries of the dropped transaction stay off the bus");

      // ... or on CMD_FLUSH
      push(E_START | {7'h33, 1'b0});
      push(32'h01);
      wait_idle(500);
      rd(R_STATUS, S_IDLE | S_DROP | S_SCL | S_SDA);
      wr(R_ACTION, A_CMD_FLUSH);
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);
      u_mon.clear_log;
      push(E_START | E_STOP | {T0, 1'b0});
      wait_idle(100);
      exp_ev(1, EV_B, {T0, 1'b0}, 0);
      stimulus_done = 1;
   end
