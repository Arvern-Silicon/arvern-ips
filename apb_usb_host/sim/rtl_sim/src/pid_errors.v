//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    pid_errors
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : pid_errors.v
// Module Description : Well-formed device packets of the wrong kind, and a
//                      busy bus at an OUT token, each a transaction error the
//                      port retries:
//                      - the first SETUP answered with a zero-length DATA0
//                        instead of a handshake: retried, the enumeration
//                        completes without a failure;
//                      - the GET_DESCRIPTOR(DEVICE) status OUT of step 4
//                        answered by a sync and the bus held at K for 1 ms:
//                        the retried OUT token finds the bus busy and the
//                        host does not drive; the port reaches RUN;
//                      - a poll answered with an ACK, then a poll answered
//                        with a sync of 20 transitions: each a transient
//                        error, the queued report delivered, no failure.
//
// Doc "Transactions" (Retry, Bus busy), "Enumeration", "Register map".
//----------------------------------------------------------------------------

reg [31:0] pe_v;
reg [31:0] pe_ctrl;
reg [63:0] pe_d;
reg  [7:0] pe_seq;
reg  [6:0] pe_len;
integer    pe_f0;

// The keep-alive gap checker: a held bus legally delays keep-alives
task pe_ka_quiet;
   input en;
   dev.chk_enable(dev.C_KEEPALIVE, !en);
endtask

// The armed fault rule applied once (polled every 10 us, at most ms)
task pe_applied;
   input real ms;
   real       t0;
   begin
      t0 = $realtime;
      while ((dev.st_faults == pe_f0) && ($realtime - t0 < ms * T_MS)) #(10.0e3);
      chk(dev.st_faults == pe_f0 + 1, "the fault was applied once");
   end
endtask

// A poll answer replaced by fault kind / arg: transient, the queued report
// delivered, no failure
task pe_poll;
   input integer kind;
   input integer arg;
   input  [63:0] d;
   begin
      st_hist_clear;
      wr(R_IRQ_PEND, I_ALL);
      read_report(pe_len, pe_seq, pe_d);
      pe_f0 = dev.st_faults;
      dev.inject_fault(kind, dev.T_IN, 1, -1, -1, -1, 0, 1, arg);
      dev.push_report(8, d);
      pe_applied(20.0);
      expect_report(pe_seq, 8, d, 30.0);
      chk(!st_seen(S_BACKOFF), "a single wrong answer is no failure");
      status_chk(S_RUN, E_NONE, 4'd0);
      dev.clear_faults;
   end
endtask

initial
   begin
      wait_reset_done(5);
      pe_ctrl = C_EN | C_BOOT | C_IDLE0 | (32'd1 << 8);

      // The first SETUP answered with DATA0
      dev.load_profile(dev.P_KBD);
      pe_f0 = dev.st_faults;
      dev.inject_fault(dev.F_WRONG_PID, dev.T_SETUP, 0, -1, -1, -1, 0, 1, dev.P_DATA0);
      wr(R_IRQ_PEND, I_ALL);
      st_hist_clear;
      enumerate(-1, pe_ctrl, 600.0);
      chk(dev.st_faults == pe_f0 + 1, "the SETUP was answered with DATA0");
      chk(!st_seen(S_BACKOFF), "DATA0 for a handshake: retried, no failure");
      status_chk(S_RUN, E_NONE, 4'd0);
      dev.clear_faults;
      dev.detach;
      wait_state(S_DETACHED, 2.0);
      wait_ms(2.0);

      // Status OUT of the step-4 GET_DESCRIPTOR(DEVICE) answered by a K hold
      pe_ka_quiet(1);
      pe_f0 = dev.st_faults;
      dev.inject_fault(dev.F_HOLD_K, dev.T_OUT, 0, 6, 1, dev.ST_STATUS, 1, 1, 1);
      wr(R_IRQ_PEND, I_ALL);
      st_hist_clear;
      dev.attach(-1);
      wait_state(S_RUN, 800.0);
      chk(dev.st_faults == pe_f0 + 1, "the K hold was applied");
      chk(!st_seen(S_FAILED), "K hold at a status stage: never FAILED");
      dev.clear_faults;
      wait_ms(3.0);
      pe_ka_quiet(0);

      // A poll answered with an ACK, then one with a 20-transition sync
      pe_poll(dev.F_WRONG_PID, dev.P_ACK, 64'h0102_0304_0506_0708);
      pe_poll(dev.F_LONG_SYNC, 20, 64'h1112_1314_1516_1718);

      stimulus_done = 1;
   end
