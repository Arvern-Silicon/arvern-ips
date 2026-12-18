//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    timeout
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : timeout.v
// Module Description : Timeouts: a target stretching beyond TIMEOUT, a stuck SCL
//                      and a START waiting on a busy bus each end with BUS_ERR,
//                      both lines released, the bus unowned and the command FIFO
//                      flushed; TIMEOUT = 0 waits for ever; the bus works again
//                      after each.
//                      
//                      Doc "Timeout".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      i2c_setup(1);
      tb_allow_tgt_err = 1'b1;
      tb_allow_mon_err = 1'b1;
      u_mon.quiet = 1'b1;
      wr(R_TIMEOUT, 32'd4);                               // 1024 cycles = 20.48 us
      // a target stretching 40 us after its acknowledge
      u_tgt0.stretch_ack_ns = 40000;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b0});
      push(32'h10);
      push(E_STOP | 32'h11);
      wait_done(200);
      rd(R_IRQ_PEND, I_BUS_ERR | I_CMD_LOW);
      stat_exp(S_IDLE);                                   // SCL still held by the target
      chk(!dut_scl_pd && !dut_sda_pd, "lines released");
      u_tgt0.stretch_ack_ns = 0;
      repeat (3000) @(posedge free_clk);
      // a stuck SCL during a byte
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T1, 1'b0});
      push(E_STOP | 32'h12);
      repeat (300) @(posedge free_clk);
      tb_scl_pull = 1'b1;
      wait_done(200);
      rd(R_IRQ_PEND, I_BUS_ERR | I_CMD_LOW);
      tb_scl_pull = 1'b0;
      // a START waiting for a busy bus
      tb_sda_pull = 1'b1;
      repeat (100) @(posedge free_clk);
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | E_STOP | {T0, 1'b0});
      wait_done(200);
      rd(R_IRQ_PEND, I_BUS_ERR | I_CMD_LOW);
      tb_sda_pull = 1'b0;
      // TIMEOUT = 0: a long stretch is waited for
      wr(R_TIMEOUT, 32'd0);
      u_tgt0.stretch_ack_ns = 60000;
      repeat (500) @(posedge free_clk);
      u_tgt0.clear_counters;
      u_tgt1.clear_counters;
      u_mon.clear_errors;
      tb_allow_tgt_err = 1'b0;
      tb_allow_mon_err = 1'b0;
      u_mon.quiet = 1'b0;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b0});
      push(32'h20);
      push(E_STOP | 32'h21);
      wait_done(1000);
      rd(R_IRQ_PEND, I_DONE | I_CMD_LOW);
      chk(u_tgt0.mem[8'h20] == 8'h21, "write completes after a long stretch");
      u_tgt0.stretch_ack_ns = 0;
      stimulus_done = 1;
   end
