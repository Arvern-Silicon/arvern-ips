//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    tb_apb_i2c
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : tb_apb_i2c.v
// Module Description : Block-level testbench for the apb_i2c IP.
//
//  Clocking (doc "Clock request"): pclk_i is free_clk (50 MHz) through an ICG
//  latch enabled by pclk_en_o ONLY (plus tb_pclk_force, 0 by default, and the
//  I2C_TB_FREE_CLK build that never gates), and during reset, as the SoC
//  reset generator requests every clock then.
//
//  Bus: each line is a wired AND of the pull-down requests of the IP, the two
//  targets and the bench (tb_scl_pull / tb_sda_pull, for spikes and stuck
//  lines), released to 1 after I2C_TB_TR ns (the pull-up's rise time) and
//  pulled to 0 after I2C_TB_TF ns (I2C_TB_TF_SCL for SCL, default the same).
//
//  Devices: two i2c_target models (addresses 0x50 and 0x68) and a passive
//  i2c_monitor that logs every condition and byte and checks the UM10204
//  minimum timings of the mode a test sets (tb_mode).
//
//  Always-on checks (after the first reset): pslverr_o low outside an ACCESS
//  cycle, prdata_o 0 outside a read ACCESS cycle, pready_o high, pclk_en_o
//  = psel_i | STATUS.BUSY | (an entry waiting & CTRL.EN), no output X. At the
//  end: no target protocol error and no monitor violation, unless the test
//  allows them (tb_allow_tgt_err / tb_allow_mon_err).
//----------------------------------------------------------------------------
`include "timescale.v"

`ifndef I2C_TB_CMD_FIFO_AW
 `define I2C_TB_CMD_FIFO_AW    3
`endif
`ifndef I2C_TB_RX_FIFO_AW
 `define I2C_TB_RX_FIFO_AW     3
`endif
`ifndef I2C_TB_ADDRW
 `define I2C_TB_ADDRW          7
`endif
`ifndef I2C_TB_MDELEG_RST
 `define I2C_TB_MDELEG_RST     271
`endif
`ifndef I2C_TB_DBG_MASK
 `define I2C_TB_DBG_MASK       8
`endif
`ifndef I2C_TB_ASYNC_RST_EN
 `define I2C_TB_ASYNC_RST_EN   1
`endif
`ifndef I2C_TB_FREE_CLK
 `define I2C_TB_FREE_CLK       0
`endif
`ifndef I2C_TB_TR
 `define I2C_TB_TR             100
`endif
`ifndef I2C_TB_TF
 `define I2C_TB_TF             10
`endif
`ifndef I2C_TB_TF_SCL
 `define I2C_TB_TF_SCL         `I2C_TB_TF
`endif

module  tb_apb_i2c;

//
// DUT parameters
//------------------------------
localparam            CMD_FIFO_AW   = `I2C_TB_CMD_FIFO_AW;
localparam            RX_FIFO_AW    = `I2C_TB_RX_FIFO_AW;
localparam            ADDRW         = `I2C_TB_ADDRW;
localparam      [8:0] MDELEG_RST    = `I2C_TB_MDELEG_RST;
localparam      [3:0] DBG_MASK      = `I2C_TB_DBG_MASK;
localparam            ASYNC_RST_EN  = `I2C_TB_ASYNC_RST_EN;
localparam            FREE_CLK      = `I2C_TB_FREE_CLK;
localparam            TR            = `I2C_TB_TR;
localparam            TF            = `I2C_TB_TF;
localparam            TF_SCL        = `I2C_TB_TF_SCL;      // SCL fall time (a more loaded SCL line)

// Derived constants
localparam            CMD_DEPTH     = 1 << CMD_FIFO_AW;
localparam            RX_DEPTH      = 1 << RX_FIFO_AW;
localparam     [31:0] INFO_VALUE    = {4'h1, 11'h0, (DBG_MASK != 4'h0), 8'h00, RX_FIFO_AW[3:0], CMD_FIFO_AW[3:0]};
localparam     [31:0] MDELEG_RST_WORD = {23'h0, MDELEG_RST[8], 4'h0, MDELEG_RST[3:0]};
localparam     [31:0] WIN_SIZE      = 32'h1 << ADDRW;

// Register map (doc "Register map")
localparam     [31:0] I2C_BASE      = 32'h00400000;
localparam     [31:0] R_INFO        = I2C_BASE + 32'h00;
localparam     [31:0] R_CTRL        = I2C_BASE + 32'h04;
localparam     [31:0] R_TIMING0     = I2C_BASE + 32'h10;
localparam     [31:0] R_TIMING1     = I2C_BASE + 32'h14;
localparam     [31:0] R_TIMEOUT     = I2C_BASE + 32'h18;
localparam     [31:0] R_STATUS      = I2C_BASE + 32'h1C;
localparam     [31:0] R_THRESH      = I2C_BASE + 32'h20;
localparam     [31:0] R_IRQ_EN      = I2C_BASE + 32'h24;
localparam     [31:0] R_IRQ_EN_SET  = I2C_BASE + 32'h28;
localparam     [31:0] R_IRQ_EN_CLR  = I2C_BASE + 32'h2C;
localparam     [31:0] R_IRQ_PEND    = I2C_BASE + 32'h30;
localparam     [31:0] R_CMD         = I2C_BASE + 32'h34;
localparam     [31:0] R_RXDATA      = I2C_BASE + 32'h38;
localparam     [31:0] R_ACTION      = I2C_BASE + 32'h3C;
localparam     [31:0] R_MDELEG      = I2C_BASE + 32'h60;

// CTRL fields
localparam     [31:0] C_EN          = 32'h001;
localparam     [31:0] C_DBG_POP     = 32'h200;

// Entry fields
localparam     [31:0] E_START       = 32'h100;
localparam     [31:0] E_STOP        = 32'h200;
localparam     [31:0] E_READ        = 32'h400;
localparam     [31:0] E_NACKL       = 32'h800;

// IRQ_PEND bits
localparam     [31:0] I_CMD_LOW     = 32'h01;
localparam     [31:0] I_RX_HIGH     = 32'h02;
localparam     [31:0] I_DONE        = 32'h04;
localparam     [31:0] I_CMD_OVF     = 32'h08;
localparam     [31:0] I_RX_UDF      = 32'h10;
localparam     [31:0] I_CMD_ERR     = 32'h20;
localparam     [31:0] I_NACK        = 32'h40;
localparam     [31:0] I_BUS_ERR     = 32'h80;

// STATUS bits
localparam     [31:0] S_DROP        = 32'h0200_0000;
localparam     [31:0] S_SCL         = 32'h0400_0000;
localparam     [31:0] S_SDA         = 32'h0800_0000;
localparam     [31:0] S_OWNED       = 32'h1000_0000;
localparam     [31:0] S_STALL       = 32'h2000_0000;
localparam     [31:0] S_IDLE        = 32'h4000_0000;
localparam     [31:0] S_BUSY        = 32'h8000_0000;

// ACTION bits
localparam     [31:0] A_CMD_FLUSH   = 32'h1;
localparam     [31:0] A_RX_FLUSH    = 32'h2;
localparam     [31:0] A_ABORT       = 32'h4;
localparam     [31:0] A_RECOVER     = 32'h8;

// Monitor event types
localparam      [1:0] EV_S          = 2'd0;
localparam      [1:0] EV_SR         = 2'd1;
localparam      [1:0] EV_P          = 2'd2;
localparam      [1:0] EV_B          = 2'd3;

// Target addresses
localparam      [6:0] T0            = 7'h50;
localparam      [6:0] T1            = 7'h68;

//
// Wire & Register definition
//------------------------------

// Clock / Reset
reg                   presetn;
reg                   free_clk;
wire                  pclk;                 // bus clock (after the ICG)
wire                  pclk_en;
reg                   tb_pclk_force = 1'b0; // test-controlled: keep pclk running regardless of pclk_en_o
reg                   pclk_en_latch;        // bus-clock ICG latch

// APB Completer Interface
reg                   psel;
reg                   penable;
reg       [ADDRW-1:0] paddr;
reg                   pwrite;
reg            [31:0] pwdata;
reg             [3:0] pstrb;
reg             [2:0] pprot;
reg                   psmode;
reg             [3:0] pmaster;
wire           [31:0] prdata;
wire                  pready;
wire                  pslverr;

// I2C
wire                  dut_scl_pd;
wire                  dut_sda_pd;
wire                  t0_scl_pd, t0_sda_pd, t1_scl_pd, t1_sda_pd;
reg                   tb_scl_pull = 1'b0;   // bench pull-downs: spikes, stuck lines
reg                   tb_sda_pull = 1'b0;
reg                   tb_scl_high = 1'b0;   // bench forces a line high (a pin not handed over, a broken pad)
reg                   tb_sda_high = 1'b0;
reg                   t0_en = 1'b1;
reg                   t1_en = 1'b1;
reg                   mon_en = 1'b1;
wire                  scl_pull = dut_scl_pd | t0_scl_pd | t1_scl_pd | tb_scl_pull;
wire                  sda_pull = dut_sda_pd | t0_sda_pd | t1_sda_pd | tb_sda_pull;
wire                  scl_rel_d;            // released for TR (after a release)
wire                  sda_rel_d;
wire                  scl_pull_d;           // pulled for TF (after a pull)
wire                  sda_pull_d;
wire                  scl;                  // line levels
wire                  sda;
wire           [31:0] t0_err, t0_wr, t0_rd, t1_err, t1_wr, t1_rd;
wire           [31:0] mon_err, mon_ev;
wire                  irq;

// Testbench variables
integer               tmp_seed;
integer               error = 0;
reg                   stimulus_done = 1'b0;
reg                   tb_rst_done = 1'b0;   // first reset completed
integer               free_cnt = 0;         // rising free_clk edges
reg                   tb_allow_tgt_err = 1'b0;
reg                   tb_allow_mon_err = 1'b0;
integer               tb_mode = -1;         // bus mode set by i2c_setup (-1: none)


//
// Include files
//------------------------------

// Verilog tasks & stimulus
`include "apb_tasks.v"
`include "stimulus.v"


//
// Generate Clock & Reset
//------------------------------

// Free running clock
initial
  begin
     free_clk  = 1'b0;
     forever
       begin
          #10;   // 50 MHz
          free_clk = ~free_clk;
       end
  end

// Bus clock: ICG latch transparent while the clock is low
always @(free_clk or pclk_en or tb_pclk_force or presetn)
  if (~free_clk)
    pclk_en_latch <= pclk_en | tb_pclk_force | ~presetn | (FREE_CLK != 0);
assign  pclk  =  (free_clk & pclk_en_latch);

// Reset generation
initial
  begin
     presetn       = 1'b1;
     #93;
     presetn       = 1'b0;
     #593;
     presetn       = 1'b1;
  end

initial
  begin
     tb_rst_done = 1'b0;
     wait (presetn === 1'b0);
     @(posedge presetn);
     tb_rst_done = 1'b1;
  end

always @(posedge free_clk)
  free_cnt = free_cnt + 1;

// Variables initialization
initial
  begin
     tmp_seed      = `SEED;
     tmp_seed      = $urandom(tmp_seed);
     error         = 0;
     stimulus_done = 0;
     tb_pclk_force = 0;
     free_cnt      = 0;

     psel    = 1'b0;
     penable = 1'b0;
     paddr   = {ADDRW{1'b0}};
     pwrite  = 1'b0;
     pwdata  = 32'h00000000;
     pstrb   = 4'h0;
     pprot   = 3'h0;
     psmode  = 1'b0;
     pmaster = 4'h0;
  end


//
// Bus lines: wired AND, rise time TR, fall time TF
//----------------------------------
// A line falls TF after any pull and rises TR after the last release: the
// delayed release is masked by the (TF-delayed) pull, so a pull arriving
// during the rise wins at once.
assign #(TR) scl_rel_d  = ~scl_pull;
assign #(TF_SCL) scl_pull_d = scl_pull;
assign       scl        = (scl_rel_d & ~scl_pull_d) | tb_scl_high;
assign #(TR) sda_rel_d  = ~sda_pull;
assign #(TF) sda_pull_d =  sda_pull;
assign       sda        = (sda_rel_d & ~sda_pull_d) | tb_sda_high;


//
// Devices
//----------------------------------
i2c_target #(.ADDR(T0)) u_tgt0 (
    .en_i      ( t0_en      ),
    .scl_i     ( scl        ),
    .sda_i     ( sda        ),
    .scl_pd_o  ( t0_scl_pd  ),
    .sda_pd_o  ( t0_sda_pd  ),
    .err_cnt_o ( t0_err     ),
    .wr_cnt_o  ( t0_wr      ),
    .rd_cnt_o  ( t0_rd      )
);

i2c_target #(.ADDR(T1)) u_tgt1 (
    .en_i      ( t1_en      ),
    .scl_i     ( scl        ),
    .sda_i     ( sda        ),
    .scl_pd_o  ( t1_scl_pd  ),
    .sda_pd_o  ( t1_sda_pd  ),
    .err_cnt_o ( t1_err     ),
    .wr_cnt_o  ( t1_wr      ),
    .rd_cnt_o  ( t1_rd      )
);

i2c_monitor u_mon (
    .en_i      ( mon_en     ),
    .scl_i     ( scl        ),
    .sda_i     ( sda        ),
    .err_cnt_o ( mon_err    ),
    .ev_cnt_o  ( mon_ev     )
);


//
// APB I2C INSTANCE
//----------------------------------
apb_i2c #(
    .CMD_FIFO_AW       ( CMD_FIFO_AW            ),
    .RX_FIFO_AW        ( RX_FIFO_AW             ),
    .ADDRW             ( ADDRW                  ),
    .MDELEG_RST        ( MDELEG_RST             ),
    .DBG_PMASTER_MASK  ( DBG_MASK               ),
    .ASYNC_RST_EN      ( ASYNC_RST_EN           )
) apb_i2c_inst0 (

// APB CLOCK & RESET
    .pclk_i            ( pclk                   ),
    .presetn_i         ( presetn                ),
    .pclk_en_o         ( pclk_en                ),

// APB INTERFACE
    .psel_i            ( psel                   ),
    .penable_i         ( penable                ),
    .paddr_i           ( paddr                  ),
    .pwrite_i          ( pwrite                 ),
    .pwdata_i          ( pwdata                 ),
    .pstrb_i           ( pstrb                  ),
    .pprot_i           ( pprot                  ),
    .psmode_i          ( psmode                 ),
    .pmaster_i         ( pmaster                ),
    .prdata_o          ( prdata                 ),
    .pready_o          ( pready                 ),
    .pslverr_o         ( pslverr                ),

// I2C
    .scl_i             ( scl                    ),
    .sda_i             ( sda                    ),
    .scl_pd_o          ( dut_scl_pd             ),
    .sda_pd_o          ( dut_sda_pd             ),

// INTERRUPT
    .irq_o             ( irq                    )
);


//
// Always-on checks
//----------------------------------

// PSLVERR only in an ACCESS cycle, PRDATA only in a read ACCESS cycle,
// PREADY always high, the clock request per its formula, no X on an output
// (doc "Ports", "Clock request").
wire tb_busy = apb_i2c_inst0.core_busy;
wire tb_head = apb_i2c_inst0.e_valid_raw;
wire tb_en   = apb_i2c_inst0.ctrl_en;
always @(negedge free_clk)
  if (tb_rst_done && (presetn === 1'b1))
    begin
       #1;                                   // after any change a task makes on this edge
       if (!(psel && penable) && (pslverr !== 1'b0))
         begin
            $display("ERROR: pslverr_o=%b outside an ACCESS cycle %t ns", pslverr, $time);
            error = error+1;
         end
       if (!(psel && penable && !pwrite) && (prdata !== 32'h0))
         begin
            $display("ERROR: prdata_o=0x%h outside a read ACCESS cycle %t ns", prdata, $time);
            error = error+1;
         end
       if (pready !== 1'b1)
         begin
            $display("ERROR: pready_o=%b %t ns", pready, $time);
            error = error+1;
         end
       if (pclk_en !== (psel | tb_busy | (tb_head & tb_en)))
         begin
            $display("ERROR: pclk_en_o=%b, expected %b (PSEL %b, BUSY %b, entry %b, EN %b) %t ns", pclk_en,
                     psel | tb_busy | (tb_head & tb_en), psel, tb_busy, tb_head, tb_en, $time);
            error = error+1;
         end
       if ((^{dut_scl_pd, dut_sda_pd, irq}) === 1'bx)
         begin
            $display("ERROR: X on scl_pd_o / sda_pd_o / irq_o: %b %b %b %t ns", dut_scl_pd, dut_sda_pd, irq, $time);
            error = error+1;
         end
    end


//
// Functional coverage: one flag per bin, reported at the end
//----------------------------------
reg cv_write = 0, cv_read = 0, cv_pslverr = 0, cv_strb_part = 0, cv_silent_drop = 0;
reg cv_s_admitted = 0, cv_u_admitted = 0, cv_pclk_off = 0, cv_reset_busy = 0;
reg cv_start = 0, cv_rstart = 0, cv_stop = 0, cv_wbyte = 0, cv_rbyte = 0, cv_rcount = 0;
reg cv_nack_addr = 0, cv_nack_data = 0, cv_drop = 0, cv_stretch = 0, cv_rx_stall = 0, cv_cmd_stall = 0;
reg cv_timeout_rise = 0, cv_timeout_free = 0, cv_recover = 0, cv_recover_fail = 0;
reg cv_abort_wait = 0, cv_abort_byte = 0, cv_abort_free = 0, cv_abort_read = 0;
reg cv_cmd_ovf = 0, cv_cmd_err = 0, cv_rx_udf = 0, cv_sparse = 0, cv_w1c_race = 0;
reg cv_dbg_peek = 0, cv_dbg_pop = 0, cv_cmd_low = 0, cv_rx_high = 0, cv_cmd_full = 0, cv_rx_full = 0;
reg cv_spike = 0, cv_sm = 0, cv_fm = 0, cv_fmp = 0, cv_en_off_owned = 0;

wire       cv_core_rise  = (apb_i2c_inst0.u_core.st == 3'd4);
wire       cv_core_free  = (apb_i2c_inst0.u_core.st == 3'd1);
integer    cv_rise_len = 0;

always @(posedge free_clk)
  if (tb_rst_done && (presetn === 1'b1))
    begin
       if (psel & penable & pwrite & apb_i2c_inst0.acc_allowed)   cv_write = 1;
       if (psel & penable & ~pwrite & apb_i2c_inst0.acc_allowed)  cv_read  = 1;
       if (psel & penable & pslverr)                              cv_pslverr = 1;
       if (psel & penable & pwrite & (pstrb != 4'hF) & (pstrb != 4'h0)) cv_strb_part = 1;
       if (psel & penable & ~apb_i2c_inst0.acc_allowed & ~pslverr) cv_silent_drop = 1;
       if (psel & penable & apb_i2c_inst0.acc_allowed & pprot[0] & psmode & ~apb_i2c_inst0.sel_mdeleg) cv_s_admitted = 1;
       if (psel & penable & apb_i2c_inst0.acc_allowed & ~pprot[0] & ~apb_i2c_inst0.sel_mdeleg) cv_u_admitted = 1;
       if (~pclk_en_latch)                                        cv_pclk_off = 1;
       if (apb_i2c_inst0.u_core.ev_done)                          cv_stop = 1;
       if (apb_i2c_inst0.u_core.ev_nack && (mon_ev >= 2))
         begin
            if (u_mon.ev_type[mon_ev-2] <= EV_SR) cv_nack_addr = 1;    // the byte after a START
            else                                  cv_nack_data = 1;
         end
       if (apb_i2c_inst0.core_drop & apb_i2c_inst0.e_take)        cv_drop = 1;
       if (apb_i2c_inst0.ev_cmd_err)                              cv_cmd_err = 1;
       if (apb_i2c_inst0.cmd_ovf)                                 cv_cmd_ovf = 1;
       if (apb_i2c_inst0.rx_udf)                                  cv_rx_udf = 1;
       if (apb_i2c_inst0.cmd_full)                                cv_cmd_full = 1;
       if (apb_i2c_inst0.rx_full)                                 cv_rx_full = 1;
       if (apb_i2c_inst0.core_stall & apb_i2c_inst0.u_core.cont)  cv_rx_stall = 1;
       if (apb_i2c_inst0.core_stall & ~apb_i2c_inst0.u_core.cont) cv_cmd_stall = 1;
       if (apb_i2c_inst0.core_stall & ~apb_i2c_inst0.ctrl_en)     cv_en_off_owned = 1;
       if (apb_i2c_inst0.u_core.rx_push_o & (apb_i2c_inst0.u_core.rcount != 8'h00)) cv_rcount = 1;
       if (apb_i2c_inst0.irq_cmd_low & apb_i2c_inst0.irq_en[0])   cv_cmd_low = 1;
       if (apb_i2c_inst0.irq_rx_high & apb_i2c_inst0.irq_en[1])   cv_rx_high = 1;
       if (|(apb_i2c_inst0.irq_set & apb_i2c_inst0.irq_w1c))      cv_w1c_race = 1;
       if (psel & penable & pwrite & apb_i2c_inst0.sel_cmd & (pstrb != 4'hF)) cv_sparse = 1;
       if (psel & penable & ~pwrite & apb_i2c_inst0.sel_rxdata & apb_i2c_inst0.acc_dbg & ~apb_i2c_inst0.ctrl_dbg_pop) cv_dbg_peek = 1;
       if (apb_i2c_inst0.rx_pop & apb_i2c_inst0.acc_dbg)          cv_dbg_pop = 1;
       if (apb_i2c_inst0.u_core.ev_bus_err & cv_core_rise & (apb_i2c_inst0.u_core.kind != 3'd6)) cv_timeout_rise = 1;
       if (apb_i2c_inst0.u_core.ev_bus_err & cv_core_free)        cv_timeout_free = 1;
       if (apb_i2c_inst0.u_core.ev_bus_err & ~cv_core_rise & ~cv_core_free) cv_recover_fail = 1;
       if (apb_i2c_inst0.recover)                                 cv_recover = 1;
       cv_rise_len = cv_core_rise ? (cv_rise_len + 1) : 0;
       if (cv_rise_len > 40)                                      cv_stretch = 1;
    end

always @(posedge free_clk)
  if (tb_rst_done && (presetn === 1'b1) && apb_i2c_inst0.abort)
    begin
       if (apb_i2c_inst0.u_core.st == 3'd6)                              cv_abort_wait = 1;
       if (apb_i2c_inst0.u_core.st == 3'd1)                              cv_abort_free = 1;
       if ((apb_i2c_inst0.u_core.st >= 3'd3) && (apb_i2c_inst0.u_core.st <= 3'd5) &&
           (apb_i2c_inst0.u_core.kind <= 3'd1))                          cv_abort_byte = 1;
       if (apb_i2c_inst0.u_core.cont)                                    cv_abort_read = 1;
    end

// A sticky cause raised in the cycle of its W1C stays set (doc "IRQ_PEND")
reg [5:0] tb_race = 6'h00;
always @(posedge pclk)
  if (tb_rst_done && (presetn === 1'b1))
    begin
       tb_race = apb_i2c_inst0.irq_set & apb_i2c_inst0.irq_w1c;
       #1;
       if ((apb_i2c_inst0.irq_sticky & tb_race) !== tb_race)
         begin
            $display("ERROR: a sticky cause raised in the cycle of its W1C was cleared (0x%h) %t ns", tb_race, $time);
            error = error+1;
         end
    end

// Conditions and bytes from the monitor log
always @(mon_ev)
  if (mon_ev != 0)
    case (u_mon.ev_type[mon_ev-1])
      EV_S  : cv_start  = 1;
      EV_SR : cv_rstart = 1;
      EV_B  : begin
                 cv_wbyte = 1;
                 if (apb_i2c_inst0.u_core.kind == 3'd3) cv_rbyte = 1;
              end
      default: ;
    endcase

always @(posedge apb_i2c_inst0.u_core.rx_push_o) cv_rbyte = 1;

task cover_report;
   begin
      if (cv_write)          $display("COVERAGE HIT: write");
      if (cv_read)           $display("COVERAGE HIT: read");
      if (cv_pslverr)        $display("COVERAGE HIT: pslverr");
      if (cv_strb_part)      $display("COVERAGE HIT: partial_strobe");
      if (cv_silent_drop)    $display("COVERAGE HIT: silent_drop");
      if (cv_s_admitted)     $display("COVERAGE HIT: smode_admitted");
      if (cv_u_admitted)     $display("COVERAGE HIT: umode_admitted");
      if (cv_pclk_off)       $display("COVERAGE HIT: pclk_gated");
      if (cv_reset_busy)     $display("COVERAGE HIT: reset_in_operation");
      if (cv_start)          $display("COVERAGE HIT: start");
      if (cv_rstart)         $display("COVERAGE HIT: repeated_start");
      if (cv_stop)           $display("COVERAGE HIT: stop");
      if (cv_wbyte)          $display("COVERAGE HIT: byte");
      if (cv_rbyte)          $display("COVERAGE HIT: read_byte");
      if (cv_rcount)         $display("COVERAGE HIT: read_count");
      if (cv_nack_addr)      $display("COVERAGE HIT: nack_addr");
      if (cv_nack_data)      $display("COVERAGE HIT: nack_data");
      if (cv_drop)           $display("COVERAGE HIT: nack_drop");
      if (cv_stretch)        $display("COVERAGE HIT: clock_stretch");
      if (cv_rx_stall)       $display("COVERAGE HIT: rx_stall");
      if (cv_cmd_stall)      $display("COVERAGE HIT: cmd_stall");
      if (cv_en_off_owned)   $display("COVERAGE HIT: en_cleared_owned");
      if (cv_timeout_rise)   $display("COVERAGE HIT: timeout_scl");
      if (cv_timeout_free)   $display("COVERAGE HIT: timeout_free");
      if (cv_recover)        $display("COVERAGE HIT: recover");
      if (cv_recover_fail)   $display("COVERAGE HIT: recover_fail");
      if (cv_abort_wait)     $display("COVERAGE HIT: abort_wait");
      if (cv_abort_byte)     $display("COVERAGE HIT: abort_byte");
      if (cv_abort_free)     $display("COVERAGE HIT: abort_free");
      if (cv_abort_read)     $display("COVERAGE HIT: abort_read");
      if (cv_cmd_ovf)        $display("COVERAGE HIT: cmd_ovf");
      if (cv_cmd_err)        $display("COVERAGE HIT: cmd_err");
      if (cv_rx_udf)         $display("COVERAGE HIT: rx_udf");
      if (cv_sparse)         $display("COVERAGE HIT: sparse_cmd");
      if (cv_w1c_race)       $display("COVERAGE HIT: w1c_event_race");
      if (cv_dbg_peek)       $display("COVERAGE HIT: dbg_peek");
      if (cv_dbg_pop)        $display("COVERAGE HIT: dbg_pop");
      if (cv_cmd_low)        $display("COVERAGE HIT: cmd_low_irq");
      if (cv_rx_high)        $display("COVERAGE HIT: rx_high_irq");
      if (cv_cmd_full)       $display("COVERAGE HIT: cmd_full");
      if (cv_rx_full)        $display("COVERAGE HIT: rx_full");
      if (cv_spike)          $display("COVERAGE HIT: spike_filtered");
      if (cv_sm)             $display("COVERAGE HIT: standard_mode");
      if (cv_fm)             $display("COVERAGE HIT: fast_mode");
      if (cv_fmp)            $display("COVERAGE HIT: fast_mode_plus");
   end
endtask


//
// Test helpers
//----------------------------------

// Expected admission and response of an access under the current MDELEG
// (doc "Access protection"): MDELEG itself is Machine-only; any other offset
// needs the privilege of WR_PRIV / RD_PRIV; a refusal is PSLVERR with RESP.
function admitted;
   input        wr_acc;
   input  [1:0] mode;
   input [31:0] addr;
   reg    [1:0] priv;
   begin
      priv = (mode == 2'b10) ? 2'b11 : (mode == 2'b11) ? 2'b01 : 2'b00;
      if (addr[ADDRW-1:2] == R_MDELEG[ADDRW-1:2])
        admitted = (priv == 2'b11);
      else
        admitted = wr_acc ? (priv >= apb_i2c_inst0.mdeleg_wr_priv) : (priv >= apb_i2c_inst0.mdeleg_rd_priv);
   end
endfunction

function exp_resp_of;
   input        wr_acc;
   input  [1:0] mode;
   input [31:0] addr;
   begin
      exp_resp_of = (~admitted(wr_acc, mode, addr) & apb_i2c_inst0.mdeleg_resp) ? 1'b1 : 1'b0;
   end
endfunction

// Wait for reset release plus n bus clocks
task wait_reset_done;
   input integer n;
   begin
      wait (tb_rst_done === 1'b1);
      repeat (n) @(posedge free_clk);
      #1;
   end
endtask

// Check a condition
task chk;
   input            cond;
   input [80*8-1:0] msg;
   begin
      if (!cond) tb_error(msg);
   end
endtask

// Program the bus timing of a mode at 50 MHz and enable the controller; mode
// 0 Sm, 1 Fm, 2 Fm+. The counts are the doc's example ("Timing counts"),
// SCL_LOW raised when the bench's edges need more data set-up time:
// SCL_LOW >= SDA_HOLD + (tSU;DAT + TR + TF) / 20 ns + 1.
task i2c_setup;
   input integer mode;
   integer       lo, hi, su, lmin;
   begin
      tb_mode = mode;
      u_mon.mode = mode;
      case (mode)
        0:       begin lo = 250; hi = 230; su = 250; cv_sm  = 1; end
        1:       begin lo = 70;  hi = 40;  su = 100; cv_fm  = 1; end
        default: begin lo = 26;  hi = 15;  su = 50;  cv_fmp = 1; end
      endcase
      lmin = 15 + (su + TR + TF + 19) / 20 + 1;
      if (lo < lmin) lo = lmin;
      wr(R_TIMING0, {hi[15:0], lo[15:0]});
      wr(R_TIMING1, {12'h000, 4'd3, 16'd15});
      wr(R_CTRL, C_EN);
   end
endtask

// Push one entry once the command FIFO has room (as the driver does)
task push;
   input [31:0] entry;
   begin
      while (apb_i2c_inst0.cmd_full)
        @(posedge free_clk);
      #1;
      wr(R_CMD, entry);
   end
endtask

// Wait (without bus traffic) until the controller sets DONE or BUS_ERR, or
// fail after max_us microseconds
task wait_done;
   input integer max_us;
   integer       n;
   begin
      n = 0;
      while (!(apb_i2c_inst0.irq_sticky[0] | apb_i2c_inst0.irq_sticky[5]) && (n < max_us * 50))
        begin
           @(posedge free_clk);
           n = n + 1;
        end
      repeat ((TR + TF + 100) / 20 + 1) @(posedge free_clk);  // the lines settle, the monitor decodes (50 ns)
      #1;
      if (n >= max_us * 50) tb_error("wait_done: no DONE or BUS_ERR in time");
   end
endtask

// Wait until STATUS.IDLE, or fail after max_us microseconds
task wait_idle;
   input integer max_us;
   integer       n;
   begin
      n = 0;
      while (!apb_i2c_inst0.idle_now && (n < max_us * 50))
        begin
           @(posedge free_clk);
           n = n + 1;
        end
      repeat ((TR + TF + 100) / 20 + 1) @(posedge free_clk);
      #1;
      if (n >= max_us * 50) tb_error("wait_idle: not idle in time");
   end
endtask

// Wait until the controller stalls (SCL held low), or fail after max_us
task wait_stall;
   input integer max_us;
   integer       n;
   begin
      n = 0;
      while (!apb_i2c_inst0.core_stall && (n < max_us * 50))
        begin
           @(posedge free_clk);
           n = n + 1;
        end
      repeat (5) @(posedge free_clk);
      #1;
      if (n >= max_us * 50) tb_error("wait_stall: no stall in time");
   end
endtask

// Push read entries for n bytes (at most 256 each), the last with STOP
task push_read;
   input integer n;
   integer       k;
   begin
      while (n > 0)
        begin
           k = (n > 256) ? 256 : n;
           n = n - k;
           push(E_READ | ((n == 0) ? E_STOP : 0) | (k - 1));
        end
   end
endtask

// Compare monitor event idx with an expected one
task exp_ev;
   input integer idx;
   input   [1:0] typ;
   input   [7:0] data;
   input         ack;
   begin
      if (idx >= mon_ev)
        begin
           $display("ERROR: monitor event %0d missing (only %0d logged) %t ns", idx, mon_ev, $time);
           error = error+1;
        end
      else if ((u_mon.ev_type[idx] !== typ) ||
               ((typ == EV_B) && ((u_mon.ev_data[idx] !== data) || (u_mon.ev_ack[idx] !== ack))))
        begin
           $display("ERROR: monitor event %0d: type %0d data 0x%h ack %b, expected type %0d data 0x%h ack %b %t ns",
                    idx, u_mon.ev_type[idx], u_mon.ev_data[idx], u_mon.ev_ack[idx], typ, data, ack, $time);
           error = error+1;
        end
   end
endtask

// Read STATUS and compare, ignoring SDA (a target may release it after the
// controller's clock stopped: doc "STATUS")
task stat_exp;
   input [31:0] v;
   reg   [31:0] r;
   begin
      rdv(R_STATUS, r);
      if ((r & ~S_SDA) !== (v & ~S_SDA))
        begin
           $display("ERROR: STATUS 0x%h, expected 0x%h (SDA ignored) %t ns", r, v, $time);
           error = error+1;
        end
   end
endtask

// Read one byte from RXDATA and compare
task rx_exp;
   input [7:0] b;
   begin
      rd(R_RXDATA, {24'h0, b});
   end
endtask

// Wait for a byte in the receive FIFO (max_us), then read and compare it
task rx_wait_exp;
   input [7:0]   b;
   input integer max_us;
   integer       n;
   begin
      n = 0;
      while (!apb_i2c_inst0.rx_valid_h && (n < max_us * 50))
        begin
           @(posedge free_clk);
           n = n + 1;
        end
      #1;
      if (n >= max_us * 50) tb_error("rx_wait_exp: no byte in time");
      rd(R_RXDATA, {24'h0, b});
   end
endtask

// End-of-test device checks
task mon_final;
   begin
      if (!tb_allow_tgt_err && ((t0_err != 0) || (t1_err != 0)))
        begin
           $display("ERROR: target protocol errors: tgt0 %0d, tgt1 %0d", t0_err, t1_err);
           error = error+1;
        end
      if (!tb_allow_mon_err && (mon_err != 0))
        begin
           $display("ERROR: %0d bus monitor violations", mon_err);
           error = error+1;
        end
   end
endtask


//
// Generate Waveform
//----------------------------------------
initial
  begin
   `ifdef NODUMP
   `else
     `ifdef VPD_FILE
        $vcdplusfile("tb_apb_i2c.vpd");
        $vcdpluson();
     `else
       `ifdef TRN_FILE
          $recordfile ("tb_apb_i2c.trn");
          $recordvars;
       `else
          $dumpfile("tb_apb_i2c.vcd");
          $dumpvars(0, tb_apb_i2c);
       `endif
     `endif
   `endif
  end

`ifdef ARV_COV_RESET_ZERO
// Coverage counts start once reset is released: the Verilator coverage flow starts
// every flop at 1 so the asynchronous resets see an edge, and the reset driving them
// to 0 would otherwise count as a toggle of every bit.
initial begin
    wait (presetn === 1'b0);
    @(posedge presetn);
    $c("Verilated::threadContextp()->coveragep()->zero();");
end
`endif


//
// End of simulation
//----------------------------------------

initial // Timeout
  begin
   `ifdef NO_TIMEOUT
   `else
     `ifdef VERY_LONG_TIMEOUT
       #2000000000;
     `else
     `ifdef LONG_TIMEOUT
       #200000000;
     `else
       #50000000;
     `endif
     `endif
       $display(" ===============================================");
       $display("|               SIMULATION FAILED               |");
       $display("|              (simulation Timeout)             |");
       $display(" ===============================================");
       $display("");
       tb_extra_report;
       $finish;
   `endif
  end

initial // Normal end of test
  begin
     @(posedge stimulus_done);
     mon_final;
     $display(" ===============================================");
     if (error!=0)
       begin
          $display("|               SIMULATION FAILED               |");
          $display("|     (some verilog stimulus checks failed)     |");
       end
     else
       begin
          $display("|               SIMULATION PASSED               |");
       end
     $display(" ===============================================");
     $display("");
     tb_extra_report;
     cover_report;
     $finish;
  end


//
// Tasks Definition
//------------------------------

   task tb_error;
      input [80*8-1:0] error_string;
      begin
         $display("ERROR: %0s %t ns", error_string, $time);
         error = error+1;
      end
   endtask

   task tb_skip;
      input [80*8-1:0] why;
      begin
         $display(" ===============================================");
         $display("|               SIMULATION SKIPPED              |");
         $display(" ===============================================");
         $display("  (%0s)", why);
         tb_extra_report;
         $finish;
      end
   endtask

   task tb_extra_report;
      begin
         $display("");
         $display("CONFIG: CMD_FIFO_AW=%0d RX_FIFO_AW=%0d ADDRW=%0d MDELEG_RST=9'h%03h DBG_MASK=4'h%h ASYNC_RST_EN=%0d FREE_CLK=%0d TR=%0d TF=%0d TF_SCL=%0d",
                  CMD_FIFO_AW, RX_FIFO_AW, ADDRW, MDELEG_RST, DBG_MASK, ASYNC_RST_EN, FREE_CLK, TR, TF, TF_SCL);
         $display("SIMULATION SEED: %d", `SEED);
         $display("");
      end
   endtask

endmodule
