//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    enum_optional2
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : enum_optional2.v
// Module Description : Transaction errors in the optional steps 7 and 8,
//                      with a boot keyboard.
//                      - Step 8: the first SET_IDLE SETUP unanswered, the
//                        second answered by a sync and the bus held at K for
//                        3 ms, so the third error is the keep-alive of the
//                        next frame finding the bus busy: it ends step 8
//                        like any third error, RUN without a failure.
//                      - Step 7 ended by three unanswered SET_PROTOCOL
//                        status stages, then every SET_IDLE SETUP
//                        unanswered: step 8 ends on its own third error
//                        (three SETUPs), RUN without a failure.
//
// Doc "Enumeration", "Transactions" (Bus busy, Retry).
//----------------------------------------------------------------------------

integer    o2_n_idle = 0;             // SET_IDLE SETUPs the device accepted

always @(posedge dev.setup_tgl or negedge dev.setup_tgl)
  if ((dev.cs_rt == 8'h21) && (dev.cs_rq == 8'h0A)) o2_n_idle = o2_n_idle + 1;

// CMD.RESTART with the armed faults, expect RUN without a failure
task o2_case;
   input real ms;
   begin
      wr(R_IRQ_PEND, I_ALL);
      st_hist_clear;
      o2_n_idle = 0;
      wr(R_CMD, K_RESTART);
      wait_state_not(S_RUN, 5.0);
      wait_state(S_RUN, ms);
      chk(!st_seen(S_BACKOFF) && !st_seen(S_FAILED), "optional steps: no failure");
      status_chk(S_RUN, E_NONE, 4'd0);
      irq_chk(I_READY, I_READY | I_FAIL);
   end
endtask

initial
   begin
      wait_reset_done(5);
      // Requests left open by the faults are legally abandoned
      dev.chk_enable(dev.C_STATUS, 0);
      dev.chk_enable(dev.C_KEEPALIVE, 0);
      enumerate(dev.P_KBD, C_EN | C_BOOT | C_IDLE0, 600.0);
      wait_ms(5.0);

      // Step 8: timeout, then a K hold; the third error is a keep-alive
      dev.inject_fault(dev.F_SILENT, dev.T_SETUP, 0, 8'h0A, -1, dev.ST_SETUP, 0, 1, 0);
      dev.inject_fault(dev.F_HOLD_K, dev.T_SETUP, 0, 8'h0A, -1, dev.ST_SETUP, 1, 1, 3);
      o2_case(400.0);
      chk(dev.fr_hits[0] == 1, "first SET_IDLE SETUP unanswered");
      chk(dev.fr_hits[1] == 1, "second SET_IDLE SETUP answered by the K hold");
      chk(o2_n_idle == 0, "SET_IDLE never accepted");
      dev.clear_faults;
      wait_ms(5.0);

      // Step 7 ended by three errors, then step 8 by its own three
      dev.inject_fault(dev.F_SILENT, dev.T_IN, 0, 8'h0B, -1, dev.ST_STATUS, 0, 3, 0);
      dev.inject_fault(dev.F_SILENT, dev.T_SETUP, 0, 8'h0A, -1, dev.ST_SETUP, 0, -1, 0);
      o2_case(400.0);
      chk(dev.fr_hits[0] == 3, "three errors on SET_PROTOCOL");
      chk(dev.fr_hits[1] == 3, "three SET_IDLE SETUPs: the step's own three errors");
      dev.clear_faults;

      stimulus_done = 1;
   end
