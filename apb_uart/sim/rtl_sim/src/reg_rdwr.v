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
//                      documented bits, per byte lane; IRQ_EN_SET / IRQ_EN_CLR change
//                      single bits (bit 8 on lane 1); read-only and write-only
//                      registers ignore writes; IRQ_PEND clears its sticky bits by
//                      W1C and ignores writes to the level bits.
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
           wr(R_CTRL, v & ~(C_TX_EN | C_RX_EN | C_BREAK));
           rd(R_CTRL, v & 32'h0000_0EFC);
           wr(R_BAUD, v);     rd(R_BAUD,   v & 32'h000F_FFFF);
           wr(R_RXTO, v);     rd(R_RXTO,   v & 32'h0000_00FF);
           wr(R_THRESH, v);   rd(R_THRESH, v & 32'h01FF_01FF);
           wr(R_IRQ_EN, v);   rd(R_IRQ_EN, v & 32'h0000_01FF);
        end
      wr(R_CTRL, 32'h0000_000C);
      wr(R_BAUD, 32'h0);
      apb_write(1, MACHINE, R_BAUD + 2, 32'h0A, SZ_B, OK);     rd(R_BAUD, 32'h000A_0000);
      apb_write(1, MACHINE, R_BAUD, 32'h1234, SZ_H, OK);       rd(R_BAUD, 32'h000A_1234);
      apb_write(1, MACHINE, R_CTRL + 1, 32'h04, SZ_B, OK);     rd(R_CTRL, 32'h0000_040C);
      wr(R_CTRL, 32'h0000_000C);
      wr(R_IRQ_EN, 32'h0);
      wr(R_IRQ_EN_SET, 32'h101); rd(R_IRQ_EN, 32'h101);
      wr(R_IRQ_EN_SET, 32'h006); rd(R_IRQ_EN, 32'h107);
      wr(R_IRQ_EN_CLR, 32'h103); rd(R_IRQ_EN, 32'h004);
      apb_write(1, MACHINE, R_IRQ_EN_SET + 1, 32'h01, SZ_B, OK); rd(R_IRQ_EN, 32'h104);
      wr(R_IRQ_EN, 32'h0);
      wr(R_INFO, 32'hFFFF_FFFF);   rd(R_INFO, INFO_VALUE);
      wr(R_STATUS, 32'hFFFF_FFFF); rd(R_STATUS, 32'h4A00_0000);
      wr(R_IRQ_PEND, 32'h03);      rd(R_IRQ_PEND, I_TX_LOW);
      wr(R_RXDATA, 32'hFFFF_FFFF); rd(R_STATUS, 32'h4A00_0000);
      rd(R_RXDATA, 32'h0);
      rd(R_IRQ_PEND, I_TX_LOW | I_RX_UDF);
      wr(R_IRQ_PEND, ~I_RX_UDF);   rd(R_IRQ_PEND, I_TX_LOW | I_RX_UDF);
      wr(R_IRQ_PEND, I_RX_UDF);    rd(R_IRQ_PEND, I_TX_LOW);
      wr(R_BAUD, 32'h10);
      stimulus_done = 1;
   end
