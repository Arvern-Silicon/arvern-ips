//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    abort_corner
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : abort_corner.v
// Module Description : ABORT corners: an abort during an address byte that is
//                      then NACKed leaves no drop behind (the next transaction
//                      runs); an abort while a target is transmitting (during the
//                      ACK of a byte that is not the last, between two read
//                      entries, after address+R before the read entry) first
//                      reads one more byte answered with NACK, so the STOP
//                      reaches the bus; an abort right after a START sends the
//                      entry's byte before the STOP (no void message), and one
//                      during the set-up of a repeated START turns it into a STOP.
//                      
//                      Doc "Actions".
//----------------------------------------------------------------------------

integer k;
task abort_done;                 // the abort ends with DONE, no BUS_ERR, a STOP last on the bus
   input [80*8-1:0] what;
   begin
      wait_done(500);
      chk(apb_i2c_inst0.irq_sticky[0] && !apb_i2c_inst0.irq_sticky[5], what);
      chk((mon_ev > 0) && (u_mon.ev_type[mon_ev-1] == EV_P), "the abort ends with a STOP on the bus");
      wait_idle(100);
      wr(R_ACTION, A_RX_FLUSH);
      wr(R_IRQ_PEND, 32'hFF);
   end
endtask
initial
   begin
      wait_reset_done(5);
      i2c_setup(1);
      wr(R_TIMEOUT, 32'd8);
      for (k = 0; k < 256; k = k + 1) u_tgt0.mem[k] = 8'h00;   // a transmitting target holds SDA low
      wr(R_IRQ_PEND, 32'hFF);
      // abort during an address byte that gets NACKed: no drop left
      push(E_START | {7'h33, 1'b0});
      wait (mon_ev == 1);
      repeat (100) @(posedge free_clk); #1;
      wr(R_ACTION, A_ABORT);
      wait_done(500);
      wait_idle(100);
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | E_STOP | {T0, 1'b0});
      wait_done(500);
      chk(mon_ev == 3, "the next transaction runs after abort + NACK");
      // abort during the ACK of a read byte that is not the last
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | 32'd3);
      wait ((apb_i2c_inst0.u_core.kind == 3'd3) && (apb_i2c_inst0.u_core.st == 3'd5));
      #1;
      wr(R_ACTION, A_ABORT);
      abort_done("abort during an ACK: DONE, no bus error");
      // abort between two read entries
      u_mon.clear_log;
      push(E_START | {T0, 1'b1});
      push(E_READ | 32'd0);
      wait_stall(500);
      wr(R_ACTION, A_ABORT);
      abort_done("abort between read entries: DONE, no bus error");
      // abort after address+R, before the read entry
      u_mon.clear_log;
      push(E_START | {T0, 1'b1});
      wait_stall(500);
      wr(R_ACTION, A_ABORT);
      abort_done("abort after address+R: DONE, no bus error");
      // abort while SCL is released and held low by a stretching target
      u_mon.clear_log;
      u_tgt0.stretch_bit_ns = 4000;
      push(E_START | {T0, 1'b0});
      push(32'h22);
      wait ((apb_i2c_inst0.u_core.st == 3'd4) && (apb_i2c_inst0.u_core.kind == 3'd0) && (mon_ev >= 2));
      #1;
      wr(R_ACTION, A_ABORT);
      abort_done("abort while SCL is stretched");
      u_tgt0.stretch_bit_ns = 0;
      // abort right after a START: the address byte goes out first
      u_mon.clear_log;
      push(E_START | {T0, 1'b0});
      wait (apb_i2c_inst0.u_core.st == 3'd2);
      #1;
      wr(R_ACTION, A_ABORT);
      abort_done("abort after a START");
      exp_ev(0, EV_S, 0, 0);
      exp_ev(1, EV_B, {T0, 1'b0}, 0);
      exp_ev(2, EV_P, 0, 0);
      // abort during the set-up of a repeated START: a STOP instead
      u_mon.clear_log;
      push(E_START | {T0, 1'b0});
      push(32'h10);
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | 32'd0);
      wait ((apb_i2c_inst0.u_core.kind == 3'd4) && (apb_i2c_inst0.u_core.st == 3'd3));
      #1;
      wr(R_ACTION, A_ABORT);
      abort_done("abort during a repeated START set-up");
      exp_ev(2, EV_B, 8'h10, 0);
      exp_ev(3, EV_P, 0, 0);
      chk(mon_ev == 4, "no repeated START after the abort");
      stimulus_done = 1;
   end
