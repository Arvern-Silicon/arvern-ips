//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    apb_uart
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : apb_uart.v
// Module Description : APB4 UART:
//                        + 5-8 data bits, none / even / odd parity, 1 or 2
//                          stop bits; fractional baud divider, 16 ticks per
//                          bit, 3-sample majority on receive
//                        + transmit and receive FIFOs with thresholds; each
//                          received entry carries its FE / PE / BRK flags
//                        + receive timeout, break generation and detection,
//                          RTS / CTS flow control, loopback
//                        + MDELEG privilege gate (minimum write and read
//                          privilege, PSLVERR or silent drop), reset value
//                          MDELEG_RST
//
// REGISTER MAP (byte offsets of the 1<<ADDRW byte window):
//   0x00 INFO       RO     0x1C STATUS     RO     0x30 IRQ_PEND   RW1C
//   0x04 CTRL       RW     0x20 THRESH     RW     0x34 TXDATA     WO
//   0x10 BAUD       RW     0x24 IRQ_EN     RW     0x38 RXDATA     RO
//   0x14 RXTO       RW     0x28 IRQ_EN_SET WO     0x3C ACTION     WO
//                          0x2C IRQ_EN_CLR WO     0x60 MDELEG     RW (M-mode only)
//----------------------------------------------------------------------------
`default_nettype none

module  apb_uart #(
    parameter                 TX_FIFO_AW       = 4,       // transmit FIFO depth = 1 << TX_FIFO_AW bytes (1..8)
    parameter                 RX_FIFO_AW       = 4,       // receive FIFO depth = 1 << RX_FIFO_AW entries (1..8)
    parameter                 ADDRW            = 7,       // APB address width (window = 1<<ADDRW bytes, 7..16)
    parameter           [8:0] MDELEG_RST       = 9'h10F,  // MDELEG[8:0] reset value (default: M-mode only, PSLVERR)
    parameter           [3:0] DBG_PMASTER_MASK = 4'b1000, // PMASTER bits identifying a debugger access
    parameter                 ASYNC_RST_EN     = 1        // Reset style: 1=async active-low reset, 0=synchronous reset
) (

// APB CLOCK & RESET
    input  wire               pclk_i,                    // bus clock and baud timebase (gated by pclk_en_o at the SoC-level ICG)
    input  wire               presetn_i,                 // active-low reset, style per ASYNC_RST_EN
    output wire               pclk_en_o,                 // clock request: a transfer, the receiver enabled, or something to send

// APB INTERFACE
    input  wire               psel_i,                    // completer select
    input  wire               penable_i,                 // ACCESS phase
    input  wire   [ADDRW-1:0] paddr_i,                   // byte address
    input  wire               pwrite_i,                  // write
    input  wire        [31:0] pwdata_i,                  // write data
    input  wire         [3:0] pstrb_i,                   // write strobes (0 for reads)
    input  wire         [2:0] pprot_i,                   // protection ([0] privileged; [2:1] not used)
    input  wire               psmode_i,                  // aRVern S-mode sideband (with the timing of pprot)
    input  wire         [3:0] pmaster_i,                 // manager ID (with the timing of pprot); debugger per DBG_PMASTER_MASK
    output wire        [31:0] prdata_o,                  // read data
    output wire               pready_o,                  // ready (no wait states)
    output wire               pslverr_o,                 // error (access refused by MDELEG with RESP=1)

// UART
    output wire               uart_tx_o,                 // serial output, idle high
    input  wire               uart_rx_i,                 // serial input, idle high (synchronised inside)
    input  wire               cts_n_i,                   // clear to send, active low (synchronised inside)
    output wire               rts_n_o,                   // request to send, active low

// INTERRUPT
    output wire               irq_o                      // OR of IRQ_PEND & IRQ_EN
 );


//=============================================================================
// 1)  PARAMETER DECLARATION
//=============================================================================

// pragma translate_off
generate
    if ((TX_FIFO_AW < 1) || (TX_FIFO_AW > 8)) begin : CHECK_TX_FIFO_AW
        initial $fatal(1, "apb_uart: TX_FIFO_AW (%0d) must be 1..8.", TX_FIFO_AW);
    end
    if ((RX_FIFO_AW < 1) || (RX_FIFO_AW > 8)) begin : CHECK_RX_FIFO_AW
        initial $fatal(1, "apb_uart: RX_FIFO_AW (%0d) must be 1..8.", RX_FIFO_AW);
    end
    if ((ADDRW < 7) || (ADDRW > 16)) begin : CHECK_ADDRW
        initial $fatal(1, "apb_uart: ADDRW (%0d) must be 7..16.", ADDRW);
    end
    if ((MDELEG_RST[1:0] == 2'b10) || (MDELEG_RST[3:2] == 2'b10) || (MDELEG_RST[7:4] != 4'h0)) begin : CHECK_MDELEG_RST
        initial $fatal(1, "apb_uart: MDELEG_RST (9'h%03h) holds a reserved privilege code or a reserved bit.", MDELEG_RST);
    end
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "apb_uart: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
endgenerate
// pragma translate_on

localparam              ARST_EN       =  (ASYNC_RST_EN != 0);

// Decoder bit width (word address within the window)
localparam              DEC_WD        =  ADDRW-2;

// INFO register: build parameters
localparam        [3:0] INFO_VERSION  =  4'h1;
localparam        [3:0] INFO_TX_AW    =  TX_FIFO_AW[3:0];
localparam        [3:0] INFO_RX_AW    =  RX_FIFO_AW[3:0];
localparam              INFO_DBG      =  (DBG_PMASTER_MASK != 4'h0);
localparam       [31:0] INFO_VAL      =  {INFO_VERSION, 11'h000, INFO_DBG, 8'h00, INFO_RX_AW, INFO_TX_AW};

// Receive FIFO depth (in the 10-bit level domain)
localparam        [9:0] RX_DEPTH      =  10'd1 << RX_FIFO_AW;

// MDELEG register reset values, the fields of MDELEG_RST
localparam        [1:0] MDELEG_WR_PRIV_RST = MDELEG_RST[1:0];
localparam        [1:0] MDELEG_RD_PRIV_RST = MDELEG_RST[3:2];
localparam              MDELEG_RESP_RST    = MDELEG_RST[8];

// MDELEG priv-field reserved encoding (treated as "Machine-mode only")
localparam        [1:0] MDELEG_PRIV_RSVD   = 2'b10;

// Reset values: 8N1, both directions disabled; BAUD = 0 (DIV 0 acts as 1: 16 cycles a bit)
localparam       [11:0] CTRL_RST      =  12'h00C;
localparam       [19:0] BAUD_RST      =  20'h00000;

// Register word offsets
localparam [DEC_WD-1:0] REG_INFO       = 'h00,
                        REG_CTRL       = 'h01,
                        REG_BAUD       = 'h04,
                        REG_RXTO       = 'h05,
                        REG_STATUS     = 'h07,
                        REG_THRESH     = 'h08,
                        REG_IRQ_EN     = 'h09,
                        REG_IRQ_EN_SET = 'h0A,
                        REG_IRQ_EN_CLR = 'h0B,
                        REG_IRQ_PEND   = 'h0C,
                        REG_TXDATA     = 'h0D,
                        REG_RXDATA     = 'h0E,
                        REG_ACTION     = 'h0F,
                        REG_MDELEG     = 'h18;


//=============================================================================
// 2)  INTERNAL WIRES/REGISTERS/PARAMETERS DECLARATION
//=============================================================================

wire                    acc_valid;            // APB ACCESS phase
wire                    acc_write;            // APB write ACCESS phase
wire                    acc_read;             // APB read ACCESS phase
wire       [DEC_WD-1:0] acc_addr;             // register word address
wire                    acc_allowed;          // Access admitted by MDELEG
wire                    acc_dbg;              // Debugger access (PMASTER)
wire                    machine_mode;         // Machine mode detected
wire                    supervisor_mode;      // Supervisor mode detected
wire              [1:0] privilege_mode;       // Current privilege mode (11: Machine; 01: Supervisor; 00: User)
wire              [1:0] mdeleg_wr_priv;       // MDELEG.WR_PRIV
wire              [1:0] mdeleg_rd_priv;       // MDELEG.RD_PRIV
wire                    mdeleg_resp;          // MDELEG.RESP
wire             [31:0] mdeleg;               // MDELEG read value
wire                    reg_wr;               // Admitted write ACCESS phase
wire                    reg_rd;               // Admitted read ACCESS phase

// Registers
wire             [11:0] ctrl;                 // CTRL
wire             [19:0] baud;                 // {DIV, FRAC}
wire              [7:0] rxto;                 // RXTO
wire              [8:0] thr_tx;               // THRESH.TX_THR
wire              [8:0] thr_rx;               // THRESH.RX_THR
wire              [8:0] irq_en;               // IRQ_EN
wire              [6:0] irq_sticky;           // IRQ_PEND[8:2]: TX_DONE, TX_OVF, RX_UDF, RX_OVR, RX_ERR, BREAK, RX_TO (bit 0 = TX_DONE)
wire              [8:0] irq_pend;             // IRQ_PEND read value

// Engine
wire                    tx_valid;             // a byte is offered
wire                    tx_valid_raw;         // the transmit FIFO holds a byte
wire              [7:0] tx_head;
wire                    tx_take;
wire                    tx_done;
wire                    tx_active;
wire                    rx_active;
wire                    rx_line;
wire                    cts_s;
wire                    rx_ev;
wire             [10:0] rx_entry;
wire                    rx_to;
wire                    rts_n;

// Transmit path
wire              [8:0] tx_level;             // bytes in the transmit FIFO
wire     [TX_FIFO_AW:0] tx_lv;                // ... at the FIFO's width
wire                    tx_full;
wire                    tx_push;              // TXDATA write, accepted
wire                    tx_ovf;               // TXDATA write, FIFO full
wire                    irq_tx_low;           // IRQ_PEND.TX_LOW: transmit level <= TX_THR

// Receive path
wire             [10:0] rx_head;              // receive FIFO head entry
wire              [8:0] rx_level;             // entries in the receive FIFO
wire     [RX_FIFO_AW:0] rx_lv;                // ... at the FIFO's width
wire                    rx_full;
wire                    rx_valid_h;           // receive FIFO head holds an entry
wire                    rx_push;              // a received character is stored
wire                    rx_ovr;               // a received character found the FIFO full
wire                    rx_pop;               // RXDATA read pops
wire                    rx_udf;               // RXDATA read with the FIFO empty
wire                    irq_rx_high;          // IRQ_PEND.RX_HIGH: receive level >= RX_THR > 0

wire                    busy;                 // STATUS.BUSY
wire             [31:0] status;               // STATUS read value
wire             [31:0] rd_mux;               // read data before the ACCESS gating


//=============================================================================
// 3)  APB ACCESS PHASE DETECTION
//=============================================================================
// APB holds the address, control and write data stable from SETUP to the end
// of ACCESS: the transfer is decoded straight from the bus. Writes and FIFO
// pushes or pops take effect at the end of the ACCESS cycle.

assign acc_valid    =  psel_i & penable_i;
assign acc_write    =  acc_valid &  pwrite_i;
assign acc_read     =  acc_valid & ~pwrite_i;
assign acc_addr     =  paddr_i[ADDRW-1:2];
assign acc_dbg      =  |(pmaster_i & DBG_PMASTER_MASK);

assign reg_wr       =  acc_write & acc_allowed;
assign reg_rd       =  acc_read  & acc_allowed;

assign pready_o     =  1'b1;


//=============================================================================
// 4)  PRIVILEGE DECODE
//=============================================================================
// {pprot[0], psmode} = 1,0 -> Machine, 1,1 -> Supervisor, 0,x -> User.

assign machine_mode    =  pprot_i[0] & ~psmode_i;
assign supervisor_mode =  pprot_i[0] &  psmode_i;
assign privilege_mode  =  machine_mode     ? 2'b11 :
                          supervisor_mode  ? 2'b01 :
                                             2'b00 ;


//=============================================================================
// 5)  REGISTER DECODER
//=============================================================================
// The full word address is compared, so a window wider than the register map
// leaves every other offset unmapped (reads 0, writes ignored).

wire                sel_info     = (acc_addr == REG_INFO      );
wire                sel_ctrl     = (acc_addr == REG_CTRL      );
wire                sel_baud     = (acc_addr == REG_BAUD      );
wire                sel_rxto     = (acc_addr == REG_RXTO      );
wire                sel_status   = (acc_addr == REG_STATUS    );
wire                sel_thresh   = (acc_addr == REG_THRESH    );
wire                sel_irq_en   = (acc_addr == REG_IRQ_EN    );
wire                sel_irq_set  = (acc_addr == REG_IRQ_EN_SET);
wire                sel_irq_clr  = (acc_addr == REG_IRQ_EN_CLR);
wire                sel_irq_pend = (acc_addr == REG_IRQ_PEND  );
wire                sel_txdata   = (acc_addr == REG_TXDATA    );
wire                sel_rxdata   = (acc_addr == REG_RXDATA    );
wire                sel_action   = (acc_addr == REG_ACTION    );
wire                sel_mdeleg   = (acc_addr == REG_MDELEG    );

// Byte-lane write enables of the RW registers, and their bit masks
wire          [3:0] wr_lane      = pstrb_i & {4{reg_wr}};
wire         [31:0] wr_bits      = {{8{wr_lane[3]}}, {8{wr_lane[2]}}, {8{wr_lane[1]}}, {8{wr_lane[0]}}};


//=============================================================================
// 6)  MDELEG REGISTER AND ERROR RESPONSE
//=============================================================================
// WR_PRIV[1:0] / RD_PRIV[3:2]: minimum privilege for writes / reads at any
// other offset; RESP[8]: 1 = PSLVERR on a refused access, 0 = silent drop.
// A reserved privilege code written stores Machine (2'b11). PSTRB[0] updates
// both privilege fields, PSTRB[1] updates RESP.
// MDELEG itself is Machine-mode only, whatever the gates say.

wire                mdeleg_priv_wr       = acc_write & sel_mdeleg & pstrb_i[0] & machine_mode;
wire                mdeleg_resp_wr       = acc_write & sel_mdeleg & pstrb_i[1] & machine_mode;

wire          [1:0] mdeleg_wr_priv_wdata = (pwdata_i[1:0] == MDELEG_PRIV_RSVD) ? 2'b11 : pwdata_i[1:0];
wire          [1:0] mdeleg_rd_priv_wdata = (pwdata_i[3:2] == MDELEG_PRIV_RSVD) ? 2'b11 : pwdata_i[3:2];

arv_ipdff #(.WIDTH(2), .RST_VAL(MDELEG_WR_PRIV_RST), .ARST_EN(ARST_EN)) u_mdeleg_wr_priv (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(mdeleg_priv_wr), .d_i(mdeleg_wr_priv_wdata), .q_o(mdeleg_wr_priv));

arv_ipdff #(.WIDTH(2), .RST_VAL(MDELEG_RD_PRIV_RST), .ARST_EN(ARST_EN)) u_mdeleg_rd_priv (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(mdeleg_priv_wr), .d_i(mdeleg_rd_priv_wdata), .q_o(mdeleg_rd_priv));

arv_ipdff #(.WIDTH(1), .RST_VAL(MDELEG_RESP_RST), .ARST_EN(ARST_EN)) u_mdeleg_resp (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(mdeleg_resp_wr), .d_i(pwdata_i[8]), .q_o(mdeleg_resp));

assign mdeleg       =  {23'h000000, mdeleg_resp, 4'h0, mdeleg_rd_priv, mdeleg_wr_priv};

wire                wr_allowed   = sel_mdeleg ? machine_mode : (privilege_mode >= mdeleg_wr_priv);
wire                rd_allowed   = sel_mdeleg ? machine_mode : (privilege_mode >= mdeleg_rd_priv);

assign acc_allowed  =  pwrite_i ? wr_allowed : rd_allowed;

assign pslverr_o    =  acc_valid & mdeleg_resp & ~acc_allowed;


//=============================================================================
// 7)  CONTROL REGISTERS
//=============================================================================

// CTRL: TX_EN[0], RX_EN[1], DBITS[3:2], PAR_EN[4], PAR_ODD[5], STOP2[6],
// LOOPBACK[7], BREAK[8], DBG_POP[9], CTS_EN[10], RTS_EN[11]
wire         [11:0] ctrl_wm      = wr_bits[11:0] & {12{sel_ctrl}};
wire         [11:0] ctrl_n       = (ctrl & ~ctrl_wm) | (pwdata_i[11:0] & ctrl_wm);

wire                ctrl_we      = |wr_lane[1:0] & sel_ctrl;

arv_ipdff #(.WIDTH(12), .RST_VAL(CTRL_RST), .ARST_EN(ARST_EN)) u_ctrl (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(ctrl_we), .d_i(ctrl_n), .q_o(ctrl));

// The receiver stops on the edge that clears RX_EN: the clock request drops
// with it, so the engine takes the value after this edge
wire                rx_en_nx     = ctrl_we ? ctrl_n[1] : ctrl[1];

wire                ctrl_tx_en   = ctrl[0];
wire                ctrl_rx_en   = ctrl[1];
wire                ctrl_dbg_pop = ctrl[9];
wire                ctrl_rts_en  = ctrl[11];

// BAUD: FRAC [3:0], DIV [19:4]
wire         [19:0] baud_wm      = wr_bits[19:0] & {20{sel_baud}};
wire         [19:0] baud_n       = (baud & ~baud_wm) | (pwdata_i[19:0] & baud_wm);

arv_ipdff #(.WIDTH(20), .RST_VAL(BAUD_RST), .ARST_EN(ARST_EN)) u_baud (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane[2:0] & sel_baud), .d_i(baud_n), .q_o(baud));

// RXTO: [7:0]
arv_ipdff #(.WIDTH(8), .ARST_EN(ARST_EN)) u_rxto (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(wr_lane[0] & sel_rxto), .d_i(pwdata_i[7:0]), .q_o(rxto));

// THRESH: TX_THR [8:0], RX_THR [24:16]
wire          [8:0] thr_tx_nxt   = {wr_lane[1] ? pwdata_i[8]  : thr_tx[8], wr_lane[0] ? pwdata_i[7:0]   : thr_tx[7:0]};
wire          [8:0] thr_rx_nxt   = {wr_lane[3] ? pwdata_i[24] : thr_rx[8], wr_lane[2] ? pwdata_i[23:16] : thr_rx[7:0]};

arv_ipdff #(.WIDTH(9), .ARST_EN(ARST_EN)) u_thr_tx (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane[1:0] & sel_thresh), .d_i(thr_tx_nxt), .q_o(thr_tx));

arv_ipdff #(.WIDTH(9), .ARST_EN(ARST_EN)) u_thr_rx (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane[3:2] & sel_thresh), .d_i(thr_rx_nxt), .q_o(thr_rx));

// IRQ_EN: one bit per IRQ_PEND bit; IRQ_EN_SET / IRQ_EN_CLR change the bits written 1
wire          [8:0] irq_wm       = wr_bits[8:0];
wire          [8:0] irq_en_nxt   = sel_irq_en  ? ((irq_en & ~irq_wm) | (pwdata_i[8:0] & irq_wm)) :
                                   sel_irq_set ? (irq_en |  (pwdata_i[8:0] & irq_wm)) :
                                                 (irq_en & ~(pwdata_i[8:0] & irq_wm));

arv_ipdff #(.WIDTH(9), .ARST_EN(ARST_EN)) u_irq_en (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane[1:0] & (sel_irq_en | sel_irq_set | sel_irq_clr)),
    .d_i(irq_en_nxt), .q_o(irq_en));

// Actions (ACTION, write 1)
wire                tx_flush     = wr_lane[0] & sel_action & pwdata_i[0];
wire                rx_flush     = wr_lane[0] & sel_action & pwdata_i[1];


//=============================================================================
// 8)  SERIAL ENGINE
//=============================================================================

apb_uart_core #(
    .ASYNC_RST_EN ( ASYNC_RST_EN )
) u_core (
    .clk_i         ( pclk_i               ),
    .rst_n_i       ( presetn_i            ),
    .div_i         ( baud[19:4]           ),
    .frac_i        ( baud[3:0]            ),
    .dbits_i       ( ctrl[3:2]            ),
    .par_en_i      ( ctrl[4]              ),
    .par_odd_i     ( ctrl[5]              ),
    .stop2_i       ( ctrl[6]              ),
    .loopback_i    ( ctrl[7]              ),
    .brk_i         ( ctrl[8]              ),
    .cts_en_i      ( ctrl[10]             ),
    .tx_en_i       ( ctrl_tx_en           ),
    .rx_en_i       ( rx_en_nx             ),
    .rxto_i        ( rxto                 ),
    .tx_valid_i    ( tx_valid             ),
    .tx_data_i     ( tx_head              ),
    .tx_take_o     ( tx_take              ),
    .rx_level_nz_i ( rx_valid_h           ),
    .rx_ev_o       ( rx_ev                ),
    .rx_entry_o    ( rx_entry             ),
    .rx_to_o       ( rx_to                ),
    .tx_done_o     ( tx_done              ),
    .tx_active_o   ( tx_active            ),
    .rx_active_o   ( rx_active            ),
    .rx_line_o     ( rx_line              ),
    .cts_n_o       ( cts_s                ),
    .tx_o          ( uart_tx_o            ),
    .rx_i          ( uart_rx_i            ),
    .cts_n_i       ( cts_n_i              ),
    .rts_n_i       ( rts_n                )
);


//=============================================================================
// 9)  TRANSMIT PATH
//=============================================================================
// TXDATA takes the byte on lane 0 (a write without PSTRB[0] pushes nothing
// and sets no flag); one finding the FIFO full is dropped (TX_OVF).

wire                tx_byte_wr   = reg_wr & sel_txdata & pstrb_i[0];

assign tx_push      =  tx_byte_wr & ~tx_full;
assign tx_ovf       =  tx_byte_wr &  tx_full;
assign tx_valid     =  tx_valid_raw & ~tx_flush;

apb_uart_fifo #(.AW(TX_FIFO_AW), .W(8), .ASYNC_RST_EN(ASYNC_RST_EN)) u_tx_fifo (
    .clk_i   ( pclk_i            ),
    .rst_n_i ( presetn_i         ),
    .clr_i   ( tx_flush          ),
    .push_i  ( tx_push           ),
    .din_i   ( pwdata_i[7:0]     ),
    .pop_i   ( tx_take           ),
    .head_o  ( tx_head           ),
    .valid_o ( tx_valid_raw      ),
    .full_o  ( tx_full           ),
    .level_o ( tx_lv             )
);

generate
    if (TX_FIFO_AW == 8) begin : g_tx_lv_full
        assign tx_level = tx_lv;
    end else begin : g_tx_lv_pad
        assign tx_level = {{(8-TX_FIFO_AW){1'b0}}, tx_lv};
    end
endgenerate

assign irq_tx_low   =  (tx_level <= thr_tx);


//=============================================================================
// 10) RECEIVE PATH
//=============================================================================
// A received character is stored if the FIFO has room, else lost (RX_OVR).
// A read pops the head; a debugger read only peeks unless DBG_POP is set.

assign rx_push      =  rx_ev & ~rx_full;
assign rx_ovr       =  rx_ev &  rx_full;
assign rx_pop       =  reg_rd & sel_rxdata &  rx_valid_h & (~acc_dbg | ctrl_dbg_pop);
assign rx_udf       =  reg_rd & sel_rxdata & ~rx_valid_h & (~acc_dbg | ctrl_dbg_pop);

apb_uart_fifo #(.AW(RX_FIFO_AW), .W(11), .ASYNC_RST_EN(ASYNC_RST_EN)) u_rx_fifo (
    .clk_i   ( pclk_i            ),
    .rst_n_i ( presetn_i         ),
    .clr_i   ( rx_flush          ),
    .push_i  ( rx_push           ),
    .din_i   ( rx_entry          ),
    .pop_i   ( rx_pop            ),
    .head_o  ( rx_head           ),
    .valid_o ( rx_valid_h        ),
    .full_o  ( rx_full           ),
    .level_o ( rx_lv             )
);

generate
    if (RX_FIFO_AW == 8) begin : g_rx_lv_full
        assign rx_level = rx_lv;
    end else begin : g_rx_lv_pad
        assign rx_level = {{(8-RX_FIFO_AW){1'b0}}, rx_lv};
    end
endgenerate

assign irq_rx_high  =  (rx_level >= thr_rx) & (thr_rx != 9'h000);

// RTS: low while the receiver is enabled and, with RTS_EN, the FIFO has room
// for two more entries (registered)
wire                rts_room     = ({1'b0, rx_level} + 10'd2) <= RX_DEPTH;

// (from the post-edge RX_EN: the clock request drops with a clearing write)
wire                rts_n_n      = ~(rx_en_nx & (~ctrl_rts_en | rts_room));

arv_ipdff #(.WIDTH(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_rts (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(1'b1), .d_i(rts_n_n), .q_o(rts_n));

assign rts_n_o      =  rts_n;


//=============================================================================
// 11) STATUS AND INTERRUPTS
//=============================================================================

// IRQ_PEND: TX_LOW[0] and RX_HIGH[1] are live levels; TX_DONE[2], TX_OVF[3],
// RX_UDF[4], RX_OVR[5], RX_ERR[6], BREAK[7] and RX_TO[8] are sticky, cleared
// by writing 1 (an event in the same cycle wins).
wire                rx_err       = rx_push & (rx_entry[8] | rx_entry[9]);
wire                rx_brk       = rx_ev & rx_entry[10];
wire          [6:0] irq_set      = {rx_to, rx_brk, rx_err, rx_ovr, rx_udf, tx_ovf, tx_done};
wire          [6:0] irq_w1c      = {pwdata_i[8] & wr_lane[1], pwdata_i[7:2] & {6{wr_lane[0]}}} & {7{sel_irq_pend}};
wire          [6:0] irq_sticky_n = irq_set | (irq_sticky & ~irq_w1c);

arv_ipdff #(.WIDTH(7), .ARST_EN(ARST_EN)) u_irq_sticky (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|irq_set | |irq_w1c), .d_i(irq_sticky_n), .q_o(irq_sticky));

assign irq_pend     =  {irq_sticky, irq_rx_high, irq_tx_low};
assign irq_o        =  |(irq_pend & irq_en);


//=============================================================================
// 12) READ MUX AND CLOCK REQUEST
//=============================================================================

assign busy         =  ctrl_rx_en | tx_active | (tx_valid_raw & ctrl_tx_en) | ctrl[8];

wire                tx_idle      =  ~tx_active & ~tx_valid_raw;

assign status       =  {busy, tx_idle, tx_active, rx_active, rts_n, cts_s, rx_line,
                        rx_level, 7'h00, tx_level};

assign rd_mux       =  ({32{sel_info    }} & INFO_VAL                                            ) |
                       ({32{sel_ctrl    }} & {20'h00000, ctrl}                                   ) |
                       ({32{sel_baud    }} & {12'h000, baud}                                     ) |
                       ({32{sel_rxto    }} & {24'h000000, rxto}                                  ) |
                       ({32{sel_status  }} & status                                              ) |
                       ({32{sel_thresh  }} & {7'h00, thr_rx, 7'h00, thr_tx}                      ) |
                       ({32{sel_irq_en  }} & {23'h000000, irq_en}                                ) |
                       ({32{sel_irq_pend}} & {23'h000000, irq_pend}                              ) |
                       ({32{sel_rxdata  }} & {21'h000000, rx_head}                               ) |
                       ({32{sel_mdeleg  }} & mdeleg                                              );

assign prdata_o     =  rd_mux & {32{reg_rd}};

assign pclk_en_o    =  psel_i | busy;

wire          [1:0] pprot_unused   = pprot_i[2:1];
wire          [1:0] paddr_unused   = paddr_i[1:0];
wire          [3:0] pmaster_unused = pmaster_i & ~DBG_PMASTER_MASK;
wire         [11:0] wr_bits_unused = wr_bits[31:20];
wire          [6:0] pwdata_unused  = pwdata_i[31:25];

endmodule // apb_uart

`default_nettype wire
