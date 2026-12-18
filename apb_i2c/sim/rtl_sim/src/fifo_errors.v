//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    fifo_errors
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : fifo_errors.v
// Module Description : FIFO errors and limits: CMD_FULL at the depth with EN = 0,
//                      a whole-word write to a full FIFO drops the entry and sets
//                      CMD_OVF, a byte or halfword CMD write pushes nothing and
//                      sets no flag; reading an empty RXDATA returns 0 and sets
//                      RX_UDF; the levels in STATUS follow pushes and pops.
//                      
//                      Doc "Register map", "Entries" (refused entries).
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      for (k = 0; k < CMD_DEPTH; k = k + 1)
        begin
           wr(R_CMD, E_START | E_STOP | {T0, 1'b0});
           rd(R_STATUS, 32'h0C00_0000 | (k + 1));
        end
      rd(R_IRQ_PEND, (CMD_DEPTH == 0) ? I_CMD_LOW : 32'h0);
      wr(R_CMD, E_START | E_STOP | {T1, 1'b0});
      rd(R_IRQ_PEND, I_CMD_OVF);
      rd(R_STATUS, 32'h0C00_0000 | CMD_DEPTH);
      wr(R_IRQ_PEND, 32'hFF);
      apb_write(1, MACHINE, R_CMD, 32'h1FF, SZ_H, OK);
      apb_write(1, MACHINE, R_CMD + 1, 32'h01, SZ_B, OK);
      rd(R_IRQ_PEND, 32'h0);
      wr(R_ACTION, A_CMD_FLUSH);
      rd(R_STATUS, 32'h4C00_0000);
      apb_write(1, MACHINE, R_CMD, 32'h1A0, SZ_H, OK);
      rd(R_STATUS, 32'h4C00_0000);
      rd(R_RXDATA, 32'h0);
      rd(R_IRQ_PEND, I_CMD_LOW | I_RX_UDF);
      // the receive level follows pushes and pops
      wr(R_IRQ_PEND, 32'hFF);
      i2c_setup(2);
      push(E_START | {T0, 1'b1});
      push_read(RX_DEPTH);
      wait_done(RX_DEPTH * 40 + 200);
      rd(R_STATUS, 32'h4C00_0000 | (RX_DEPTH << 16));
      rd(R_RXDATA, {24'h0, apb_i2c_inst0.rx_head});
      rd(R_STATUS, 32'h4C00_0000 | ((RX_DEPTH - 1) << 16));
      wr(R_ACTION, A_RX_FLUSH);
      rd(R_STATUS, 32'h4C00_0000);
      stimulus_done = 1;
   end
