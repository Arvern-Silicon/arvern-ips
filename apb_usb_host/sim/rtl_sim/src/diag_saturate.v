//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    diag_saturate
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : diag_saturate.v
// Module Description : Every diagnostic counter (DIAG_EN=1) at the top of its
//                      range. The six counters are preloaded one below their
//                      maximum (the 8-bit DIAG0 fields to 254, the 16-bit
//                      DIAG1 fields to 65534: tens of thousands of real
//                      events would take hours of simulated time), then two
//                      real events of each kind: response timeouts, PID-check
//                      errors, wrong PIDs (other errors), wrong-toggle
//                      packets, and two CMD.RESTART enumerations whose
//                      SET_PROTOCOL is STALLed (one STALL and two bus resets
//                      each). Every field ends at its maximum, the second
//                      event leaving it there; a DIAG0 write clears DIAG0
//                      and DIAG1.
//
// Doc "Register map" (DIAG0, DIAG1).
//----------------------------------------------------------------------------

reg        ds_load = 1'b0;            // preload request
reg [31:0] ds_ctrl;
reg  [7:0] ds_seq;
reg  [6:0] ds_len;
reg [63:0] ds_dat;
integer    ds_f0;
integer    ds_k;

generate
   if (DIAG_EN != 0) begin : g_ds
      always @(posedge ds_load)
        begin
           @(negedge free_clk);
           force dut.g_diag.g_d0[0].u_cnt.q_o = 8'hFE;
           force dut.g_diag.g_d0[1].u_cnt.q_o = 8'hFE;
           force dut.g_diag.g_d0[2].u_cnt.q_o = 8'hFE;
           force dut.g_diag.g_d0[3].u_cnt.q_o = 8'hFE;
           force dut.g_diag.g_d1[0].u_cnt.q_o = 16'hFFFE;
           force dut.g_diag.g_d1[1].u_cnt.q_o = 16'hFFFE;
           @(negedge free_clk);
           release dut.g_diag.g_d0[0].u_cnt.q_o;
           release dut.g_diag.g_d0[1].u_cnt.q_o;
           release dut.g_diag.g_d0[2].u_cnt.q_o;
           release dut.g_diag.g_d0[3].u_cnt.q_o;
           release dut.g_diag.g_d1[0].u_cnt.q_o;
           release dut.g_diag.g_d1[1].u_cnt.q_o;
           ds_load = 1'b0;
        end
   end
endgenerate

// One fault of kind on the polled endpoint, applied once, then 5 ms
task ds_fault;
   input integer kind;
   input integer arg;
   real          t0;
   begin
      dev.clear_faults;
      ds_f0 = dev.st_faults;
      dev.inject_fault(kind, dev.T_IN, 1, -1, -1, -1, 0, 1, arg);
      t0 = $realtime;
      while ((dev.st_faults == ds_f0) && ($realtime - t0 < 50.0 * T_MS)) #(10.0e3);
      chk(dev.st_faults == ds_f0 + 1, "the fault was applied once");
      wait_ms(5.0);
   end
endtask

// A queued report sent with the wrong toggle once, then delivered once
task ds_dup;
   input [63:0] d;
   begin
      read_report(ds_len, ds_seq, ds_dat);
      dev.push_report(8, d);
      ds_fault(dev.F_TOGGLE, 0);
      expect_report(ds_seq, 8, d, 50.0);
   end
endtask

// CMD.RESTART, the device STALLing SET_PROTOCOL in its status stage
task ds_restart;
   begin
      dev.clear_faults;
      dev.inject_fault(dev.F_STALL, dev.T_IN, 0, 11, -1, dev.ST_STATUS, 0, 1, 0);
      // between two polls: the bus reset is driven whatever the line state
      wait (dev.drv_en === 1'b1);
      wait (dev.drv_en === 1'b0);
      #(20.0e3);
      wr(R_CMD, K_RESTART);
      wait_state_not(S_RUN, 5.0);
      wait_state(S_RUN, 600.0);
      chk(dev.fr_hits[0] == 1, "SET_PROTOCOL stalled once");
      dev.clear_faults;
      wait_ms(5.0);
   end
endtask

initial
   begin
      wait_reset_done(5);
      if (DIAG_EN == 0) tb_skip("DIAG_EN = 0: no diagnostic counters");

      ds_ctrl = C_EN | C_BOOT | (32'd1 << 8);
      enumerate(dev.P_KBD, ds_ctrl, 600.0);
      wait_ms(5.0);

      ds_load = 1'b1;
      wait (ds_load === 1'b0);
      rd(R_DIAG0, 32'hFEFE_FEFE);
      rd(R_DIAG1, 32'hFFFE_FFFE);

      for (ds_k = 0; ds_k < 2; ds_k = ds_k + 1)
        begin
           ds_fault(dev.F_SILENT, 0);
           ds_fault(dev.F_PID, 0);
           ds_fault(dev.F_WRONG_PID, dev.P_ACK);
           ds_dup(64'h0000_2100_0000_0001 + ds_k);
        end
      rd(R_DIAG0, 32'hFEFF_FFFF);
      rd(R_DIAG1, 32'hFFFF_FFFE);

      ds_restart;
      ds_restart;
      rd(R_DIAG0, 32'hFFFF_FFFF);
      rd(R_DIAG1, 32'hFFFF_FFFF);

      wr(R_DIAG0, 32'h0);
      rd(R_DIAG0, 32'h0);
      rd(R_DIAG1, 32'h0);

      stimulus_done = 1;
   end
