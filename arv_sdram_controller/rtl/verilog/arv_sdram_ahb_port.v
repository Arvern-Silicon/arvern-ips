//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_sdram_ahb_port
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_sdram_ahb_port.v
// Module Description : AHB-Lite subordinate onto one arv_sdram_controller
//                      request port: uncached single transfers (byte,
//                      halfword, word).
//                        + a read is a one-word request issued in the data
//                          phase; HREADYOUT rises with the word
//                        + a write is a one-word request with its word, both
//                          offered in the data phase and taken together;
//                          HREADYOUT rises then (posted: the write reaches
//                          the device later, in request order)
//                        + always OKAY; the region decode is the fabric's
//                      The word address is haddr_i[AW+1:2]. hresetn_i
//                      resets the transfer state; a read word still owed
//                      by the controller is tracked by a flop on the
//                      power-on reset (porst_n_i), so a read left in flight
//                      by an hresetn_i is dropped when it arrives and no
//                      new read is issued before it.
//----------------------------------------------------------------------------
`default_nettype none

module  arv_sdram_ahb_port #(
    parameter               AW           = 24,      // word address width of the controller
    parameter               ASYNC_RST_EN = 1        // Reset style: 1=async active-low reset, 0=synchronous reset
) (
// AHB-LITE SUBORDINATE
    input  wire             hclk_i,                 // system clock (the controller's hclk_i)
    input  wire             hresetn_i,              // active-low reset, style per ASYNC_RST_EN
    input  wire             porst_n_i,              // power-on reset, hclk_i domain (the controller's hrst_n_i)
    input  wire             hsel_i,                 // subordinate select
    input  wire      [31:0] haddr_i,                // byte address
    input  wire       [1:0] htrans_i,               // transfer type ([1] = NONSEQ/SEQ)
    input  wire             hwrite_i,               // write
    input  wire       [2:0] hsize_i,                // 0 byte, 1 halfword, 2 word
    input  wire      [31:0] hwdata_i,               // write data
    input  wire             hready_i,               // previous transfer complete
    output wire             hreadyout_o,            // this subordinate's ready
    output wire      [31:0] hrdata_o,               // read data
    output wire             hresp_o,                // always OKAY

// CONTROLLER PORT
    output wire             req_valid_o,
    input  wire             req_ready_i,
    output wire    [AW-1:0] req_addr_o,
    output wire       [4:0] req_len_o,
    output wire             req_write_o,
    output wire             req_wrap_o,
    output wire             wvalid_o,
    input  wire             wready_i,
    output wire      [31:0] wdata_o,
    output wire       [3:0] wstrb_o,
    input  wire             rvalid_i,
    input  wire      [31:0] rdata_i,
    input  wire             rlast_i,
    input  wire             rerr_i
);

// pragma translate_off
generate
    if ((AW < 8) || (AW > 29)) begin : CHECK_AW
        initial $fatal(1, "arv_sdram_ahb_port: AW (%0d) must be 8..29.", AW);
    end
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "arv_sdram_ahb_port: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
endgenerate
// pragma translate_on

localparam              ARST_EN = (ASYNC_RST_EN != 0);

wire                    dph_q;                      // a transfer is in its data phase
wire                    dph_wr_q;
wire           [AW-1:0] dph_addr_q;
wire              [3:0] dph_strb_q;
wire                    rq_done_q;                  // its request has been accepted
wire                    rd_owed_q;                  // a read word is owed by the controller (survives hresetn_i)

wire                    aph     = hsel_i & htrans_i[1] & hready_i;
wire                    done    = dph_q & (dph_wr_q ? wready_i : (rvalid_i & rq_done_q));
wire                    rq_take = req_valid_o & req_ready_i;
wire                    rd_take = rq_take & ~dph_wr_q;

// byte strobes of the address phase
wire              [3:0] strb_b  = 4'b0001 << haddr_i[1:0];
wire              [3:0] strb_h  = haddr_i[1] ? 4'b1100 : 4'b0011;
wire              [3:0] strb_a  = (hsize_i == 3'd0) ? strb_b : (hsize_i == 3'd1) ? strb_h : 4'b1111;

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_dph (
    .clk_i(hclk_i), .rst_n_i(hresetn_i), .en_i(hready_i), .d_i(aph), .q_o(dph_q));

arv_ipdff #(.WIDTH(1+AW+4), .ARST_EN(ARST_EN)) u_dph_ctl (
    .clk_i(hclk_i), .rst_n_i(hresetn_i), .en_i(aph),
    .d_i({hwrite_i, haddr_i[AW+1:2], strb_a}), .q_o({dph_wr_q, dph_addr_q, dph_strb_q}));

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rq_done (
    .clk_i(hclk_i), .rst_n_i(hresetn_i), .en_i(rq_take | done), .d_i(~done), .q_o(rq_done_q));

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rd_owed (
    .clk_i(hclk_i), .rst_n_i(porst_n_i), .en_i(rd_take | rvalid_i), .d_i(rd_take), .q_o(rd_owed_q));

assign hreadyout_o = ~dph_q | done;
assign hrdata_o    = rdata_i;
assign hresp_o     = 1'b0;

assign req_valid_o = dph_q & ~rq_done_q & (dph_wr_q | ~rd_owed_q);
assign req_addr_o  = dph_addr_q;
assign req_len_o   = 5'd1;
assign req_write_o = dph_wr_q;
assign req_wrap_o  = 1'b0;
assign wvalid_o    = dph_q & dph_wr_q;
assign wdata_o     = hwdata_i;
assign wstrb_o     = dph_strb_q;

// inputs the port does not use (single transfers, no error from the controller)
wire                    rlast_unused   = rlast_i;
wire                    rerr_unused    = rerr_i;
wire                    htrans0_unused = htrans_i[0];
wire          [31-AW-2:0] haddr_hi_unused = haddr_i[31:AW+2];

endmodule // arv_sdram_ahb_port

`default_nettype wire
