//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    fifo_walk
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : fifo_walk.v
// Module Description : FIFO walk: the command FIFO filled to its depth with
//                      entries of all ones, then of all zeros (EN = 0, so none runs),
//                      and the receive FIFO filled to its depth with 0xFF bytes,
//                      then 0x00 bytes, read from a target; every entry comes out
//                      as it went in and the levels follow. Refused entries (no
//                      START, bus free) then drain the command FIFO so the write
//                      pointer wraps: the last storage word is written with all
//                      ones, then all zeros.
//                      
//                      Doc "Register map".
//----------------------------------------------------------------------------

integer k, p;
task drain_refused;                               // EN = 1 on a free bus: every entry is refused
   begin
      wr(R_CTRL, C_EN);
      while (apb_i2c_inst0.cmd_level != 0) @(posedge free_clk);
      #1;
      wr(R_CTRL, 32'h0);
   end
endtask
initial
   begin
      wait_reset_done(5);
      for (p = 0; p < 2; p = p + 1)
        begin
           for (k = 0; k < CMD_DEPTH; k = k + 1)
             wr(R_CMD, p ? 32'h0000_0000 : 32'h0000_0FFF);
           rd(R_STATUS, 32'h0C00_0000 | CMD_DEPTH);
           chk(apb_i2c_inst0.e_head == (p ? 12'h000 : 12'hFFF), "command FIFO head");
           wr(R_ACTION, A_CMD_FLUSH);
        end
      // the head register takes the first word: wrap the write pointer to reach the last storage word
      for (p = 0; p < 2; p = p + 1)
        begin
           for (k = 0; k < CMD_DEPTH; k = k + 1)
             wr(R_CMD, 32'h0000_0000);
           drain_refused;
           wr(R_CMD, 32'h0000_0000);
           wr(R_CMD, p ? 32'h0000_0000 : 32'h0000_0FFF);
           chk(apb_i2c_inst0.u_cmd_fifo.mem_q[CMD_DEPTH*12-1 -: 12] == (p ? 12'h000 : 12'hFFF), "last storage word written");
           drain_refused;
        end
      wr(R_IRQ_PEND, 32'hFF);
      i2c_setup(2);
      for (p = 0; p < 2; p = p + 1)
        begin
           for (k = 0; k < 256; k = k + 1) u_tgt0.mem[k] = p ? 8'h00 : 8'hFF;
           u_tgt0.ptr = 8'h00;
           wr(R_IRQ_PEND, 32'hFF);
           push(E_START | {T0, 1'b1});
           push_read(RX_DEPTH);
           wait_done(RX_DEPTH * 40 + 200);
           rd(R_STATUS, 32'h4C00_0000 | (RX_DEPTH << 16));
           for (k = 0; k < RX_DEPTH; k = k + 1)
             rx_exp(p ? 8'h00 : 8'hFF);
        end
      stimulus_done = 1;
   end
