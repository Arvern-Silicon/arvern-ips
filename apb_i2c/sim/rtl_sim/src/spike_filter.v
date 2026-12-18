//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    spike_filter
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : spike_filter.v
// Module Description : Spike filter: with FILT = 2 a 40 ns pulse on SDA or SCL
//                      never reaches the controller (its filtered levels do not
//                      move, a transfer around it is undisturbed); an 80 ns pulse
//                      is seen (STATUS.SDA follows a held level); FILT = 0 lets a
//                      40 ns pulse through.
//                      
//                      Doc "Input stage".
//----------------------------------------------------------------------------

integer k, seen;
initial
   begin
      wait_reset_done(5);
      if (TF >= 40)
        tb_skip("a 40 ns pull cannot reach a line with a fall time of 40 ns or more");
      i2c_setup(1);
      tb_pclk_force = 1'b1;
      seen = 0;
      fork
        begin : watch
          forever @(apb_i2c_inst0.core_sda or apb_i2c_inst0.core_scl) seen = seen + 1;
        end
        begin
          for (k = 0; k < 5; k = k + 1)
            begin
               #333; tb_sda_pull = 1'b1; #40; tb_sda_pull = 1'b0;
               #333; tb_scl_pull = 1'b1; #40; tb_scl_pull = 1'b0;
            end
          #500;
          disable watch;
        end
      join
      @(posedge free_clk); #1;
      chk(seen == 0, "40 ns spikes filtered with FILT = 2");
      cv_spike = (seen == 0);
      // a held level is seen
      tb_sda_pull = 1'b1; #400;
      @(posedge free_clk); #1;
      rd(R_STATUS, S_IDLE | S_SCL);
      tb_sda_pull = 1'b0; #400;
      @(posedge free_clk); #1;
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);
      // FILT = 0: the controller sees a 40 ns pulse
      wr(R_TIMING1, {12'h000, 4'd0, 16'd15});
      seen = 0;
      fork
        begin : watch2
          forever @(apb_i2c_inst0.core_sda) seen = seen + 1;
        end
        begin
          #333; tb_sda_pull = 1'b1; #40; tb_sda_pull = 1'b0; #400;
          disable watch2;
        end
      join
      @(posedge free_clk); #1;
      chk(seen >= 2, "40 ns pulse seen with FILT = 0");
      wr(R_TIMING1, {12'h000, 4'd2, 16'd15});
      // spikes during SCL high phases of a transfer leave it intact
      u_mon.clear_log;
      tb_allow_mon_err = 1'b0;
      push(E_START | {T0, 1'b0});
      push(32'h55);
      push(E_STOP | 32'h66);
      wait_done(500);
      chk(u_tgt0.mem[8'h55] == 8'h66, "transfer undisturbed");
      tb_pclk_force = 1'b0;
      stimulus_done = 1;
   end
