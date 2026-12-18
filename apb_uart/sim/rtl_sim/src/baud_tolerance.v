//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    baud_tolerance
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : baud_tolerance.v
// Module Description : Baud tolerance: the device sends back to back with a bit
//                      period 3 % shorter, then 3 % longer, than the block's, at
//                      16 and 100 cycles a bit, in 8E1 and 5N1; every character
//                      arrives intact (a fast sender's start edge seen at the
//                      stop sample starts the next character at once). A
//                      sender 4.5 to 4.9 % fast in 8N1 starts characters at
//                      the stop bit's third sample.
//                      
//                      Doc "Receiver".
//----------------------------------------------------------------------------

integer s, k, j, f;
integer n_early = 0;
always @(posedge free_clk)
  if (apb_uart_inst0.u_core.r_early) n_early = n_early + 1;
reg [19:0] bv;
reg  [7:0] m;
initial
   begin
      wait_reset_done(5);
      for (f = 0; f < 4; f = f + 1)
        for (s = 0; s < 2; s = s + 1)
          begin
             bv = (f < 2) ? 20'd16 : 20'd100;                // the fastest rate and a slower one
             case (f % 2)
               0: begin uart_setup(bv, 8, 1, 0, 0, C_RX_EN); m = 8'hFF; end   // 8E1
               default: begin uart_setup(bv, 5, 0, 0, 0, C_RX_EN); m = 8'h1F; end   // 5N1
             endcase
             u_dev.tx_bit_ns = bv * PCLK_NS * ((s == 0) ? 0.97 : 1.03);
             fork
               begin
                 for (k = 0; k < 10; k = k + 1)
                   u_dev.send(8'h55 ^ (k * 13));
               end
               begin
                 for (j = 0; j < 10; j = j + 1)
                   begin
                      wait_rx_lvl(1, 200);
                      rx_exp({3'b000, (8'h55 ^ (j[7:0] * 8'd13)) & m});
                   end
               end
             join
          end
      // a sender 4.5 to 4.9 % fast, 8N1: its start edge falls between the stop
      // bit's second and third samples, and the next character starts at once
      n_early = 0;
      for (f = 0; f < 3; f = f + 1)
        begin
           uart_setup(160, 8, 0, 0, 0, C_RX_EN);
           u_dev.tx_bit_ns = 160 * PCLK_NS * (0.951 + 0.002 * f);
           fork
             begin
               for (k = 0; k < 8; k = k + 1)
                 u_dev.send(8'h3C ^ (k * 7));
             end
             begin
               for (j = 0; j < 8; j = j + 1)
                 begin
                    wait_rx_lvl(1, 200);
                    rx_exp({3'b000, 8'h3C ^ (j[7:0] * 8'd7)});
                 end
             end
           join
        end
      chk(n_early > 0, "a start edge seen at the stop bit's third sample");
      stimulus_done = 1;
   end
