//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    dbg_access
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : dbg_access.v
// Module Description : Debugger accesses: a debugger read of RXDATA (PMASTER bit
//                      3) peeks at the head without popping and without RX_UDF
//                      when empty; with DBG_POP it pops like a core read; with
//                      DBG_PMASTER_MASK = 0 every read pops; debugger writes act
//                      as core writes.
//                      
//                      Doc "Debugger accesses".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      i2c_setup(2);
      u_tgt0.ptr = 8'h10;
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | 32'd1);
      wait_done(500);
      tb_pmaster = 4'h9;
      if (DBG_MASK[3])
        begin
           rd(R_RXDATA, {24'h0, 8'h10 ^ 8'hA5});
           rd(R_RXDATA, {24'h0, 8'h10 ^ 8'hA5});
           chk(apb_i2c_inst0.rx_level == 2, "debugger read peeks");
           wr(R_CTRL, C_EN | C_DBG_POP);
           rd(R_RXDATA, {24'h0, 8'h10 ^ 8'hA5});
           chk(apb_i2c_inst0.rx_level == 1, "DBG_POP: debugger read pops");
           wr(R_CTRL, C_EN);
           tb_pmaster = 4'h1;
           rd(R_RXDATA, {24'h0, 8'h11 ^ 8'hA5});
           tb_pmaster = 4'h9;
           wr(R_IRQ_PEND, 32'hFF);
           rd(R_RXDATA, 32'h0);
           rd(R_IRQ_PEND, I_CMD_LOW);
        end
      else
        begin
           rd(R_RXDATA, {24'h0, 8'h10 ^ 8'hA5});
           chk(apb_i2c_inst0.rx_level == 1, "no debugger term: read pops");
           rd(R_RXDATA, {24'h0, 8'h11 ^ 8'hA5});
        end
      wr(R_THRESH, 32'h0004_0003);
      rd(R_THRESH, 32'h0004_0003);
      tb_pmaster = 4'h1;
      stimulus_done = 1;
   end
