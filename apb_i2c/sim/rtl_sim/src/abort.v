//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    abort
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : abort.v
// Module Description : ABORT: while a START waits for a busy bus (cancelled, no
//                      activity); in the middle of a written byte (the byte and
//                      its acknowledge complete, then a STOP); during a command
//                      stall (a STOP at once); in the middle of a multi-byte read
//                      (the byte in progress is answered with NACK, then STOP);
//                      during a receive stall (one more byte, NACKed and dropped).
//                      Each flushes the command FIFO and sets DONE when a STOP is
//                      sent.
//                      
//                      Doc "Actions".
//----------------------------------------------------------------------------

integer n;
initial
   begin
      wait_reset_done(5);
      i2c_setup(0);
      // START waiting on a busy bus
      tb_sda_pull = 1'b1;
      repeat (20) @(posedge free_clk);
      u_mon.clear_log;
      push(E_START | E_STOP | {T0, 1'b0});
      repeat (200) @(posedge free_clk);
      wr(R_IRQ_PEND, 32'hFF);
      wr(R_ACTION, A_ABORT);
      repeat (20) @(posedge free_clk);
      tb_sda_pull = 1'b0;
      wait_idle(100);
      repeat (500) @(posedge free_clk);
      chk(dut_sda_pd == 1'b0 && dut_scl_pd == 1'b0, "nothing driven");
      rd(R_IRQ_PEND, I_CMD_LOW);
      u_mon.clear_log;
      // in the middle of a written byte
      push(E_START | {T0, 1'b0});
      push(32'hB0);
      push(32'hB1);
      push(E_STOP | 32'hB2);
      wait (u_mon.ev_cnt_o == 3);                          // S, address, pointer seen
      repeat (300) @(posedge free_clk);
      wr(R_ACTION, A_ABORT);
      wait_done(500);
      wait_idle(100);
      exp_ev(3, EV_B, 8'hB1, 0);
      exp_ev(4, EV_P, 0, 0);
      chk(mon_ev == 5, "no byte after the abort");
      // during a command stall
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b0});
      wait_stall(500);
      wr(R_ACTION, A_ABORT);
      wait_done(500);
      exp_ev(2, EV_P, 0, 0);
      // in the middle of a read
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      wr(R_ACTION, A_RX_FLUSH);
      u_tgt0.ptr = 8'h00;
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | 32'd5);
      wait (u_mon.ev_cnt_o == 3);
      repeat (300) @(posedge free_clk);
      wr(R_ACTION, A_ABORT);
      wait_done(500);
      exp_ev(3, EV_B, 8'h01 ^ 8'hA5, 1);
      exp_ev(4, EV_P, 0, 0);
      rx_exp(8'h00 ^ 8'hA5);
      rx_exp(8'h01 ^ 8'hA5);
      // during a receive stall
      i2c_setup(2);
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      u_tgt0.ptr = 8'h00;
      push(E_START | {T0, 1'b1});
      push_read(RX_DEPTH + 3);
      wait_stall(RX_DEPTH * 40 + 200);
      chk(apb_i2c_inst0.core_stall, "receive stall");
      wr(R_ACTION, A_ABORT);
      wait_done(500);
      if (RX_DEPTH + 4 <= 256)                             // within the monitor's log
        begin
           exp_ev(2 + RX_DEPTH, EV_B, RX_DEPTH[7:0] ^ 8'hA5, 1);
           exp_ev(3 + RX_DEPTH, EV_P, 0, 0);
        end
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA | (RX_DEPTH << 16));
      for (n = 0; n < RX_DEPTH; n = n + 1)
        rx_exp(u_tgt0.mem[n % 256]);
      stimulus_done = 1;
   end
