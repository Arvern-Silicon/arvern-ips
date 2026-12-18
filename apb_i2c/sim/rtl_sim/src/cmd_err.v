//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    cmd_err
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : cmd_err.v
// Module Description : Refused entries: entries without START on a free bus are
//                      dropped with CMD_ERR and no bus activity (a write, a read,
//                      one with STOP); the transaction after them runs.
//                      
//                      Doc "Entries" (refused entries).
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      i2c_setup(1);
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(32'h11);
      push(E_READ | 32'd3);
      push(E_STOP | 32'h22);
      wait_idle(100);
      chk(mon_ev == 0, "no bus activity");
      rd(R_IRQ_PEND, I_CMD_ERR | I_CMD_LOW);
      push(E_START | {T0, 1'b0});
      push(E_STOP | 32'h44);
      wait_done(500);
      exp_ev(1, EV_B, {T0, 1'b0}, 0);
      exp_ev(2, EV_B, 8'h44, 0);
      rd(R_IRQ_PEND, I_CMD_ERR | I_DONE | I_CMD_LOW);
      // START with READ: no address byte, refused
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | E_READ | E_STOP | 32'd0);
      wait_idle(100);
      chk(mon_ev == 0, "START + READ: no bus activity");
      rd(R_IRQ_PEND, I_CMD_ERR | I_CMD_LOW);
      // ... and while the bus is owned: refused, the transaction goes on
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | {T0, 1'b0});
      push(E_START | E_READ | 32'd0);
      push(32'h66);
      push(E_STOP | 32'h99);
      wait_done(500);
      rd(R_IRQ_PEND, I_CMD_ERR | I_DONE | I_CMD_LOW);
      chk(u_tgt0.mem[8'h66] == 8'h99, "the transaction continues after the refused entry");
      stimulus_done = 1;
   end
