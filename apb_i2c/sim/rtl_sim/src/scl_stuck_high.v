//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    scl_stuck_high
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : scl_stuck_high.v
// Module Description : SCL that cannot be pulled low (a pin not handed over to
//                      the controller): the wait for the own pull ends at
//                      TIMEOUT with BUS_ERR and both lines released; lowering
//                      TIMEOUT during a long wait (a target stretching, TIMEOUT 0
//                      before) ends that wait within the new limit.
//                      
//                      Doc "Timeout".
//----------------------------------------------------------------------------

integer n;
initial
   begin
      wait_reset_done(5);
      i2c_setup(1);
      tb_allow_mon_err = 1'b1;
      tb_allow_tgt_err = 1'b1;
      u_mon.quiet = 1'b1;
      wr(R_TIMEOUT, 32'd4);
      tb_scl_high = 1'b1;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | E_STOP | {T0, 1'b0});
      wait_done(200);
      rd(R_IRQ_PEND, I_BUS_ERR | I_CMD_LOW);
      chk(!dut_scl_pd && !dut_sda_pd, "lines released");
      tb_scl_high = 1'b0;
      // TIMEOUT lowered during a long stretch
      wr(R_TIMEOUT, 32'd0);
      u_tgt0.stretch_ack_ns = 400000;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | E_STOP | {T0, 1'b0});
      repeat (5000) @(posedge free_clk);                  // 100 us into the stretch
      #1;
      wr(R_TIMEOUT, 32'd2);
      n = 0;
      while (!apb_i2c_inst0.irq_sticky[5] && (n < 2000)) begin @(posedge free_clk); n = n + 1; end
      chk(n < 2000, "a lowered TIMEOUT ends the wait at once");
      u_tgt0.stretch_ack_ns = 0;
      stimulus_done = 1;
   end
