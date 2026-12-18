//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    ahb_lite_checker
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : ahb_lite_checker.v
// Module Description : AHB-Lite subordinate-side protocol checker (bench
//                      only), one per cache port. Checks:
//                        + no X on HREADYOUT / HRESP in a data phase
//                        + a data phase of an IDLE transfer (HSEL high,
//                          HTRANS IDLE) is a zero-wait OKAY
//                        + ERROR is exactly two cycles: HREADYOUT low with
//                          HRESP high, then HREADYOUT high with HRESP high;
//                          HRESP high with HREADYOUT high only as that
//                          second cycle
//                        + a data phase never stalls longer than HANG_MAX
//                        + every address phase taken has its data phase
//                          completed (counts, end of test)
//                        + the manager side: aligned transfers, HSIZE <= 2
//                      The hart reset (rst_n_i) abandons the data phase.
//----------------------------------------------------------------------------
`timescale 1ns/1ps

module ahb_lite_checker #(
    parameter [8*8-1:0] NAME     = "AHB",
    parameter integer   HANG_MAX = 50000
) (
    input  wire        hclk_i,
    input  wire        rst_n_i,
    input  wire        hsel_i,
    input  wire [31:0] haddr_i,
    input  wire  [1:0] htrans_i,
    input  wire  [2:0] hsize_i,
    input  wire        hready_i,            // bus HREADY (the cache's HREADYOUT when it owns the data phase)
    input  wire        hreadyout_i,
    input  wire        hresp_i
);

integer errors;
integer n_aph;                              // address phases taken (non-IDLE)
integer n_dph;                              // data phases completed
integer n_abort;                            // data phases abandoned by a reset
integer n_err;                              // ERROR responses
integer stall;
reg     dph;
reg     dph_idle;
reg     err1;

initial begin
    errors = 0; n_aph = 0; n_dph = 0; n_abort = 0; n_err = 0; stall = 0;
    dph = 1'b0; dph_idle = 1'b0; err1 = 1'b0;
end

`define CHK_ERR(msg) begin errors = errors + 1; if (errors <= 20) $display msg; end

always @(negedge rst_n_i) begin
    if (dph) n_abort = n_abort + 1;
    dph = 1'b0; dph_idle = 1'b0; err1 = 1'b0; stall = 0;
end

always @(posedge hclk_i) begin
    if (rst_n_i !== 1'b1) begin
        dph = 1'b0; dph_idle = 1'b0; err1 = 1'b0; stall = 0;
    end else begin
        if ((dph || dph_idle) && ((hreadyout_i !== 1'b0 && hreadyout_i !== 1'b1) || (hresp_i !== 1'b0 && hresp_i !== 1'b1)))
            `CHK_ERR(("ERROR %0s AHB @%0t: X on HREADYOUT/HRESP in a data phase", NAME, $realtime))
        if (dph_idle && ((hreadyout_i !== 1'b1) || (hresp_i !== 1'b0)))
            `CHK_ERR(("ERROR %0s AHB @%0t: data phase of an IDLE transfer is not a zero-wait OKAY", NAME, $realtime))
        if (err1) begin
            if ((hresp_i !== 1'b1) || (hreadyout_i !== 1'b1))
                `CHK_ERR(("ERROR %0s AHB @%0t: second ERROR cycle must be HREADYOUT=1 HRESP=1 (got %b %b)", NAME, $realtime, hreadyout_i, hresp_i))
            err1 = 1'b0;
        end else if (dph && (hresp_i === 1'b1) && (hreadyout_i === 1'b1)) begin
            `CHK_ERR(("ERROR %0s AHB @%0t: ERROR completed without its first (HREADYOUT=0) cycle", NAME, $realtime))
        end else if (dph && (hresp_i === 1'b1) && (hreadyout_i === 1'b0)) begin
            err1  = 1'b1;
            n_err = n_err + 1;
        end
        if (dph && (hreadyout_i === 1'b1)) begin
            n_dph = n_dph + 1;
            stall = 0;
        end else if (dph) begin
            stall = stall + 1;
            if (stall == HANG_MAX)
                `CHK_ERR(("ERROR %0s AHB @%0t: data phase stalled for %0d cycles", NAME, $realtime, HANG_MAX))
        end
        if (hready_i === 1'b1) begin
            dph      = (hsel_i === 1'b1) && (htrans_i[1] === 1'b1);
            dph_idle = (hsel_i === 1'b1) && (htrans_i[1] !== 1'b1);
            if (dph) begin
                n_aph = n_aph + 1;
                if ((hsize_i > 3'd2) || ((hsize_i == 3'd1) && haddr_i[0]) || ((hsize_i == 3'd2) && (haddr_i[1:0] != 2'b00)))
                    `CHK_ERR(("ERROR %0s AHB @%0t: bench manager issued a misaligned or oversize transfer", NAME, $realtime))
            end
        end
    end
end

`undef CHK_ERR

endmodule
