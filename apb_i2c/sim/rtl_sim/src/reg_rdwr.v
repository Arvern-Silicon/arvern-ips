//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    reg_rdwr
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : reg_rdwr.v
// Module Description : Register access: each RW register stores exactly its
//                      documented bits, per byte lane; IRQ_EN_SET / IRQ_EN_CLR
//                      change single bits; write-only and read-only registers
//                      ignore writes; IRQ_PEND clears its sticky bits by W1C and
//                      ignores writes to the level bits.
//                      
//                      Doc "Register map".
//----------------------------------------------------------------------------

integer i;
reg [31:0] v;
initial
   begin
      wait_reset_done(5);
      for (i = 0; i < 4; i = i + 1)
        begin
           v = (i == 0) ? 32'hFFFF_FFFF : (i == 1) ? 32'h0 : (i == 2) ? 32'hA5A5_5A5A : 32'h5A5A_A5A5;
           wr(R_CTRL, v);     rd(R_CTRL,    v & 32'h0000_0201);
           wr(R_TIMING0, v);  rd(R_TIMING0, v);
           wr(R_TIMING1, v);  rd(R_TIMING1, v & 32'h000F_FFFF);
           wr(R_TIMEOUT, v);  rd(R_TIMEOUT, v & 32'h0000_FFFF);
           wr(R_THRESH, v);   rd(R_THRESH,  v & 32'h01FF_01FF);
           wr(R_IRQ_EN, v);   rd(R_IRQ_EN,  v & 32'h0000_00FF);
        end
      wr(R_CTRL, 32'h0);
      // byte lanes
      wr(R_TIMING0, 32'h0);
      apb_write(1, MACHINE, R_TIMING0 + 2, 32'hAB, SZ_B, OK);  rd(R_TIMING0, 32'h00AB_0000);
      apb_write(1, MACHINE, R_TIMING0 + 2, 32'hCDEF, SZ_H, OK); rd(R_TIMING0, 32'hCDEF_0000);
      apb_write(1, MACHINE, R_TIMING0, 32'h12, SZ_B, OK);      rd(R_TIMING0, 32'hCDEF_0012);
      wr(R_THRESH, 32'h0);
      apb_write(1, MACHINE, R_THRESH + 3, 32'h01, SZ_B, OK);   rd(R_THRESH, 32'h0100_0000);
      apb_write(1, MACHINE, R_THRESH + 1, 32'h01, SZ_B, OK);   rd(R_THRESH, 32'h0100_0100);
      // IRQ_EN aliases
      wr(R_IRQ_EN, 32'h0);
      wr(R_IRQ_EN_SET, 32'h81); rd(R_IRQ_EN, 32'h81);
      wr(R_IRQ_EN_SET, 32'h06); rd(R_IRQ_EN, 32'h87);
      wr(R_IRQ_EN_CLR, 32'h03); rd(R_IRQ_EN, 32'h84);
      wr(R_IRQ_EN, 32'h0);
      // read-only and write-only registers
      wr(R_INFO, 32'hFFFF_FFFF);   rd(R_INFO, INFO_VALUE);
      wr(R_STATUS, 32'hFFFF_FFFF); rd(R_STATUS, 32'h4C00_0000);
      wr(R_IRQ_PEND, 32'h03);      rd(R_IRQ_PEND, I_CMD_LOW);
      wr(R_RXDATA, 32'hFFFF_FFFF); rd(R_STATUS, 32'h4C00_0000);
      // sticky W1C: RX_UDF from an empty read, cleared per bit
      rd(R_RXDATA, 32'h0);
      rd(R_IRQ_PEND, I_CMD_LOW | I_RX_UDF);
      wr(R_IRQ_PEND, ~I_RX_UDF);   rd(R_IRQ_PEND, I_CMD_LOW | I_RX_UDF);
      wr(R_IRQ_PEND, I_RX_UDF);    rd(R_IRQ_PEND, I_CMD_LOW);
      wr(R_TIMING0, 32'hFFFF_FFFF);
      wr(R_TIMING1, 32'h0);
      wr(R_TIMEOUT, 32'h0);
      stimulus_done = 1;
   end
