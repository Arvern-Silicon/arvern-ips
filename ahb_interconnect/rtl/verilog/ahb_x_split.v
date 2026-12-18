//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    ahb_x_split
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : ahb_x_split.v
// Module Description : Executable-manager split in front of the fused fabric:
//                      the transfers the integrator's decode selects (sel_i)
//                      go to one extra AHB subordinate, all others to the
//                      fused fabric's executable manager port (m_x_*).
//
//  - The fabric's m_x port has no HREADY input. While the extra subordinate
//    holds a data phase the fabric sees IDLE; a fabric transfer accepted in
//    the last cycle of that data phase is buffered and presented one cycle
//    later (the manager sees one wait state). Only a subordinate transfer
//    followed by a fabric transfer pays it.
//  - No combinational path from the subordinate's HREADYOUT to the fabric.
//  - Fabric -> subordinate is plain AHB: the subordinate takes its address
//    phase on hready_o, and its address and control come from the manager's
//    bus directly.
//  - Read-only: the fused executable port takes no write data.
//----------------------------------------------------------------------------
`default_nettype none

module  ahb_x_split #(
    parameter                     HAUSER_W     = 1,      // Width of the HAUSER bus (min value is 1)
    parameter                     ASYNC_RST_EN = 1       // 1=async active-low reset, 0=synchronous reset
) (

// AHB CLOCK & RESET
    input  wire                   hclk_i,
    input  wire                   hresetn_i,

    output wire                   hclk_en_o,             // clock-gate enable (advisory)

// FROM THE MANAGER (executable bus)
    input  wire                   sel_i,                 // address phase decodes to the extra subordinate
    input  wire            [31:0] m_haddr_i,
    input  wire    [HAUSER_W-1:0] m_hauser_i,
    input  wire             [2:0] m_hburst_i,
    input  wire                   m_hmastlock_i,
    input  wire             [3:0] m_hprot_i,
    input  wire             [2:0] m_hsize_i,
    input  wire             [1:0] m_htrans_i,
    input  wire                   m_hwrite_i,
    output wire            [31:0] m_hrdata_o,
    output wire                   m_hready_o,
    output wire                   m_hresp_o,

// TO THE FUSED FABRIC (ahb_interconnect_fused m_x_*)
    output wire            [31:0] f_haddr_o,
    output wire    [HAUSER_W-1:0] f_hauser_o,
    output wire             [2:0] f_hburst_o,
    output wire                   f_hmastlock_o,
    output wire             [3:0] f_hprot_o,
    output wire             [2:0] f_hsize_o,
    output wire             [1:0] f_htrans_o,
    output wire                   f_hwrite_o,
    input  wire            [31:0] f_hrdata_i,
    input  wire                   f_hready_i,
    input  wire                   f_hresp_i,

// TO THE EXTRA SUBORDINATE (address and control: the manager's bus)
    output wire                   s_hsel_o,
    output wire                   s_hready_o,            // bus HREADY
    input  wire            [31:0] s_hrdata_i,
    input  wire                   s_hreadyout_i,
    input  wire                   s_hresp_i
);


//=============================================================================
// 1)  INTERNAL WIRES/REGISTERS/PARAMETERS DECLARATION
//=============================================================================

localparam                 BUF_W = 32 + HAUSER_W + 3 + 1 + 4 + 3 + 2 + 1;

wire                       trans;
wire                       hready;
wire                       buf_ld;
wire                       dph_s;                    // the data phase in progress is the subordinate's
wire                       dph_s_nxt;
wire                       pend;                     // a buffered fabric address phase is presented
wire                       pend_nxt;
wire           [BUF_W-1:0] m_aph;
wire           [BUF_W-1:0] b_aph;

wire                [31:0] b_haddr;
wire        [HAUSER_W-1:0] b_hauser;
wire                 [2:0] b_hburst;
wire                       b_hmastlock;
wire                 [3:0] b_hprot;
wire                 [2:0] b_hsize;
wire                 [1:0] b_htrans;
wire                       b_hwrite;


//=============================================================================
// 2)  DATA-PHASE OWNER AND ADDRESS BUFFER
//=============================================================================

assign trans     = m_htrans_i[1];                    // NONSEQ/SEQ; IDLE and BUSY are not transfers
assign hready    = ~pend & (dph_s ? s_hreadyout_i : f_hready_i);
assign buf_ld    = dph_s & s_hreadyout_i & trans & ~sel_i;

assign dph_s_nxt = hready ? (trans & sel_i) : dph_s;
assign pend_nxt  = buf_ld | (pend & ~f_hready_i);

arv_ipdff #(.WIDTH(2), .ARST_EN(ASYNC_RST_EN)) u_state (
                   .clk_i(hclk_i), .rst_n_i(hresetn_i), .en_i(1'b1),
                                                        .d_i ({pend_nxt, dph_s_nxt}),
                                                        .q_o ({pend,     dph_s    }));

assign m_aph     = {m_haddr_i, m_hauser_i, m_hburst_i, m_hmastlock_i, m_hprot_i, m_hsize_i, m_htrans_i, m_hwrite_i};

arv_ipdff #(.WIDTH(BUF_W), .ARST_EN(ASYNC_RST_EN)) u_aph_buf (
                   .clk_i(hclk_i), .rst_n_i(hresetn_i), .en_i(buf_ld),
                                                        .d_i (m_aph),
                                                        .q_o (b_aph));

assign {b_haddr, b_hauser, b_hburst, b_hmastlock, b_hprot, b_hsize, b_htrans, b_hwrite} = b_aph;


//=============================================================================
// 3)  OUTPUTS
//=============================================================================

// Fabric side: the buffered address phase, else the manager's (IDLE while
// the subordinate owns the data phase or is selected)
assign f_haddr_o     = pend ? b_haddr     : m_haddr_i;
assign f_hauser_o    = pend ? b_hauser    : m_hauser_i;
assign f_hburst_o    = pend ? b_hburst    : m_hburst_i;
assign f_hmastlock_o = pend ? b_hmastlock : m_hmastlock_i;
assign f_hprot_o     = pend ? b_hprot     : m_hprot_i;
assign f_hsize_o     = pend ? b_hsize     : m_hsize_i;
assign f_htrans_o    = pend ? b_htrans    : ((dph_s | sel_i) ? 2'b00 : m_htrans_i);
assign f_hwrite_o    = pend ? b_hwrite    : m_hwrite_i;

// Subordinate side
assign s_hsel_o      = sel_i & ~pend;
assign s_hready_o    = hready;

// Manager side
assign m_hready_o    = hready;
assign m_hrdata_o    = dph_s ? s_hrdata_i : f_hrdata_i;
assign m_hresp_o     = ~pend & (dph_s ? s_hresp_i : f_hresp_i);

assign hclk_en_o     = trans | dph_s | pend;


endmodule // ahb_x_split

`default_nettype wire
