//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_cache_wbuf
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_cache_wbuf.v
// Module Description : D-side write buffer: DEPTH entries of {word address,
//                      data, byte strobes}, drained in order.
//                        + a store to the word of the youngest entry merges
//                          into it when that entry is not the head (the head
//                          may be on the memory port, whose word must hold);
//                          stores of a snooped manager never merge
//                        + full_o and empty_o are flop outputs
//                        + the whole buffer is on the power-on reset: a
//                          hart reset neither loses nor half-drains a store
//----------------------------------------------------------------------------
`default_nettype none

module  arv_cache_wbuf #(
    parameter               DEPTH        = 4,             // entries (2, 4 or 8)
    parameter               AW           = 30,            // word address width
    parameter               ASYNC_RST_EN = 1              // Reset style: 1=async active-low reset, 0=synchronous reset
) (
    input  wire             clk_i,                        // clock
    input  wire             rst_n_i,                      // power-on reset

    input  wire             push_i,                       // store taken this cycle
    input  wire    [AW-1:0] push_addr_i,                  // its word address
    input  wire      [31:0] push_data_i,                  // its data (byte lanes per strobes)
    input  wire       [3:0] push_strb_i,                  // its byte strobes
    input  wire             push_snp_i,                   // its manager is snooped (tag kept with the entry)

    input  wire             pop_i,                        // head entry taken by the memory port this cycle
    output wire    [AW-1:0] head_addr_o,                  // head entry
    output wire      [31:0] head_data_o,
    output wire       [3:0] head_strb_o,
    output wire             head_snp_o,

    output wire             full_o,                       // no room for a store next cycle (flop)
    output wire             empty_o                       // nothing buffered (flop)
);

localparam PW = $clog2(DEPTH);                            // pointer width
localparam integer ONE_I = 1;
localparam [PW-1:0] P_ONE = ONE_I[PW-1:0];
localparam CW = PW + 1;                                   // count width

// pragma translate_off
generate
    if ((DEPTH != 2) && (DEPTH != 4) && (DEPTH != 8)) begin : CHECK_DEPTH
        initial $fatal(1, "arv_cache_wbuf: DEPTH (%0d) must be 2, 4 or 8.", DEPTH);
    end
endgenerate
// pragma translate_on

wire        [PW-1:0] rd_ptr;
wire        [PW-1:0] wr_ptr;
wire        [CW-1:0] count;
wire        [PW-1:0] young_ptr;
wire                 young_match;
wire                 merge;
wire                 put;
wire        [CW-1:0] count_nxt;
wire        [PW-1:0] rd_ptr_nxt;
wire        [PW-1:0] wr_ptr_nxt;
wire                 full_nxt;
wire                 empty_nxt;

// entry storage (flattened)
wire [DEPTH*AW-1:0]  e_addr;
wire [DEPTH*32-1:0]  e_data;
wire  [DEPTH*4-1:0]  e_strb;
wire    [DEPTH-1:0]  e_snp;

// Youngest entry = wr_ptr - 1; merging needs at least two entries, so the
// youngest is never the head.
assign young_ptr   = wr_ptr - P_ONE;
assign young_match = (count >  {{(CW-1){1'b0}}, 1'b1}) & (e_addr[young_ptr*AW +: AW] == push_addr_i);
assign merge       = push_i & young_match & ~push_snp_i & ~e_snp[young_ptr];   // one snoop notice per snooped store
assign put         = push_i & ~merge;

assign count_nxt   = count + {{(CW-1){1'b0}}, put} - {{(CW-1){1'b0}}, pop_i};
assign rd_ptr_nxt  = rd_ptr + ({PW{pop_i}} & P_ONE);
assign wr_ptr_nxt  = wr_ptr + ({PW{put}} & P_ONE);
assign full_nxt    = (count_nxt >= DEPTH[CW-1:0]);
assign empty_nxt   = (count_nxt == {CW{1'b0}});

arv_ipdff #(.WIDTH(PW), .ARST_EN(ASYNC_RST_EN)) u_rd_ptr (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(pop_i), .d_i(rd_ptr_nxt), .q_o(rd_ptr));
arv_ipdff #(.WIDTH(PW), .ARST_EN(ASYNC_RST_EN)) u_wr_ptr (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(put),   .d_i(wr_ptr_nxt), .q_o(wr_ptr));
arv_ipdff #(.WIDTH(CW), .ARST_EN(ASYNC_RST_EN)) u_count (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),  .d_i(count_nxt),  .q_o(count));
arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_full (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),  .d_i(full_nxt),   .q_o(full_o));
arv_ipdff #(.WIDTH(1),  .RST_VAL(1'b1), .ARST_EN(ASYNC_RST_EN)) u_empty (
                .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),  .d_i(empty_nxt),  .q_o(empty_o));

genvar ge;
generate
for (ge = 0; ge < DEPTH; ge = ge + 1) begin : g_entry
    wire          wr_new  = put   & (wr_ptr    == ge[PW-1:0]);
    wire          wr_mrg  = merge & (young_ptr == ge[PW-1:0]);
    wire   [31:0] lane    = {{8{push_strb_i[3]}}, {8{push_strb_i[2]}}, {8{push_strb_i[1]}}, {8{push_strb_i[0]}}};
    wire   [31:0] d_nxt   = wr_new ? push_data_i : ((e_data[ge*32 +: 32] & ~lane) | (push_data_i & lane));
    wire    [3:0] s_nxt   = wr_new ? push_strb_i : (e_strb[ge*4 +: 4] | push_strb_i);
    wire          n_nxt   = wr_new ? push_snp_i  : (e_snp[ge] | push_snp_i);

    arv_ipdff #(.WIDTH(AW), .ARST_EN(ASYNC_RST_EN)) u_addr (
                    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_new),          .d_i(push_addr_i), .q_o(e_addr[ge*AW +: AW]));
    arv_ipdff #(.WIDTH(32), .ARST_EN(ASYNC_RST_EN)) u_data (
                    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_new | wr_mrg), .d_i(d_nxt),       .q_o(e_data[ge*32 +: 32]));
    arv_ipdff #(.WIDTH(4),  .ARST_EN(ASYNC_RST_EN)) u_strb (
                    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_new | wr_mrg), .d_i(s_nxt),       .q_o(e_strb[ge*4 +: 4]));
    arv_ipdff #(.WIDTH(1),  .ARST_EN(ASYNC_RST_EN)) u_snp (
                    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(wr_new | wr_mrg), .d_i(n_nxt),       .q_o(e_snp[ge]));
end
endgenerate

assign head_addr_o = e_addr[rd_ptr*AW +: AW];
assign head_data_o = e_data[rd_ptr*32 +: 32];
assign head_strb_o = e_strb[rd_ptr*4  +: 4];
assign head_snp_o  = e_snp[rd_ptr];

endmodule
`default_nettype wire
