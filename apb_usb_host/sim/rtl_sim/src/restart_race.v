//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    restart_race
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : restart_race.v
// Module Description : CMD.RESTART taken in the very cycle the serial engine
//                      completes a poll transaction: the completion arrives
//                      after the port has left RUN and is dropped. RESET with
//                      ATTEMPT / ERR / STEP clear, then a normal enumeration
//                      back to RUN. The command strobe is forced for that one
//                      cycle (a register write cannot be placed on it).
//
// Doc "States", "Polling", "Register map".
//----------------------------------------------------------------------------

reg [31:0] rr_v;
reg        rr_arm = 1'b0;                  // force CMD.RESTART at the next completion
reg        rr_hit = 1'b0;                  // a completion seen with no transaction open

// The cycle the engine completes a transaction of the poll in progress
always @(negedge free_clk)
  if (rr_arm && (dut.u_sie.done_nxt === 1'b1) && (dut.u_seq.tph !== 2'd0) && (dut.u_seq.ka_busy === 1'b0))
    begin
       rr_arm = 1'b0;
       force dut.cmd_restart = 1'b1;
       @(negedge free_clk);
       release dut.cmd_restart;
    end

// Sampled mid-cycle: sie_done_i and tph are flop outputs of the same edge
always @(negedge free_clk)
  if ((dut.u_seq.sie_done_i === 1'b1) && (dut.u_seq.tph === 2'd0) && (dut.u_seq.ka_busy === 1'b0))
    rr_hit = 1'b1;

initial
   begin
      wait_reset_done(5);
      wr(R_CTRL, C_EN | (32'd1 << 8));        // POLL_MS 1
      wait_state(S_DETACHED, 1.0);
      wait_ms(2.0);

      dev.load_profile(dev.P_KBD);
      wr(R_IRQ_PEND, I_ALL);
      st_hist_clear;
      dev.attach(-1);
      wait_state(S_RUN, 600.0);
      chk(!rr_hit, "no completion outside a transaction during the enumeration");
      wait_ms(3.0);

      // RESTART in the completion cycle of the next poll
      wr(R_IRQ_PEND, I_ALL);
      st_hist_clear;
      rr_arm = 1'b1;
      wait_state(S_RESET, 5.0);
      chk(!rr_arm, "RESTART forced in a completion cycle");
      repeat (4) @(posedge free_clk);
      chk(rr_hit, "the completion arrives after the port left RUN");
      rdv(R_STATUS, rr_v);
      chk(f_attempt(rr_v) == 2'd0,   "RESTART clears ATTEMPT");
      chk(f_err(rr_v) == E_NONE && f_step(rr_v) == 4'd0, "RESTART clears ERR / STEP");
      chk(st_hist[0] == S_RESET,     "RESET is the first state after the RESTART");

      // A clean enumeration back to RUN
      wait_state(S_RUN, 600.0);
      chk(!st_seen(S_BACKOFF),       "no failure after the dropped completion");
      status_chk(S_RUN, E_NONE, 4'd0);
      irq_chk(I_READY, I_READY);
      wait_ms(3.0);
      chk(tb_state === S_RUN,        "polling resumes");

      stimulus_done = 1;
   end
