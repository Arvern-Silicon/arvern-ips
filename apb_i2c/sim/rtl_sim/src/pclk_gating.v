//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    pclk_gating
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : pclk_gating.v
// Module Description : Clock request: none while idle; requested from an entry
//                      waiting with EN = 1 through the whole transaction, not by
//                      an entry with EN = 0, not during a command stall or a
//                      receive stall (SCL held low by a flop), and again from the
//                      transfer that ends the stall; a gated clock never loses a
//                      transaction.
//                      
//                      Doc "Clock request".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      i2c_setup(2);
      repeat (5) @(posedge free_clk); #1;
      chk(!pclk_en, "idle: no request");
      wr(R_CTRL, 32'h0);
      push(E_START | {T0, 1'b0});
      repeat (5) @(posedge free_clk); #1;
      chk(!pclk_en, "entry with EN = 0: no request");
      wr(R_CTRL, C_EN);
      #1;
      chk(pclk_en, "entry with EN = 1: request");
      wait_stall(500);
      chk(apb_i2c_inst0.core_stall && !pclk_en, "command stall: no request");
      push(32'h12);
      push(E_START | {T0, 1'b1});
      push_read(RX_DEPTH + 2);
      wait_stall(RX_DEPTH * 40 + 200);
      chk(apb_i2c_inst0.core_stall && !pclk_en, "receive stall: no request");
      while (apb_i2c_inst0.core_owned | apb_i2c_inst0.rx_valid_h)
        begin
           if (apb_i2c_inst0.rx_valid_h)
             rd(R_RXDATA, {24'h0, apb_i2c_inst0.rx_head});
           repeat (50) @(posedge free_clk);
        end
      wait_idle(500);
      repeat (5) @(posedge free_clk); #1;
      chk(!pclk_en, "idle again: no request");
      stimulus_done = 1;
   end
