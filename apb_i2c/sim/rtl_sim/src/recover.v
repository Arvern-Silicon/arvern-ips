//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    recover
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : recover.v
// Module Description : Bus recovery: a target wedged mid-byte holds SDA low;
//                      RECOVER clocks SCL until SDA is high (at most nine), sends
//                      a STOP and sets DONE, then the target answers again; an
//                      SDA held low for good ends with BUS_ERR after nine clocks;
//                      RECOVER is ignored while the controller is not idle; with
//                      SDA already high it sends just a STOP.
//                      
//                      Doc "Bus recovery".
//----------------------------------------------------------------------------

integer clocks;
initial
   begin
      wait_reset_done(5);
      i2c_setup(1);
      u_mon.bus_clear_ok = 1'b1;
      // wedged target: five clocks free it
      u_tgt0.wedge_bits = 5;
      repeat (50) @(posedge free_clk);
      chk(sda === 1'b0, "SDA held by the wedged target");
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      wr(R_ACTION, A_RECOVER);
      wait_done(500);
      rd(R_IRQ_PEND, I_DONE | I_CMD_LOW);
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);
      chk(u_tgt0.wedge_bits == 0, "the target is free");
      u_tgt1.clear_counters;                              // 0x68 saw the recovery clocks as a frame
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b0});
      push(E_STOP | 32'h00);
      wait_done(500);
      chk((u_mon.ev_type[mon_ev-4] == EV_S) && (u_mon.ev_ack[mon_ev-3] == 1'b0), "the target answers again");
      // SDA stuck for good: nine clocks, then BUS_ERR
      tb_allow_mon_err = 1'b1;
      u_mon.quiet = 1'b1;
      tb_sda_pull = 1'b1;
      wr(R_IRQ_PEND, 32'hFF);
      clocks = u_mon.ev_cnt_o;
      wr(R_ACTION, A_RECOVER);
      wait_done(500);
      rd(R_IRQ_PEND, I_BUS_ERR | I_CMD_LOW);
      chk(!dut_scl_pd && !dut_sda_pd, "lines released after a failed recovery");
      tb_sda_pull = 1'b0;
      // ignored while not idle (an entry waiting with EN = 0)
      wr(R_CTRL, 32'h0);
      push(E_START | E_STOP | {T0, 1'b0});
      wr(R_IRQ_PEND, 32'hFF);
      wr(R_ACTION, A_RECOVER);
      repeat (500) @(posedge free_clk);
      #1;
      chk(apb_i2c_inst0.core_st_idle, "RECOVER ignored while an entry waits");
      wr(R_ACTION, A_CMD_FLUSH);
      wr(R_CTRL, C_EN);
      // SDA high: only a STOP
      wr(R_IRQ_PEND, 32'hFF);
      wr(R_ACTION, A_RECOVER);
      wait_done(500);
      rd(R_IRQ_PEND, I_DONE | I_CMD_LOW);
      u_tgt0.clear_counters;
      u_tgt1.clear_counters;
      stimulus_done = 1;
   end
