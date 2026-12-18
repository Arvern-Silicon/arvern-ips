//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    apb_i2c
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : apb_i2c.v
// Module Description : APB4 I2C controller:
//                        + Standard-mode, Fast-mode and Fast-mode Plus from
//                          programmable counts of the APB clock
//                        + command FIFO of entries (START, a byte written or
//                          1-256 bytes read, STOP) and a receive FIFO, with
//                          thresholds and one interrupt line
//                        + clock stretching, spike filter, timeout,
//                          not-acknowledge drop, abort, bus recovery
//                        + open-drain pull-down requests for SCL and SDA
//                        + MDELEG privilege gate (minimum write and read
//                          privilege, PSLVERR or silent drop), reset value
//                          MDELEG_RST
//
// REGISTER MAP (byte offsets of the 1<<ADDRW byte window):
//   0x00 INFO       RO     0x1C STATUS     RO     0x30 IRQ_PEND   RW1C
//   0x04 CTRL       RW     0x20 THRESH     RW     0x34 CMD        WO
//   0x10 TIMING0    RW     0x24 IRQ_EN     RW     0x38 RXDATA     RO
//   0x14 TIMING1    RW     0x28 IRQ_EN_SET WO     0x3C ACTION     WO
//   0x18 TIMEOUT    RW     0x2C IRQ_EN_CLR WO     0x60 MDELEG     RW (M-mode only)
//----------------------------------------------------------------------------
`default_nettype none

module  apb_i2c #(
    parameter                 CMD_FIFO_AW      = 3,       // command FIFO depth = 1 << CMD_FIFO_AW entries (1..8)
    parameter                 RX_FIFO_AW       = 3,       // receive FIFO depth = 1 << RX_FIFO_AW bytes (1..8)
    parameter                 ADDRW            = 7,       // APB address width (window = 1<<ADDRW bytes, 7..16)
    parameter           [8:0] MDELEG_RST       = 9'h10F,  // MDELEG[8:0] reset value (default: M-mode only, PSLVERR)
    parameter           [3:0] DBG_PMASTER_MASK = 4'b1000, // PMASTER bits identifying a debugger access
    parameter                 ASYNC_RST_EN     = 1        // Reset style: 1=async active-low reset, 0=synchronous reset
) (

// APB CLOCK & RESET
    input  wire               pclk_i,                    // bus clock and bus timebase (gated by pclk_en_o at the SoC-level ICG)
    input  wire               presetn_i,                 // active-low reset, style per ASYNC_RST_EN
    output wire               pclk_en_o,                 // clock request: a transfer, the engine busy, or an entry waiting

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

// I2C
    input  wire               scl_i,                     // SCL pad level (synchronised inside)
    input  wire               sda_i,                     // SDA pad level (synchronised inside)
    output wire               scl_pd_o,                  // 1 = pull SCL low (open drain)
    output wire               sda_pd_o,                  // 1 = pull SDA low (open drain)

// INTERRUPT
    output wire               irq_o                      // OR of IRQ_PEND & IRQ_EN
 );


//=============================================================================
// 1)  PARAMETER DECLARATION
//=============================================================================

// pragma translate_off
generate
    if ((CMD_FIFO_AW < 1) || (CMD_FIFO_AW > 8)) begin : CHECK_CMD_FIFO_AW
        initial $fatal(1, "apb_i2c: CMD_FIFO_AW (%0d) must be 1..8.", CMD_FIFO_AW);
    end
    if ((RX_FIFO_AW < 1) || (RX_FIFO_AW > 8)) begin : CHECK_RX_FIFO_AW
        initial $fatal(1, "apb_i2c: RX_FIFO_AW (%0d) must be 1..8.", RX_FIFO_AW);
    end
    if ((ADDRW < 7) || (ADDRW > 16)) begin : CHECK_ADDRW
        initial $fatal(1, "apb_i2c: ADDRW (%0d) must be 7..16.", ADDRW);
    end
    if ((MDELEG_RST[1:0] == 2'b10) || (MDELEG_RST[3:2] == 2'b10) || (MDELEG_RST[7:4] != 4'h0)) begin : CHECK_MDELEG_RST
        initial $fatal(1, "apb_i2c: MDELEG_RST (9'h%03h) holds a reserved privilege code or a reserved bit.", MDELEG_RST);
    end
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "apb_i2c: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
endgenerate
// pragma translate_on

localparam              ARST_EN       =  (ASYNC_RST_EN != 0);

// Decoder bit width (word address within the window)
localparam              DEC_WD        =  ADDRW-2;

// INFO register: build parameters
localparam        [3:0] INFO_VERSION  =  4'h1;
localparam        [3:0] INFO_CMD_AW   =  CMD_FIFO_AW[3:0];
localparam        [3:0] INFO_RX_AW    =  RX_FIFO_AW[3:0];
localparam              INFO_DBG      =  (DBG_PMASTER_MASK != 4'h0);
localparam       [31:0] INFO_VAL      =  {INFO_VERSION, 11'h000, INFO_DBG, 8'h00, INFO_RX_AW, INFO_CMD_AW};

// MDELEG register reset values, the fields of MDELEG_RST
localparam        [1:0] MDELEG_WR_PRIV_RST = MDELEG_RST[1:0];
localparam        [1:0] MDELEG_RD_PRIV_RST = MDELEG_RST[3:2];
localparam              MDELEG_RESP_RST    = MDELEG_RST[8];

// MDELEG priv-field reserved encoding (treated as "Machine-mode only")
localparam        [1:0] MDELEG_PRIV_RSVD   = 2'b10;

// Timing register reset values: the slowest bus
localparam       [31:0] TIMING0_RST   =  32'hFFFF_FFFF;
localparam       [19:0] TIMING1_RST   =  20'h0_0000;

// Register word offsets
localparam [DEC_WD-1:0] REG_INFO       = 'h00,
                        REG_CTRL       = 'h01,
                        REG_TIMING0    = 'h04,
                        REG_TIMING1    = 'h05,
                        REG_TIMEOUT    = 'h06,
                        REG_STATUS     = 'h07,
                        REG_THRESH     = 'h08,
                        REG_IRQ_EN     = 'h09,
                        REG_IRQ_EN_SET = 'h0A,
                        REG_IRQ_EN_CLR = 'h0B,
                        REG_IRQ_PEND   = 'h0C,
                        REG_CMD        = 'h0D,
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
wire              [1:0] ctrl;                 // {DBG_POP, EN}
wire             [31:0] timing0;              // {SCL_HIGH, SCL_LOW}
wire             [19:0] timing1;              // {FILT, SDA_HOLD}
wire             [15:0] timeout;              // TIMEOUT
wire              [8:0] thr_cmd;              // THRESH.CMD_THR
wire              [8:0] thr_rx;               // THRESH.RX_THR
wire              [7:0] irq_en;               // IRQ_EN
wire              [5:0] irq_sticky;           // IRQ_PEND[7:2]: DONE, CMD_OVF, RX_UDF, CMD_ERR, NACK, BUS_ERR (bit 0 = DONE)
wire              [7:0] irq_pend;             // IRQ_PEND read value

// Engine
wire                    e_valid;              // an entry is offered
wire                    e_valid_raw;          // the command FIFO holds an entry
wire             [11:0] e_head;               // {NACK_LAST, READ, STOP, START, DATA}
wire                    e_take;               // the engine takes it
wire                    core_busy;
wire                    core_st_idle;
wire                    core_owned;
wire                    core_stall;
wire                    core_drop;
wire                    core_scl;
wire                    core_sda;
wire                    ev_done;
wire                    ev_nack;
wire                    ev_cmd_err;
wire                    ev_bus_err;
wire                    rx_push;
wire              [7:0] rx_byte;
wire                    rx_room;

// Command path
wire              [8:0] cmd_level;            // entries in the command FIFO
wire    [CMD_FIFO_AW:0] cmd_lv;               // ... at the FIFO's width
wire                    cmd_full;
wire                    cmd_clr;              // flush, abort or bus error
wire                    cmd_push;             // CMD write, accepted
wire                    cmd_ovf;              // whole-word CMD write, FIFO full
wire                    irq_cmd_low;          // IRQ_PEND.CMD_LOW: command level <= CMD_THR

// Receive path
wire              [7:0] rx_head;              // receive FIFO head byte
wire              [8:0] rx_level;             // bytes in the receive FIFO
wire     [RX_FIFO_AW:0] rx_lv;                // ... at the FIFO's width
wire                    rx_full;
wire                    rx_valid_h;           // receive FIFO head holds a byte
wire                    rx_pop;               // RXDATA read pops
wire                    rx_udf;               // RXDATA read with the FIFO empty
wire                    irq_rx_high;          // IRQ_PEND.RX_HIGH: receive level >= RX_THR > 0

wire                    idle_now;             // STATUS.IDLE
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
wire                sel_timing0  = (acc_addr == REG_TIMING0   );
wire                sel_timing1  = (acc_addr == REG_TIMING1   );
wire                sel_timeout  = (acc_addr == REG_TIMEOUT   );
wire                sel_status   = (acc_addr == REG_STATUS    );
wire                sel_thresh   = (acc_addr == REG_THRESH    );
wire                sel_irq_en   = (acc_addr == REG_IRQ_EN    );
wire                sel_irq_set  = (acc_addr == REG_IRQ_EN_SET);
wire                sel_irq_clr  = (acc_addr == REG_IRQ_EN_CLR);
wire                sel_irq_pend = (acc_addr == REG_IRQ_PEND  );
wire                sel_cmd      = (acc_addr == REG_CMD       );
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

// CTRL: EN[0], DBG_POP[9]
wire          [1:0] ctrl_wm      = {wr_bits[9], wr_bits[0]} & {2{sel_ctrl}};
wire          [1:0] ctrl_n       = (ctrl & ~ctrl_wm) | ({pwdata_i[9], pwdata_i[0]} & ctrl_wm);

arv_ipdff #(.WIDTH(2), .ARST_EN(ARST_EN)) u_ctrl (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane[1:0] & sel_ctrl), .d_i(ctrl_n), .q_o(ctrl));

wire                ctrl_en      = ctrl[0];
wire                ctrl_dbg_pop = ctrl[1];

// TIMING0: SCL_LOW [15:0], SCL_HIGH [31:16]
wire         [31:0] timing0_wm   = wr_bits & {32{sel_timing0}};
wire         [31:0] timing0_n    = (timing0 & ~timing0_wm) | (pwdata_i & timing0_wm);

arv_ipdff #(.WIDTH(32), .RST_VAL(TIMING0_RST), .ARST_EN(ARST_EN)) u_timing0 (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane & sel_timing0), .d_i(timing0_n), .q_o(timing0));

// TIMING1: SDA_HOLD [15:0], FILT [19:16]
wire         [19:0] timing1_wm   = wr_bits[19:0] & {20{sel_timing1}};
wire         [19:0] timing1_n    = (timing1 & ~timing1_wm) | (pwdata_i[19:0] & timing1_wm);

arv_ipdff #(.WIDTH(20), .RST_VAL(TIMING1_RST), .ARST_EN(ARST_EN)) u_timing1 (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane[2:0] & sel_timing1), .d_i(timing1_n), .q_o(timing1));

// TIMEOUT: [15:0]
wire         [15:0] timeout_wm   = wr_bits[15:0] & {16{sel_timeout}};
wire         [15:0] timeout_n    = (timeout & ~timeout_wm) | (pwdata_i[15:0] & timeout_wm);

wire                timeout_we   = |wr_lane[1:0] & sel_timeout;

arv_ipdff #(.WIDTH(16), .ARST_EN(ARST_EN)) u_timeout (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(timeout_we), .d_i(timeout_n), .q_o(timeout));

// The engine reloads a running wait with the value after this edge
wire         [15:0] timeout_nx   = timeout_we ? timeout_n : timeout;

// THRESH: CMD_THR [8:0], RX_THR [24:16]
wire          [8:0] thr_cmd_nxt  = {wr_lane[1] ? pwdata_i[8]  : thr_cmd[8], wr_lane[0] ? pwdata_i[7:0]   : thr_cmd[7:0]};
wire          [8:0] thr_rx_nxt   = {wr_lane[3] ? pwdata_i[24] : thr_rx[8],  wr_lane[2] ? pwdata_i[23:16] : thr_rx[7:0]};

arv_ipdff #(.WIDTH(9), .ARST_EN(ARST_EN)) u_thr_cmd (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane[1:0] & sel_thresh), .d_i(thr_cmd_nxt), .q_o(thr_cmd));

arv_ipdff #(.WIDTH(9), .ARST_EN(ARST_EN)) u_thr_rx (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|wr_lane[3:2] & sel_thresh), .d_i(thr_rx_nxt), .q_o(thr_rx));

// IRQ_EN: one bit per IRQ_PEND bit; IRQ_EN_SET / IRQ_EN_CLR change the bits written 1
wire          [7:0] irq_wm       = wr_bits[7:0];
wire          [7:0] irq_en_nxt   = sel_irq_en  ? ((irq_en & ~irq_wm) | (pwdata_i[7:0] & irq_wm)) :
                                   sel_irq_set ? (irq_en |  (pwdata_i[7:0] & irq_wm)) :
                                                 (irq_en & ~(pwdata_i[7:0] & irq_wm));

arv_ipdff #(.WIDTH(8), .ARST_EN(ARST_EN)) u_irq_en (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(wr_lane[0] & (sel_irq_en | sel_irq_set | sel_irq_clr)),
    .d_i(irq_en_nxt), .q_o(irq_en));

// Actions (ACTION, write 1); a recovery is taken only while IDLE
wire                cmd_flush    = wr_lane[0] & sel_action & pwdata_i[0];
wire                rx_flush     = wr_lane[0] & sel_action & pwdata_i[1];
wire                abort        = wr_lane[0] & sel_action & pwdata_i[2];
wire                recover      = wr_lane[0] & sel_action & pwdata_i[3] & idle_now;


//=============================================================================
// 8)  BUS ENGINE
//=============================================================================

apb_i2c_core #(
    .ASYNC_RST_EN ( ASYNC_RST_EN )
) u_core (
    .clk_i        ( pclk_i               ),
    .rst_n_i      ( presetn_i            ),
    .scl_low_i    ( timing0[15:0]        ),
    .scl_high_i   ( timing0[31:16]       ),
    .sda_hold_i   ( timing1[15:0]        ),
    .filt_i       ( timing1[19:16]       ),
    .timeout_i    ( timeout_nx           ),
    .timeout_wr_i ( timeout_we           ),
    .run_i        ( ctrl_en              ),
    .e_valid_i    ( e_valid              ),
    .e_present_i  ( e_valid_raw          ),
    .e_entry_i    ( e_head               ),
    .e_take_o     ( e_take               ),
    .abort_i      ( abort                ),
    .recover_i    ( recover              ),
    .flush_i      ( cmd_flush            ),
    .rx_room_i    ( rx_room              ),
    .rx_push_o    ( rx_push              ),
    .rx_data_o    ( rx_byte              ),
    .done_o       ( ev_done              ),
    .nack_o       ( ev_nack              ),
    .cmd_err_o    ( ev_cmd_err           ),
    .bus_err_o    ( ev_bus_err           ),
    .busy_o       ( core_busy            ),
    .st_idle_o    ( core_st_idle         ),
    .owned_o      ( core_owned           ),
    .stall_o      ( core_stall           ),
    .drop_o       ( core_drop            ),
    .scl_o        ( core_scl             ),
    .sda_o        ( core_sda             ),
    .scl_i        ( scl_i                ),
    .sda_i        ( sda_i                ),
    .scl_pd_o     ( scl_pd_o             ),
    .sda_pd_o     ( sda_pd_o             )
);


//=============================================================================
// 9)  COMMAND PATH
//=============================================================================
// CMD takes whole words only (PSTRB = 4'hF; a sparse write pushes nothing and
// sets no flag); one finding the FIFO full is dropped (CMD_OVF). A flush, an
// abort or a bus error empties the FIFO.

wire                cmd_word_wr  = reg_wr & sel_cmd & (&pstrb_i);

assign cmd_push     =  cmd_word_wr & ~cmd_full;
assign cmd_ovf      =  cmd_word_wr &  cmd_full;
assign cmd_clr      =  cmd_flush | abort | ev_bus_err;
assign e_valid      =  e_valid_raw & ~(cmd_flush | abort);     // no entry is taken on a bus error's edge

apb_i2c_fifo #(.AW(CMD_FIFO_AW), .W(12), .ASYNC_RST_EN(ASYNC_RST_EN)) u_cmd_fifo (
    .clk_i   ( pclk_i            ),
    .rst_n_i ( presetn_i         ),
    .clr_i   ( cmd_clr           ),
    .push_i  ( cmd_push          ),
    .din_i   ( pwdata_i[11:0]    ),
    .pop_i   ( e_take            ),
    .head_o  ( e_head            ),
    .valid_o ( e_valid_raw       ),
    .full_o  ( cmd_full          ),
    .level_o ( cmd_lv            )
);

generate
    if (CMD_FIFO_AW == 8) begin : g_cmd_lv_full
        assign cmd_level = cmd_lv;
    end else begin : g_cmd_lv_pad
        assign cmd_level = {{(8-CMD_FIFO_AW){1'b0}}, cmd_lv};
    end
endgenerate

assign irq_cmd_low  =  (cmd_level <= thr_cmd);


//=============================================================================
// 10) RECEIVE PATH
//=============================================================================
// The engine starts a byte only with room for it and pushes nothing else in
// between. A read pops the head; a debugger read only peeks unless DBG_POP is
// set.

assign rx_room      =  ~rx_full;
assign rx_pop       =  reg_rd & sel_rxdata &  rx_valid_h & (~acc_dbg | ctrl_dbg_pop);
assign rx_udf       =  reg_rd & sel_rxdata & ~rx_valid_h & (~acc_dbg | ctrl_dbg_pop);

apb_i2c_fifo #(.AW(RX_FIFO_AW), .W(8), .ASYNC_RST_EN(ASYNC_RST_EN)) u_rx_fifo (
    .clk_i   ( pclk_i            ),
    .rst_n_i ( presetn_i         ),
    .clr_i   ( rx_flush          ),
    .push_i  ( rx_push           ),
    .din_i   ( rx_byte           ),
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


//=============================================================================
// 11) STATUS AND INTERRUPTS
//=============================================================================

assign idle_now     =  core_st_idle & (cmd_level == 9'h000);

// IRQ_PEND: CMD_LOW[0] and RX_HIGH[1] are live levels; DONE[2], CMD_OVF[3],
// RX_UDF[4], CMD_ERR[5], NACK[6] and BUS_ERR[7] are sticky, cleared by
// writing 1 (an event in the same cycle wins).
wire          [5:0] irq_set      = {ev_bus_err, ev_nack, ev_cmd_err, rx_udf, cmd_ovf, ev_done};
wire          [5:0] irq_w1c      = pwdata_i[7:2] & {6{wr_lane[0] & sel_irq_pend}};
wire          [5:0] irq_sticky_n = irq_set | (irq_sticky & ~irq_w1c);

arv_ipdff #(.WIDTH(6), .ARST_EN(ARST_EN)) u_irq_sticky (
    .clk_i(pclk_i), .rst_n_i(presetn_i), .en_i(|irq_set | |irq_w1c), .d_i(irq_sticky_n), .q_o(irq_sticky));

assign irq_pend     =  {irq_sticky, irq_rx_high, irq_cmd_low};
assign irq_o        =  |(irq_pend & irq_en);


//=============================================================================
// 12) READ MUX AND CLOCK REQUEST
//=============================================================================

assign status       =  {core_busy, idle_now, core_stall, core_owned, core_sda, core_scl, core_drop,
                        rx_level, 7'h00, cmd_level};

assign rd_mux       =  ({32{sel_info    }} & INFO_VAL                                            ) |
                       ({32{sel_ctrl    }} & {22'h000000, ctrl[1], 8'h00, ctrl[0]}               ) |
                       ({32{sel_timing0 }} & timing0                                             ) |
                       ({32{sel_timing1 }} & {12'h000, timing1}                                  ) |
                       ({32{sel_timeout }} & {16'h0000, timeout}                                 ) |
                       ({32{sel_status  }} & status                                              ) |
                       ({32{sel_thresh  }} & {7'h00, thr_rx, 7'h00, thr_cmd}                     ) |
                       ({32{sel_irq_en  }} & {24'h000000, irq_en}                                ) |
                       ({32{sel_irq_pend}} & {24'h000000, irq_pend}                              ) |
                       ({32{sel_rxdata  }} & {24'h000000, rx_head}                               ) |
                       ({32{sel_mdeleg  }} & mdeleg                                              );

assign prdata_o     =  rd_mux & {32{reg_rd}};

// The engine keeps its clock while it has work; an entry waiting at the head
// with the engine enabled requests it too
assign pclk_en_o    =  psel_i | core_busy | (e_valid_raw & ctrl_en);

wire          [1:0] pprot_unused   = pprot_i[2:1];
wire          [1:0] paddr_unused   = paddr_i[1:0];
wire          [3:0] pmaster_unused = pmaster_i & ~DBG_PMASTER_MASK;

endmodule // apb_i2c

`default_nettype wire
