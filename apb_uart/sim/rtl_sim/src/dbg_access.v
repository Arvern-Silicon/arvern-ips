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
//                      DBG_PMASTER_MASK = 0 every read pops.
//                      
//                      Doc "Debugger accesses".
//----------------------------------------------------------------------------

initial
   begin
      wait_reset_done(5);
      uart_setup(50, 8, 0, 0, 0, C_RX_EN);
      u_dev.send(8'hA1);
      if (RX_DEPTH > 1) u_dev.send(8'hA2);
      u_dev.idle(1000.0);
      tb_pmaster = 4'h9;
      if (DBG_MASK[3])
        begin
           rd(R_RXDATA, 32'hA1);
           rd(R_RXDATA, 32'hA1);
           chk(apb_uart_inst0.rx_level == ((RX_DEPTH > 1) ? 2 : 1), "debugger read peeks");
           wr(R_CTRL, C_RX_EN | C_DBG_POP | 32'h0C);
           rd(R_RXDATA, 32'hA1);
           wr(R_CTRL, C_RX_EN | 32'h0C);
           tb_pmaster = 4'h1;
           if (RX_DEPTH > 1) rd(R_RXDATA, 32'hA2);
           tb_pmaster = 4'h9;
           wr(R_IRQ_PEND, 32'h1FF);
           rd(R_RXDATA, 32'h0);
           rd(R_IRQ_PEND, I_TX_LOW);
        end
      else
        begin
           rd(R_RXDATA, 32'hA1);
           if (RX_DEPTH > 1) rd(R_RXDATA, 32'hA2);
           chk(apb_uart_inst0.rx_level == 0, "no debugger term: reads pop");
        end
      tb_pmaster = 4'h1;
      stimulus_done = 1;
   end
