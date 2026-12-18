//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    slow_counts
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : slow_counts.v
// Module Description : Long counts: a recovery at the reset timing (SCL_LOW and
//                      SCL_HIGH 0xFFFF, FILT 15) runs its clock and STOP to DONE;
//                      TIMEOUT 0xFFFF, then 2, then 1 on a START waiting for a
//                      busy bus: a TIMEOUT written during the wait restarts its
//                      count, each wait ends with BUS_ERR after its own limit.
//                      
//                      Doc "Timing counts", "Timeout".
//----------------------------------------------------------------------------

integer t0;
initial
   begin
      wait_reset_done(5);
      u_mon.bus_clear_ok = 1'b1;
      wr(R_TIMING1, {12'h000, 4'd15, 16'hFFFF});
      wr(R_CTRL, C_EN);
      wr(R_IRQ_PEND, 32'hFF);
      wr(R_ACTION, A_RECOVER);
      wait_done(12000);
      rd(R_IRQ_PEND, I_DONE | I_CMD_LOW);
      // timeouts on a busy bus
      wr(R_TIMING0, {16'd40, 16'd70});
      wr(R_TIMING1, {12'h000, 4'd3, 16'd15});
      tb_sda_pull = 1'b1;
      wr(R_TIMEOUT, 32'hFFFF);
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | E_STOP | {T0, 1'b0});
      repeat (600) @(posedge free_clk); #1;
      chk(!apb_i2c_inst0.irq_sticky[5], "no timeout yet with TIMEOUT 0xFFFF");
      t0 = free_cnt;
      wr(R_TIMEOUT, 32'd2);
      wait_done(100);
      chk((free_cnt - t0 >= 500) && (free_cnt - t0 <= 560), "a rewritten TIMEOUT restarts the wait: 512 cycles");
      rd(R_IRQ_PEND, I_BUS_ERR | I_CMD_LOW);
      wr(R_TIMEOUT, 32'd1);
      wr(R_IRQ_PEND, 32'hFF);
      t0 = free_cnt;
      push(E_START | E_STOP | {T0, 1'b0});
      wait_done(100);
      chk(free_cnt - t0 <= 300, "TIMEOUT 1: 256 cycles");
      rd(R_IRQ_PEND, I_BUS_ERR | I_CMD_LOW);
      tb_sda_pull = 1'b0;
      stimulus_done = 1;
   end
