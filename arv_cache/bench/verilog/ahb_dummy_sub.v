//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    ahb_dummy_sub
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : ahb_dummy_sub.v
// Module Description : Second AHB-Lite subordinate on each bench bus (bench
//                      only): 0..max_wait random wait states, always OKAY,
//                      read data = ~HADDR. Its wait states drive the bus
//                      HREADY low while the cache sees an address phase,
//                      which the cache must not take until HREADY is high.
//----------------------------------------------------------------------------
`timescale 1ns/1ps

module ahb_dummy_sub #(
    parameter integer SEED0 = 7
) (
    input  wire        hclk_i,
    input  wire        rst_n_i,
    input  wire        hsel_i,
    input  wire [31:0] haddr_i,
    input  wire  [1:0] htrans_i,
    input  wire        hready_i,
    output reg         hreadyout_o,
    output reg  [31:0] hrdata_o,
    output wire        hresp_o
);

integer max_wait;
integer seed;
integer cnt;
reg [31:0] r;

assign hresp_o = 1'b0;

initial begin
    max_wait = 3; seed = SEED0; cnt = 0;
    hreadyout_o = 1'b1; hrdata_o = 32'h0;
end

always @(posedge hclk_i) begin
    if (rst_n_i !== 1'b1) begin
        cnt = 0;
        hreadyout_o <= 1'b1;
    end else if (hready_i === 1'b1) begin
        if ((hsel_i === 1'b1) && (htrans_i[1] === 1'b1)) begin
            r = $random(seed);
            cnt = (max_wait > 0) ? (r[15:0] % (max_wait + 1)) : 0;
            hreadyout_o <= (cnt == 0);
            hrdata_o    <= ~haddr_i;
        end else
            hreadyout_o <= 1'b1;
    end else if (cnt > 0) begin
        cnt = cnt - 1;
        hreadyout_o <= (cnt == 0);
    end
end

endmodule
