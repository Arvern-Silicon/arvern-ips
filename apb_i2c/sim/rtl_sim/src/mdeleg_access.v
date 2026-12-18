//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    mdeleg_access
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : mdeleg_access.v
// Module Description : Access protection: for every MDELEG setting, accesses in
//                      each mode are admitted or refused (PSLVERR with RESP, a
//                      silent drop without) as the gates say; MDELEG itself is
//                      Machine-only and stores Machine for the reserved code;
//                      refused CMD writes push nothing, refused RXDATA reads pop
//                      nothing, refused ACTION writes act on nothing.
//                      
//                      Doc "Access protection".
//----------------------------------------------------------------------------

reg  [1:0] modes [0:3];
integer    wp, rp, rs, mi;
initial
   begin
      wait_reset_done(5);
      modes[0] = MACHINE; modes[1] = SUPERVISOR; modes[2] = USER; modes[3] = USER_S;
      for (rs = 0; rs < 2; rs = rs + 1)
        for (wp = 0; wp < 4; wp = wp + 1)
          for (rp = 0; rp < 4; rp = rp + 1)
            begin
               apb_write(1, MACHINE, R_MDELEG, {23'h0, rs[0], 4'h0, rp[1:0], wp[1:0]}, SZ_W, OK);
               for (mi = 0; mi < 4; mi = mi + 1)
                 begin
                    apb_write(1, modes[mi], R_THRESH, 32'h0003_0005, SZ_W, exp_resp_of(1'b1, modes[mi], R_THRESH));
                    apb_read(1, modes[mi], R_THRESH, (admitted(1'b0, modes[mi], R_THRESH) && admitted(1'b1, modes[mi], R_THRESH)) ? 32'h0003_0005 : 32'h0,
                             SZ_W, admitted(1'b1, modes[mi], R_THRESH) || !admitted(1'b0, modes[mi], R_THRESH),
                             exp_resp_of(1'b0, modes[mi], R_THRESH));
                    apb_write(1, MACHINE, R_THRESH, 32'h0, SZ_W, OK);
                 end
            end
      apb_write(1, MACHINE, R_MDELEG, 32'h0000_010F, SZ_W, OK);
      rd(R_MDELEG, 32'h0000_010F);
      apb_write(1, MACHINE, R_MDELEG, 32'h0000_000A, SZ_W, OK);
      rd(R_MDELEG, 32'h0000_000F);
      apb_write(1, MACHINE, R_MDELEG + 1, 32'h01, SZ_B, OK);
      rd(R_MDELEG, 32'h0000_010F);
      apb_write(1, SUPERVISOR, R_MDELEG, 32'h0, SZ_W, ERROR);
      apb_write(1, USER, R_MDELEG, 32'h0, SZ_W, ERROR);
      apb_read(1, SUPERVISOR, R_MDELEG, 32'h0, SZ_W, 1'b1, ERROR);
      rd(R_MDELEG, 32'h0000_010F);
      // refused data-register accesses have no side effect
      apb_write(1, USER, R_CMD, E_START | E_STOP | {T0, 1'b0}, SZ_W, ERROR);
      chk(apb_i2c_inst0.cmd_level == 0, "refused CMD write pushes nothing");
      apb_write(1, USER, R_ACTION, A_RECOVER, SZ_W, ERROR);
      repeat (20) @(posedge free_clk); #1;
      chk(apb_i2c_inst0.core_st_idle && !dut_scl_pd, "refused ACTION acts on nothing");
      i2c_setup(2);
      push(E_START | {T0, 1'b1});
      push(E_READ | E_STOP | 32'd1);
      wait_done(500);
      apb_read(1, USER, R_RXDATA, 32'h0, SZ_W, 1'b1, ERROR);
      chk(apb_i2c_inst0.rx_level == 2, "refused RXDATA read pops nothing");
      apb_write(1, MACHINE, R_MDELEG, {23'h0, MDELEG_RST}, SZ_W, OK);
      stimulus_done = 1;
   end
