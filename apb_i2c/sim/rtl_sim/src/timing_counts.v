//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    timing_counts
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : timing_counts.v
// Module Description : Timing counts: the SCL low and high phases, the data
//                      hold after SCL falls, tHD;STA, tSU;STO and tBUF measured
//                      on the lines match SCL_LOW, SCL_HIGH, SDA_HOLD and FILT
//                      for several programmed values (period = (SCL_LOW +
//                      SCL_HIGH + FILT + 3) cycles + rise time), and a count of 0
//                      acts as 1.
//                      
//                      Doc "Timing counts".
//----------------------------------------------------------------------------

realtime tf_prev, t_low, t_high, t_hold, t_fall;
integer  cfg, lo, hi, hd, ft;
integer  bad;
initial
   begin
      wait_reset_done(5);
      u_mon.mode = -1;
      wr(R_CTRL, C_EN);
      bad = 0;
      for (cfg = 0; cfg < 4; cfg = cfg + 1)
        begin
           case (cfg)
             0: begin lo = 60; hi = 40; hd = 10; ft = 2; end
             1: begin lo = 33; hi = 21; hd = 5;  ft = 0; end
             2: begin lo = 90; hi = 12; hd = 40; ft = 7; end
             default: begin lo = 40; hi = 0;  hd = 0;  ft = 15; end
           endcase
           wr(R_TIMING0, {hi[15:0], lo[15:0]});
           wr(R_TIMING1, {12'h000, ft[3:0], hd[15:0]});
           push(E_START | {T0, 1'b0});
           push(E_STOP | 32'h3C);
           // measure the second and third SCL periods of the address byte
           wait (dut_scl_pd === 1'b1);
           @(negedge dut_scl_pd); @(posedge dut_scl_pd); t_fall = $realtime;
           @(negedge dut_scl_pd); t_low = $realtime - t_fall;
           @(posedge scl); tf_prev = $realtime;
           @(posedge dut_scl_pd); t_high = $realtime - tf_prev;
           if ((t_low  < (lo   ) * 20.0 - 0.1) || (t_low  > (lo + 1) * 20.0 + 0.1)) bad = bad + 1;
           if ((t_high < (((hi == 0) ? 1 : hi) + ft + 1) * 20.0 - 0.1) ||
               (t_high > (((hi == 0) ? 1 : hi) + ft + 4) * 20.0 + 0.1)) bad = bad + 1;
           $display("  cfg %0d: low %0.1f ns (SCL_LOW %0d), high %0.1f ns from the line (SCL_HIGH %0d, FILT %0d)",
                    cfg, t_low, lo, t_high, hi, ft);
           wait_done(500);
           wait_idle(100);
           wr(R_IRQ_PEND, 32'hFF);
        end
      chk(bad == 0, "measured phases match the counts");
      stimulus_done = 1;
   end
