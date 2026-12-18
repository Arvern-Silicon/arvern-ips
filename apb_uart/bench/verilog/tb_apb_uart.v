//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    tb_apb_uart
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : tb_apb_uart.v
// Module Description : Block-level testbench for the apb_uart IP.
//
//  Clocking (doc "Clock request"): pclk_i is free_clk (50 MHz) through an ICG
//  latch enabled by pclk_en_o ONLY (plus tb_pclk_force, 0 by default, and the
//  UART_TB_FREE_CLK build that never gates), and during reset, as the SoC
//  reset generator requests every clock then.
//
//  Lines: the DUT's uart_tx_o is the device's receive line, the device's
//  tx_o the DUT's uart_rx_i (the bench can hold it low: tb_rx_low); the
//  DUT's rts_n_o goes to the device, cts_n_i comes from the bench
//  (tb_cts_n, 0 by default).
//
//  Device (uart_dev.v): a UART partner that sends characters, errors, breaks
//  and glitches on request, and decodes and checks every character the DUT
//  sends (format, bit timing).
//
//  Always-on checks (after the first reset): pslverr_o low outside an ACCESS
//  cycle, prdata_o 0 outside a read ACCESS cycle, pready_o high, pclk_en_o
//  = psel_i | RX_EN | TX_ACTIVE | (a byte waiting & TX_EN), no output X. At
//  the end: no error seen by the device, unless the test allows it
//  (tb_allow_dev_err).
//----------------------------------------------------------------------------
`include "timescale.v"

`ifndef UART_TB_TX_FIFO_AW
 `define UART_TB_TX_FIFO_AW    4
`endif
`ifndef UART_TB_RX_FIFO_AW
 `define UART_TB_RX_FIFO_AW    4
`endif
`ifndef UART_TB_ADDRW
 `define UART_TB_ADDRW         7
`endif
`ifndef UART_TB_MDELEG_RST
 `define UART_TB_MDELEG_RST    271
`endif
`ifndef UART_TB_DBG_MASK
 `define UART_TB_DBG_MASK      8
`endif
`ifndef UART_TB_ASYNC_RST_EN
 `define UART_TB_ASYNC_RST_EN  1
`endif
`ifndef UART_TB_FREE_CLK
 `define UART_TB_FREE_CLK      0
`endif

module  tb_apb_uart;

//
// DUT parameters
//------------------------------
localparam            TX_FIFO_AW    = `UART_TB_TX_FIFO_AW;
localparam            RX_FIFO_AW    = `UART_TB_RX_FIFO_AW;
localparam            ADDRW         = `UART_TB_ADDRW;
localparam      [8:0] MDELEG_RST    = `UART_TB_MDELEG_RST;
localparam      [3:0] DBG_MASK      = `UART_TB_DBG_MASK;
localparam            ASYNC_RST_EN  = `UART_TB_ASYNC_RST_EN;
localparam            FREE_CLK      = `UART_TB_FREE_CLK;

// Derived constants
localparam            TX_DEPTH      = 1 << TX_FIFO_AW;
localparam            RX_DEPTH      = 1 << RX_FIFO_AW;
localparam     [31:0] INFO_VALUE    = {4'h1, 11'h0, (DBG_MASK != 4'h0), 8'h00, RX_FIFO_AW[3:0], TX_FIFO_AW[3:0]};
localparam     [31:0] MDELEG_RST_WORD = {23'h0, MDELEG_RST[8], 4'h0, MDELEG_RST[3:0]};
localparam     [31:0] WIN_SIZE      = 32'h1 << ADDRW;
localparam real       PCLK_NS       = 20.0;

// Register map (doc "Register map")
localparam     [31:0] UART_BASE     = 32'h00400000;
localparam     [31:0] R_INFO        = UART_BASE + 32'h00;
localparam     [31:0] R_CTRL        = UART_BASE + 32'h04;
localparam     [31:0] R_BAUD        = UART_BASE + 32'h10;
localparam     [31:0] R_RXTO        = UART_BASE + 32'h14;
localparam     [31:0] R_STATUS      = UART_BASE + 32'h1C;
localparam     [31:0] R_THRESH      = UART_BASE + 32'h20;
localparam     [31:0] R_IRQ_EN      = UART_BASE + 32'h24;
localparam     [31:0] R_IRQ_EN_SET  = UART_BASE + 32'h28;
localparam     [31:0] R_IRQ_EN_CLR  = UART_BASE + 32'h2C;
localparam     [31:0] R_IRQ_PEND    = UART_BASE + 32'h30;
localparam     [31:0] R_TXDATA      = UART_BASE + 32'h34;
localparam     [31:0] R_RXDATA      = UART_BASE + 32'h38;
localparam     [31:0] R_ACTION      = UART_BASE + 32'h3C;
localparam     [31:0] R_MDELEG      = UART_BASE + 32'h60;

// CTRL fields
localparam     [31:0] C_TX_EN       = 32'h001;
localparam     [31:0] C_RX_EN       = 32'h002;
localparam     [31:0] C_PAR_EN      = 32'h010;
localparam     [31:0] C_PAR_ODD     = 32'h020;
localparam     [31:0] C_STOP2       = 32'h040;
localparam     [31:0] C_LOOPBACK    = 32'h080;
localparam     [31:0] C_BREAK       = 32'h100;
localparam     [31:0] C_DBG_POP     = 32'h200;
localparam     [31:0] C_CTS_EN      = 32'h400;
localparam     [31:0] C_RTS_EN      = 32'h800;

// IRQ_PEND bits
localparam     [31:0] I_TX_LOW      = 32'h001;
localparam     [31:0] I_RX_HIGH     = 32'h002;
localparam     [31:0] I_TX_DONE     = 32'h004;
localparam     [31:0] I_TX_OVF      = 32'h008;
localparam     [31:0] I_RX_UDF      = 32'h010;
localparam     [31:0] I_RX_OVR      = 32'h020;
localparam     [31:0] I_RX_ERR      = 32'h040;
localparam     [31:0] I_BREAK       = 32'h080;
localparam     [31:0] I_RX_TO       = 32'h100;

// RXDATA flags
localparam     [31:0] D_FE          = 32'h100;
localparam     [31:0] D_PE          = 32'h200;
localparam     [31:0] D_BRK         = 32'h400;

// STATUS bits
localparam     [31:0] S_RX_LINE     = 32'h0200_0000;
localparam     [31:0] S_CTS_N       = 32'h0400_0000;
localparam     [31:0] S_RTS_N       = 32'h0800_0000;
localparam     [31:0] S_RX_ACTIVE   = 32'h1000_0000;
localparam     [31:0] S_TX_ACTIVE   = 32'h2000_0000;
localparam     [31:0] S_TX_IDLE     = 32'h4000_0000;
localparam     [31:0] S_BUSY        = 32'h8000_0000;

// ACTION bits
localparam     [31:0] A_TX_FLUSH    = 32'h1;
localparam     [31:0] A_RX_FLUSH    = 32'h2;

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

// UART
wire                  dut_tx;
wire                  dut_rx;
wire                  dut_rts_n;
reg                   tb_cts_n = 1'b0;      // bench-driven CTS
reg                   tb_rx_low = 1'b0;     // bench holds the receive line low
reg                   dev_en = 1'b1;
wire                  dev_tx;
wire           [31:0] dev_err, dev_rx_cnt;
wire                  irq;

assign dut_rx = dev_tx & ~tb_rx_low;

// Testbench variables
integer               tmp_seed;
integer               error = 0;
reg                   stimulus_done = 1'b0;
reg                   tb_rst_done = 1'b0;   // first reset completed
integer               free_cnt = 0;         // rising free_clk edges
reg                   tb_allow_dev_err = 1'b0;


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
// Device
//----------------------------------
uart_dev u_dev (
    .en_i      ( dev_en     ),
    .rx_i      ( dut_tx     ),
    .tx_o      ( dev_tx     ),
    .rts_n_i   ( dut_rts_n  ),
    .err_cnt_o ( dev_err    ),
    .rx_cnt_o  ( dev_rx_cnt )
);


//
// APB UART INSTANCE
//----------------------------------
apb_uart #(
    .TX_FIFO_AW        ( TX_FIFO_AW             ),
    .RX_FIFO_AW        ( RX_FIFO_AW             ),
    .ADDRW             ( ADDRW                  ),
    .MDELEG_RST        ( MDELEG_RST             ),
    .DBG_PMASTER_MASK  ( DBG_MASK               ),
    .ASYNC_RST_EN      ( ASYNC_RST_EN           )
) apb_uart_inst0 (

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

// UART
    .uart_tx_o         ( dut_tx                 ),
    .uart_rx_i         ( dut_rx                 ),
    .cts_n_i           ( tb_cts_n               ),
    .rts_n_o           ( dut_rts_n              ),

// INTERRUPT
    .irq_o             ( irq                    )
);


//
// Always-on checks
//----------------------------------
wire tb_busy = apb_uart_inst0.ctrl_rx_en | apb_uart_inst0.tx_active |
               (apb_uart_inst0.tx_valid_raw & apb_uart_inst0.ctrl_tx_en) | apb_uart_inst0.ctrl[8];
always @(negedge free_clk)
  if (tb_rst_done && (presetn === 1'b1))
    begin
       #1;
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
       if (pclk_en !== (psel | tb_busy))
         begin
            $display("ERROR: pclk_en_o=%b, expected %b (PSEL %b, BUSY %b) %t ns", pclk_en, psel | tb_busy, psel, tb_busy, $time);
            error = error+1;
         end
       if ((^{dut_tx, dut_rts_n, irq}) === 1'bx)
         begin
            $display("ERROR: X on uart_tx_o / rts_n_o / irq_o: %b %b %b %t ns", dut_tx, dut_rts_n, irq, $time);
            error = error+1;
         end
    end

// A sticky cause raised in the cycle of its W1C stays set (doc "IRQ_PEND")
reg [6:0] tb_race = 7'h00;
always @(posedge pclk)
  if (tb_rst_done && (presetn === 1'b1))
    begin
       tb_race = apb_uart_inst0.irq_set & apb_uart_inst0.irq_w1c;
       #1;
       if ((apb_uart_inst0.irq_sticky & tb_race) !== tb_race)
         begin
            $display("ERROR: a sticky cause raised in the cycle of its W1C was cleared (0x%h) %t ns", tb_race, $time);
            error = error+1;
         end
    end


//
// Functional coverage: one flag per bin, reported at the end
//----------------------------------
reg cv_write = 0, cv_read = 0, cv_pslverr = 0, cv_strb_part = 0, cv_silent_drop = 0;
reg cv_s_admitted = 0, cv_u_admitted = 0, cv_pclk_off = 0, cv_reset_busy = 0;
reg cv_tx_char = 0, cv_rx_char = 0, cv_par_even = 0, cv_par_odd = 0, cv_stop2 = 0, cv_frac = 0;
reg [3:0] cv_dbits_tx = 0, cv_dbits_rx = 0;
reg cv_fe = 0, cv_pe = 0, cv_brk_rx = 0, cv_brk_tx = 0, cv_rx_ovr = 0, cv_tx_ovf = 0, cv_rx_udf = 0;
reg cv_rx_to = 0, cv_glitch = 0, cv_cts_hold = 0, cv_rts_stop = 0, cv_loopback = 0, cv_dbg_peek = 0;
reg cv_dbg_pop = 0, cv_tx_low = 0, cv_rx_high = 0, cv_tx_done = 0, cv_w1c_race = 0, cv_tx_full = 0;
reg cv_rx_full = 0, cv_sparse = 0, cv_b2b = 0, cv_rx_dis_mid = 0;
reg tb_stop_end = 1'b0;                     // the previous edge ended a stop bit

always @(posedge free_clk)
  if (tb_rst_done && (presetn === 1'b1))
    begin
       if (psel & penable & pwrite & apb_uart_inst0.acc_allowed)   cv_write = 1;
       if (psel & penable & ~pwrite & apb_uart_inst0.acc_allowed)  cv_read  = 1;
       if (psel & penable & pslverr)                               cv_pslverr = 1;
       if (psel & penable & pwrite & (pstrb != 4'hF) & (pstrb != 4'h0)) cv_strb_part = 1;
       if (psel & penable & ~apb_uart_inst0.acc_allowed & ~pslverr) cv_silent_drop = 1;
       if (psel & penable & apb_uart_inst0.acc_allowed & pprot[0] & psmode & ~apb_uart_inst0.sel_mdeleg) cv_s_admitted = 1;
       if (psel & penable & apb_uart_inst0.acc_allowed & ~pprot[0] & ~apb_uart_inst0.sel_mdeleg) cv_u_admitted = 1;
       if (~pclk_en_latch)                                         cv_pclk_off = 1;
       if (apb_uart_inst0.tx_take)
         begin
            cv_tx_char = 1;
            cv_dbits_tx[apb_uart_inst0.ctrl[3:2]] = 1'b1;
            if (apb_uart_inst0.ctrl[4] & ~apb_uart_inst0.ctrl[5]) cv_par_even = 1;
            if (apb_uart_inst0.ctrl[4] &  apb_uart_inst0.ctrl[5]) cv_par_odd = 1;
            if (apb_uart_inst0.ctrl[6])                           cv_stop2 = 1;
            if (apb_uart_inst0.baud[3:0] != 4'h0)                 cv_frac = 1;
            if (tb_stop_end)                                      cv_b2b = 1;
         end
       if (apb_uart_inst0.rx_ev)
         begin
            cv_rx_char = 1;
            cv_dbits_rx[apb_uart_inst0.ctrl[3:2]] = 1'b1;
            if (apb_uart_inst0.rx_entry[8] & ~apb_uart_inst0.rx_entry[10]) cv_fe = 1;
            if (apb_uart_inst0.rx_entry[9])                       cv_pe = 1;
            if (apb_uart_inst0.rx_entry[10])                      cv_brk_rx = 1;
         end
       if (apb_uart_inst0.u_core.t_st == 3'd5)                    cv_brk_tx = 1;
       if (apb_uart_inst0.rx_ovr)                                 cv_rx_ovr = 1;
       if (apb_uart_inst0.tx_ovf)                                 cv_tx_ovf = 1;
       if (apb_uart_inst0.rx_udf)                                 cv_rx_udf = 1;
       if (apb_uart_inst0.rx_to)                                  cv_rx_to = 1;
       if ((apb_uart_inst0.u_core.r_st == 3'd1) && apb_uart_inst0.u_core.r_mid && apb_uart_inst0.u_core.r_vote) cv_glitch = 1;
       if ((apb_uart_inst0.u_core.t_st == 3'd0) && apb_uart_inst0.ctrl_tx_en && apb_uart_inst0.tx_valid_raw &&
           apb_uart_inst0.ctrl[10] && apb_uart_inst0.cts_s)       cv_cts_hold = 1;
       if (apb_uart_inst0.ctrl_rx_en && apb_uart_inst0.ctrl_rts_en && dut_rts_n) cv_rts_stop = 1;
       if (apb_uart_inst0.ctrl[7] && apb_uart_inst0.rx_ev)        cv_loopback = 1;
       if (apb_uart_inst0.tx_done)                                cv_tx_done = 1;
       if (|(apb_uart_inst0.irq_set & apb_uart_inst0.irq_w1c))    cv_w1c_race = 1;
       if (apb_uart_inst0.tx_full)                                cv_tx_full = 1;
       if (apb_uart_inst0.rx_full)                                cv_rx_full = 1;
       if (apb_uart_inst0.irq_tx_low & apb_uart_inst0.irq_en[0])  cv_tx_low = 1;
       if (apb_uart_inst0.irq_rx_high & apb_uart_inst0.irq_en[1]) cv_rx_high = 1;
       if (psel & penable & pwrite & apb_uart_inst0.sel_txdata & ~pstrb[0]) cv_sparse = 1;
       if (psel & penable & ~pwrite & apb_uart_inst0.sel_rxdata & apb_uart_inst0.acc_dbg & ~apb_uart_inst0.ctrl_dbg_pop) cv_dbg_peek = 1;
       if (apb_uart_inst0.rx_pop & apb_uart_inst0.acc_dbg)        cv_dbg_pop = 1;
       if (apb_uart_inst0.ctrl_we & ~apb_uart_inst0.ctrl_n[1] & apb_uart_inst0.ctrl_rx_en &
           apb_uart_inst0.rx_active)                              cv_rx_dis_mid = 1;
       tb_stop_end = (apb_uart_inst0.u_core.t_st == 3'd4) && (apb_uart_inst0.u_core.t_st_n == 3'd0);
    end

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
      if (cv_tx_char)        $display("COVERAGE HIT: tx_char");
      if (cv_rx_char)        $display("COVERAGE HIT: rx_char");
      if (cv_dbits_tx[0])    $display("COVERAGE HIT: tx_5bits");
      if (cv_dbits_tx[1])    $display("COVERAGE HIT: tx_6bits");
      if (cv_dbits_tx[2])    $display("COVERAGE HIT: tx_7bits");
      if (cv_dbits_tx[3])    $display("COVERAGE HIT: tx_8bits");
      if (cv_dbits_rx[0])    $display("COVERAGE HIT: rx_5bits");
      if (cv_dbits_rx[1])    $display("COVERAGE HIT: rx_6bits");
      if (cv_dbits_rx[2])    $display("COVERAGE HIT: rx_7bits");
      if (cv_dbits_rx[3])    $display("COVERAGE HIT: rx_8bits");
      if (cv_par_even)       $display("COVERAGE HIT: parity_even");
      if (cv_par_odd)        $display("COVERAGE HIT: parity_odd");
      if (cv_stop2)          $display("COVERAGE HIT: stop2");
      if (cv_frac)           $display("COVERAGE HIT: frac_baud");
      if (cv_b2b)            $display("COVERAGE HIT: back_to_back");
      if (cv_fe)             $display("COVERAGE HIT: framing_error");
      if (cv_pe)             $display("COVERAGE HIT: parity_error");
      if (cv_brk_rx)         $display("COVERAGE HIT: break_rx");
      if (cv_brk_tx)         $display("COVERAGE HIT: break_tx");
      if (cv_rx_ovr)         $display("COVERAGE HIT: rx_overrun");
      if (cv_tx_ovf)         $display("COVERAGE HIT: tx_ovf");
      if (cv_rx_udf)         $display("COVERAGE HIT: rx_udf");
      if (cv_rx_to)          $display("COVERAGE HIT: rx_timeout");
      if (cv_glitch)         $display("COVERAGE HIT: false_start");
      if (cv_cts_hold)       $display("COVERAGE HIT: cts_hold");
      if (cv_rts_stop)       $display("COVERAGE HIT: rts_stop");
      if (cv_loopback)       $display("COVERAGE HIT: loopback");
      if (cv_dbg_peek)       $display("COVERAGE HIT: dbg_peek");
      if (cv_dbg_pop)        $display("COVERAGE HIT: dbg_pop");
      if (cv_tx_low)         $display("COVERAGE HIT: tx_low_irq");
      if (cv_rx_high)        $display("COVERAGE HIT: rx_high_irq");
      if (cv_tx_done)        $display("COVERAGE HIT: tx_done");
      if (cv_w1c_race)       $display("COVERAGE HIT: w1c_event_race");
      if (cv_tx_full)        $display("COVERAGE HIT: tx_full");
      if (cv_rx_full)        $display("COVERAGE HIT: rx_full");
      if (cv_sparse)         $display("COVERAGE HIT: sparse_txdata");
      if (cv_rx_dis_mid)     $display("COVERAGE HIT: rx_disabled_mid_char");
   end
endtask


//
// Test helpers
//----------------------------------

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
        admitted = wr_acc ? (priv >= apb_uart_inst0.mdeleg_wr_priv) : (priv >= apb_uart_inst0.mdeleg_rd_priv);
   end
endfunction

function exp_resp_of;
   input        wr_acc;
   input  [1:0] mode;
   input [31:0] addr;
   begin
      exp_resp_of = (~admitted(wr_acc, mode, addr) & apb_uart_inst0.mdeleg_resp) ? 1'b1 : 1'b0;
   end
endfunction

task wait_reset_done;
   input integer n;
   begin
      wait (tb_rst_done === 1'b1);
      repeat (n) @(posedge free_clk);
      #1;
   end
endtask

task chk;
   input            cond;
   input [80*8-1:0] msg;
   begin
      if (!cond) tb_error(msg);
   end
endtask

// Configure both ends: the BAUD value (bit period in pclk cycles), the frame
// (dbits 5-8, parity enable / odd, two stop bits) and CTRL's other bits
task uart_setup;
   input [19:0] bval;
   input integer dbits;
   input        pen;
   input        podd;
   input        st2;
   input [31:0] extra;                      // further CTRL bits (TX_EN, RX_EN, ...)
   begin
      wr(R_BAUD, {12'h000, bval});
      wr(R_CTRL, extra | ((dbits - 5) << 2) | (pen ? C_PAR_EN : 0) | (podd ? C_PAR_ODD : 0) | (st2 ? C_STOP2 : 0));
      u_dev.tx_bit_ns = bval * PCLK_NS;
      u_dev.rx_bit_ns = bval * PCLK_NS;
      u_dev.dbits     = dbits;
      u_dev.par_en    = pen;
      u_dev.par_odd   = podd;
      u_dev.stop2     = st2;
      u_dev.tol_frac  = (2.0 / bval > 0.02) ? (2.0 / bval) : 0.02;   // one cycle of FRAC jitter per edge
   end
endtask

// Wait (without bus traffic) for n entries in the receive FIFO, or fail
task wait_rx_lvl;
   input integer n;
   input integer max_us;
   integer       k;
   begin
      k = 0;
      while ((apb_uart_inst0.rx_level < n) && (k < max_us * 50))
        begin
           @(posedge free_clk);
           k = k + 1;
        end
      #1;
      if (k >= max_us * 50) tb_error("wait_rx_lvl: entries missing");
   end
endtask

// Wait until the transmitter is idle (FIFO empty, nothing being sent), or fail
task wait_tx_idle;
   input integer max_us;
   integer       k;
   begin
      k = 0;
      while ((apb_uart_inst0.tx_active | apb_uart_inst0.tx_valid_raw) && (k < max_us * 50))
        begin
           @(posedge free_clk);
           k = k + 1;
        end
      repeat (2) @(posedge free_clk);
      #1;
      if (k >= max_us * 50) tb_error("wait_tx_idle: still sending");
   end
endtask

// Pop one entry and compare it
task rx_exp;
   input [10:0] e;
   begin
      rd(R_RXDATA, {21'h0, e});
   end
endtask

// Compare the device's received character idx
task dev_exp;
   input integer idx;
   input   [7:0] d;
   begin
      if (idx >= dev_rx_cnt)
        begin
           $display("ERROR: device character %0d missing (%0d received) %t ns", idx, dev_rx_cnt, $time);
           error = error+1;
        end
      else if ((u_dev.rx_data[idx] !== d) || u_dev.rx_fe[idx] || u_dev.rx_pe[idx])
        begin
           $display("ERROR: device character %0d: 0x%h fe %b pe %b, expected 0x%h %t ns",
                    idx, u_dev.rx_data[idx], u_dev.rx_fe[idx], u_dev.rx_pe[idx], d, $time);
           error = error+1;
        end
   end
endtask

// End-of-test device checks
task mon_final;
   begin
      if (!tb_allow_dev_err && (dev_err != 0))
        begin
           $display("ERROR: %0d errors seen by the UART device", dev_err);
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
        $vcdplusfile("tb_apb_uart.vpd");
        $vcdpluson();
     `else
       `ifdef TRN_FILE
          $recordfile ("tb_apb_uart.trn");
          $recordvars;
       `else
          $dumpfile("tb_apb_uart.vcd");
          $dumpvars(0, tb_apb_uart);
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
         $display("CONFIG: TX_FIFO_AW=%0d RX_FIFO_AW=%0d ADDRW=%0d MDELEG_RST=9'h%03h DBG_MASK=4'h%h ASYNC_RST_EN=%0d FREE_CLK=%0d",
                  TX_FIFO_AW, RX_FIFO_AW, ADDRW, MDELEG_RST, DBG_MASK, ASYNC_RST_EN, FREE_CLK);
         $display("SIMULATION SEED: %d", `SEED);
         $display("");
      end
   endtask

endmodule
