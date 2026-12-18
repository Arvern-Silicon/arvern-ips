//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    dev_fields
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : dev_fields.v
// Module Description : Descriptor fields at their extreme values, with
//                      CTRL.BOOT and CTRL.IDLE0 clear.
//                      - idVendor / idProduct 0xFFFF, bConfigurationValue,
//                        bInterfaceNumber, bInterfaceSubClass and
//                        bInterfaceProtocol 0xFF, endpoint 15, bInterval
//                        255: RUN straight after SET_CONFIGURATION (no
//                        SET_PROTOCOL, no SET_IDLE), DEV_ID / DEV_IF /
//                        DEV_EP showing every bit, polls to endpoint 15
//                        (POLL_MS 1); CTRL.EN = 0 clears them.
//                      - bMaxPacketSize0 0x7F: UNSUPPORTED (ERR 9, step 1),
//                        DEV_EP.bMaxPacketSize0 showing it; the port still
//                        waits after 600 ms.
//                      - wMaxPacketSize 0x0108 (bits [10:8] set): not 1-8,
//                        UNSUPPORTED (ERR 9, step 5).
//                      - A configuration descriptor whose bLength (40) runs
//                        past wTotalLength (34): malformed (ERR 6, step 5,
//                        BACKOFF).
//
// Doc "Enumeration", "States", "Register map".
//----------------------------------------------------------------------------

reg [31:0] df_v;
integer    df_n_setup = 0;            // SETUPs the device accepted

always @(posedge dev.setup_tgl or negedge dev.setup_tgl)
  df_n_setup = df_n_setup + 1;

// Attach the loaded descriptors and expect a step failure with err / step in
// state st
task df_fail;
   input    [3:0] st;
   input    [3:0] err;
   input    [3:0] step;
   begin
      wr(R_IRQ_PEND, I_ALL);
      st_hist_clear;
      dev.attach(-1);
      wait_state(st, 600.0);
      status_chk(st, err, step);
      irq_chk(I_FAIL, I_FAIL);
   end
endtask

task df_detach;
   begin
      dev.detach;
      wait_state(S_DETACHED, 2.0);
      wait_ms(2.0);
   end
endtask

initial
   begin
      wait_reset_done(5);
      wr(R_CTRL, C_EN | (32'd1 << 8));        // POLL_MS 1
      wait_state(S_DETACHED, 1.0);
      wait_ms(2.0);

      // Every field bit set. Keyboard layout (usb_ls_dev load_profile):
      // device descriptor idVendor 8-9, idProduct 10-11; configuration
      // bConfigurationValue 5, interface 9-17 (bInterfaceNumber 11,
      // bInterfaceSubClass 15, bInterfaceProtocol 16), endpoint 27-33
      // (bEndpointAddress 29, bInterval 33)
      dev.load_profile(dev.P_KBD);
      dev.desc_set(dev.R_DEV, 8,  8'hFF);
      dev.desc_set(dev.R_DEV, 9,  8'hFF);
      dev.desc_set(dev.R_DEV, 10, 8'hFF);
      dev.desc_set(dev.R_DEV, 11, 8'hFF);
      dev.desc_set(dev.R_CFG, 5,  8'hFF);
      dev.desc_set(dev.R_CFG, 11, 8'hFF);
      dev.desc_set(dev.R_CFG, 15, 8'hFF);
      dev.desc_set(dev.R_CFG, 16, 8'hFF);
      dev.desc_set(dev.R_CFG, 29, 8'h8F);
      dev.desc_set(dev.R_CFG, 33, 8'hFF);
      wr(R_IRQ_PEND, I_ALL);
      st_hist_clear;
      df_n_setup = 0;
      dev.attach(-1);
      wait_state(S_RUN, 600.0);
      chk(!st_seen(S_BACKOFF), "all-ones fields: no failure");
      status_chk(S_RUN, E_NONE, 4'd0);
      irq_chk(I_READY, I_READY);
      // GET_DESCRIPTOR(8), SET_ADDRESS, GET_DESCRIPTOR(18),
      // GET_DESCRIPTOR(CONFIGURATION), SET_CONFIGURATION: no step 7 or 8
      chk(df_n_setup == 5, "five SETUPs: steps 7 and 8 skipped");
      rd(R_DEV_ID, 32'hFFFF_FFFF);
      rd(R_DEV_IF, 32'h00FF_FFFF);
      rd(R_DEV_EP, {1'b0, 7'd8, 8'hFF, 5'h00, 7'd8, 4'hF});
      // Polls to endpoint 15 every frame (the model answers none of them)
      wait_ms(1.5);
      chk(tb_state === S_RUN, "RUN while the first polls time out");
      wr(R_CTRL, 32'h0);
      wait_state(S_OFF, 2.0);
      rd(R_DEV_ID, 32'h0);
      rd(R_DEV_IF, 32'h0);
      rd(R_DEV_EP, 32'h0);
      dev.detach;
      wr(R_CTRL, C_EN);
      wait_state(S_DETACHED, 1.0);
      wait_ms(2.0);

      // bMaxPacketSize0 0x7F (device descriptor byte 7)
      dev.load_profile(dev.P_KBD);
      dev.desc_set(dev.R_DEV, 7, 8'h7F);
      df_fail(S_UNSUPPORTED, E_MPS, 4'd1);
      rd(R_DEV_EP, 32'h7F00_0000);
      wait_ms(600.0);
      status_chk(S_UNSUPPORTED, E_MPS, 4'd1);
      df_detach;

      // wMaxPacketSize 0x0108 (configuration bytes 31-32)
      dev.load_profile(dev.P_KBD);
      dev.desc_set(dev.R_CFG, 31, 8'h08);
      dev.desc_set(dev.R_CFG, 32, 8'h01);
      df_fail(S_UNSUPPORTED, E_MPS, 4'd5);
      df_detach;

      // Configuration descriptor bLength 40, wTotalLength 34
      dev.load_profile(dev.P_KBD);
      dev.desc_set(dev.R_CFG, 0, 40);
      df_fail(S_BACKOFF, E_MALFORMED, 4'd5);
      rdv(R_STATUS, df_v);
      chk(f_attempt(df_v) == 2'd1, "ATTEMPT after the step-5 failure");
      df_detach;

      stimulus_done = 1;
   end
