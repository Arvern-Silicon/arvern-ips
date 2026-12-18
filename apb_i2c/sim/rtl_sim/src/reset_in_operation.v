//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    reset_in_operation
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : reset_in_operation.v
// Module Description : Reset in operation: a reset in the middle of a read
//                      releases both lines at once and restores every register;
//                      the target left driving SDA is freed by RECOVER and the
//                      bus works again.
//                      
//                      Doc "Ports", "Bus recovery".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      i2c_setup(1);
      tb_allow_tgt_err = 1'b1;
      tb_allow_mon_err = 1'b1;
      u_mon.quiet = 1'b1;
      u_tgt0.mem[8'h00] = 8'h00;
      u_tgt0.ptr = 8'h00;
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | 32'd7);
      wait (u_mon.ev_cnt_o == 2);
      repeat (40) @(posedge free_clk);
      cv_reset_busy = apb_i2c_inst0.core_busy;
      presetn = 1'b0;
      repeat (3) @(posedge free_clk); #1;
      chk(!dut_scl_pd && !dut_sda_pd, "lines released in reset");
      presetn = 1'b1;
      repeat (5) @(posedge free_clk); #1;
      rd(R_CTRL, 32'h0);
      rd(R_TIMING0, 32'hFFFF_FFFF);
      rd(R_IRQ_PEND, I_CMD_LOW);
      i2c_setup(1);
      u_mon.bus_clear_ok = 1'b1;
      wr(R_ACTION, A_RECOVER);
      wait_done(500);
      u_tgt0.clear_counters;
      u_mon.clear_errors;
      u_mon.quiet = 1'b0;
      tb_allow_tgt_err = 1'b0;
      tb_allow_mon_err = 1'b0;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b0});
      push(32'h77);
      push(E_STOP | 32'h99);
      wait_done(500);
      chk(u_tgt0.mem[8'h77] == 8'h99, "bus works after reset and recovery");
      stimulus_done = 1;
   end
