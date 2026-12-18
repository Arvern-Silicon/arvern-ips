//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    probe_scan
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : probe_scan.v
// Module Description : Address scan: a one-entry probe (START, address, STOP) of
//                      every address 0x08-0x77 finds targets 0x50 and 0x68 only,
//                      each probe ending with DONE and NACK set for the absent
//                      ones; a read probe of a present target is acknowledged
//                      and released by the STOP.
//                      
//                      Doc "Entries", "Not-acknowledge".
//----------------------------------------------------------------------------

integer a, found;
reg [31:0] p;
initial
   begin
      wait_reset_done(5);
      i2c_setup(2);
      found = 0;
      for (a = 8; a < 8'h78; a = a + 1)
        begin
           wr(R_IRQ_PEND, 32'hFF);
           push(E_START | E_STOP | {a[6:0], 1'b0});
           wait_done(200);
           rdv(R_IRQ_PEND, p);
           if ((p & I_NACK) == 0)
             begin
                found = found + 1;
                chk((a == T0) || (a == T1), "only the two targets answer");
             end
        end
      chk(found == 2, "two targets found");
      // a read probe: the target's byte is read, answered with NACK and dropped
      u_mon.clear_log;
      wr(R_IRQ_PEND, 32'hFF);
      push(E_START | E_STOP | {T0, 1'b1});
      wait_done(200);
      rd(R_IRQ_PEND, I_DONE | I_CMD_LOW);
      exp_ev(1, EV_B, {T0, 1'b1}, 0);
      chk((mon_ev == 4) && (u_mon.ev_ack[2] == 1'b1) && (u_mon.ev_type[3] == EV_P), "one byte NACKed, then STOP");
      chk(apb_i2c_inst0.rx_level == 0, "the released byte is dropped");
      rd(R_STATUS, S_IDLE | S_SCL | S_SDA);
      stimulus_done = 1;
   end
