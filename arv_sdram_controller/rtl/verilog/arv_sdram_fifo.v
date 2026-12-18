//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_sdram_fifo
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_sdram_fifo.v
// Module Description : Flip-flop FIFO of 1 << AW words between two clocks
//                      that are synchronous to each other (one is an integer
//                      multiple of the other, rising edges aligned). There
//                      are no synchronisers: the storage and the write
//                      pointer are writer-domain flops, the read pointer a
//                      reader-domain flop. The writer compares its pointer
//                      with a registered copy of the read pointer, so
//                      full_o is a writer-domain signal, conservative by one
//                      writer cycle. The reader compares its pointer with
//                      the write pointer itself (valid_o one reader cycle
//                      after the push, for a reader that registers valid_o
//                      and dout_o in its next state). Every crossing path is
//                      flop to flop, a pointer compare or the storage read
//                      mux, timed by STA against one period of the faster
//                      clock.
//                      wr_rptr_o is the writer's copy of the read pointer,
//                      for a writer that counts credits ahead of its pushes.
//----------------------------------------------------------------------------
`default_nettype none

module  arv_sdram_fifo #(
    parameter               AW           = 2,       // depth = 1 << AW words (1..4)
    parameter               W            = 32,      // word width
    parameter               ASYNC_RST_EN = 1        // Reset style: 1=async active-low reset, 0=synchronous reset
) (
// WRITER
    input  wire             wclk_i,                 // writer clock
    input  wire             wrst_n_i,               // writer-domain reset, style per ASYNC_RST_EN
    input  wire             push_i,                 // write din_i (only while full_o is low)
    input  wire     [W-1:0] din_i,                  // word written
    output wire             full_o,                 // no free entry (as seen by the writer)
    output wire      [AW:0] wr_rptr_o,              // writer's copy of the read pointer

// READER
    input  wire             rclk_i,                 // reader clock
    input  wire             rrst_n_i,               // reader-domain reset, style per ASYNC_RST_EN
    input  wire             pop_i,                  // remove the oldest word (only while valid_o is high)
    output wire             valid_o,                // dout_o holds a word (as seen by the reader)
    output wire     [W-1:0] dout_o                  // oldest word
);

// pragma translate_off
generate
    if ((AW < 1) || (AW > 4)) begin : CHECK_AW
        initial $fatal(1, "arv_sdram_fifo: AW (%0d) must be 1..4.", AW);
    end
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "arv_sdram_fifo: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
endgenerate
// pragma translate_on

localparam              ARST_EN = (ASYNC_RST_EN != 0);
localparam              DEPTH   = 1 << AW;

wire             [AW:0] wptr;                       // writer domain
wire             [AW:0] rptr_w;                     // writer's copy of rptr
wire             [AW:0] rptr;                       // reader domain
wire     [DEPTH*W-1:0] mem_q;                      // entry e in [e*W +: W]
wire             [AW:0] wptr_nxt;
wire             [AW:0] rptr_nxt;

assign wptr_nxt = wptr + 1'b1;
assign rptr_nxt = rptr + 1'b1;

// Writer side
arv_ipdff #(.WIDTH(AW+1), .ARST_EN(ARST_EN)) u_wptr (
    .clk_i(wclk_i), .rst_n_i(wrst_n_i), .en_i(push_i), .d_i(wptr_nxt), .q_o(wptr));

arv_ipdff #(.WIDTH(AW+1), .ARST_EN(ARST_EN)) u_rptr_w (
    .clk_i(wclk_i), .rst_n_i(wrst_n_i), .en_i(1'b1), .d_i(rptr), .q_o(rptr_w));

genvar ge;
generate
    for (ge = 0; ge < DEPTH; ge = ge + 1) begin : g_mem
        arv_ipdff #(.WIDTH(W), .ARST_EN(ARST_EN)) u_word (
            .clk_i(wclk_i), .rst_n_i(wrst_n_i), .en_i(push_i & (wptr[AW-1:0] == ge[AW-1:0])),
            .d_i(din_i), .q_o(mem_q[ge*W +: W]));
    end
endgenerate

assign full_o    = (wptr == {~rptr_w[AW], rptr_w[AW-1:0]});
assign wr_rptr_o = rptr_w;

// Reader side
arv_ipdff #(.WIDTH(AW+1), .ARST_EN(ARST_EN)) u_rptr (
    .clk_i(rclk_i), .rst_n_i(rrst_n_i), .en_i(pop_i), .d_i(rptr_nxt), .q_o(rptr));

reg             [W-1:0] rd_mux;
integer                 mi;
always @(*) begin
    rd_mux = {W{1'b0}};
    for (mi = 0; mi < DEPTH; mi = mi + 1)
        rd_mux = rd_mux | ({W{rptr[AW-1:0] == mi[AW-1:0]}} & mem_q[mi*W +: W]);
end

assign valid_o = (wptr != rptr);
assign dout_o  = rd_mux;

endmodule // arv_sdram_fifo

`default_nettype wire
