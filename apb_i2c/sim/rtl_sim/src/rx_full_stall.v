//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    rx_full_stall
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : rx_full_stall.v
// Module Description : Receive stall: a 20-byte read with nothing popped fills the
//                      receive FIFO, then the controller holds SCL low (STATUS.
//                      STALL, OWNED, SCL low, BUSY low, no clock requested); each
//                      pop releases one more byte; a command stall (bus owned,
//                      FIFO empty) holds SCL low the same way until the next entry.
//                      
//                      Doc "Entries" (stalls), "Clock request".
//----------------------------------------------------------------------------

integer k;
initial
   begin
      wait_reset_done(5);
      i2c_setup(2);
      u_tgt0.ptr = 8'h00;
      push(E_START | {T0, 1'b1});
      push_read(RX_DEPTH + 4);
      wait_stall(RX_DEPTH * 40 + 200);
      chk(apb_i2c_inst0.rx_full, "receive FIFO full");
      chk(apb_i2c_inst0.core_stall & (scl === 1'b0), "SCL held low while the FIFO is full");
      chk(!pclk_en || (FREE_CLK != 0), "no clock requested while stalled");
      stat_exp(S_STALL | S_OWNED | (RX_DEPTH << 16));
      for (k = 0; k < RX_DEPTH + 4; k = k + 1)
        begin
           rx_wait_exp(k[7:0] ^ 8'hA5, 500);
           repeat (200) @(posedge free_clk);
        end
      wait_idle(500);
      // command stall
      u_mon.clear_log;
      push(E_START | {T0, 1'b0});
      push(32'h90);
      wait_stall(500);
      stat_exp(S_STALL | S_OWNED);
      chk(scl === 1'b0, "SCL held low while waiting for an entry");
      wr(R_CTRL, 32'h0);
      push(32'h91);
      repeat (500) @(posedge free_clk);
      #1;
      chk(apb_i2c_inst0.core_stall, "EN = 0 keeps the stall");
      wr(R_CTRL, C_EN);
      push(E_STOP | 32'h92);
      wait_idle(500);
      chk((u_tgt0.mem[8'h90] == 8'h91) && (u_tgt0.mem[8'h91] == 8'h92), "bytes after the stall");
      stimulus_done = 1;
   end
