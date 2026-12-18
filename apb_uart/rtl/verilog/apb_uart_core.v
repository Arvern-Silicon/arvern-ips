//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    apb_uart_core
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : apb_uart_core.v
// Module Description : Serial engine of apb_uart, independent of the APB port:
//                        + one fractional tick generator per direction, 16
//                          ticks per bit, DIV + FRAC/16 cycles per tick
//                        + transmitter: start, 5-8 data bits LSB first,
//                          parity, 1 or 2 stop bits, CTS gating, break and
//                          the mark after it
//                        + receiver: synchroniser (idle high), start edge,
//                          3-sample majority at ticks 7, 8 and 9 of each
//                          bit, framing / parity / break flags, receive
//                          timeout
//
// Tick generators: a tick ends after DIV cycles, or DIV + 1 when the 4-bit
// accumulator of FRAC carries, so 16 ticks last 16 * DIV + FRAC cycles. The
// transmitter's generator restarts with each character from idle, the
// receiver's at each start edge, so bit boundaries and sample points are
// placed to within one cycle.
//----------------------------------------------------------------------------
`default_nettype none

module  apb_uart_core #(
    parameter               ASYNC_RST_EN = 1        // Reset style: 1=async active-low reset, 0=synchronous reset
) (
    input  wire             clk_i,                  // clock (pclk_i of apb_uart)
    input  wire             rst_n_i,                // active-low reset, style per ASYNC_RST_EN

// Configuration
    input  wire      [15:0] div_i,                  // BAUD.DIV (0 acts as 1)
    input  wire       [3:0] frac_i,                 // BAUD.FRAC
    input  wire       [1:0] dbits_i,                // data bits - 5
    input  wire             par_en_i,               // parity bit
    input  wire             par_odd_i,              // odd parity
    input  wire             stop2_i,                // two stop bits
    input  wire             loopback_i,             // receiver on the transmitter's output
    input  wire             brk_i,                  // CTRL.BREAK
    input  wire             cts_en_i,               // start only while CTS is asserted
    input  wire             tx_en_i,                // CTRL.TX_EN
    input  wire             rx_en_i,                // CTRL.RX_EN
    input  wire       [7:0] rxto_i,                 // receive timeout in bit times (0 = none)

// Transmit FIFO head
    input  wire             tx_valid_i,             // a byte is at the head (masked by a flush in this cycle)
    input  wire       [7:0] tx_data_i,              // the byte
    output wire             tx_take_o,              // the head is taken (popped)

// Receive FIFO
    input  wire             rx_level_nz_i,          // the receive FIFO is not empty
    output wire             rx_ev_o,                // a character was received (push or overrun)
    output wire      [10:0] rx_entry_o,             // {BRK, PE, FE, data}
    output wire             rx_to_o,                // receive timeout event

// Events and status
    output wire             tx_done_o,              // a stop bit ended with nothing to send
    output wire             tx_active_o,            // a character, a break or its mark is being sent
    output wire             rx_active_o,            // a character is being received
    output wire             rx_line_o,              // synchronised receive line
    output wire             cts_n_o,                // synchronised CTS (rts_n_i with loopback)

// Lines
    output wire             tx_o,                   // serial output
    input  wire             rx_i,                   // serial input (asynchronous)
    input  wire             cts_n_i,                // clear to send (asynchronous)
    input  wire             rts_n_i                 // the block's own rts_n_o, for loopback
);


//=============================================================================
// 1)  PARAMETERS AND DECLARATIONS
//=============================================================================

// pragma translate_off
generate
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "apb_uart_core: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
endgenerate
// pragma translate_on

localparam              ARST_EN  = (ASYNC_RST_EN != 0);

// Transmitter states
localparam        [2:0] T_IDLE   = 3'd0,
                        T_START  = 3'd1,
                        T_DATA   = 3'd2,
                        T_PAR    = 3'd3,
                        T_STOP   = 3'd4,
                        T_BRK    = 3'd5,        // break: line held low
                        T_MARK   = 3'd6;        // one bit high after a break

// Receiver states
localparam        [2:0] R_IDLE   = 3'd0,
                        R_START  = 3'd1,
                        R_DATA   = 3'd2,
                        R_PAR    = 3'd3,
                        R_STOP   = 3'd4;

wire             [15:0] div_m1   = div_i - {15'h0000, (div_i != 16'h0000)};   // tick length - 1
wire              [2:0] nbits_m1 = {1'b0, dbits_i} + 3'd4;                     // data bits - 1


//=============================================================================
// 2)  TICK GENERATORS
//=============================================================================
// cnt counts down to 0 (the tick); the reload adds one cycle when the
// fraction accumulator carries.

wire             [15:0] t_cnt;
wire              [3:0] t_acc;
wire             [15:0] r_cnt;
wire              [3:0] r_acc;
wire                    t_restart;              // the transmitter starts from idle
wire                    r_restart;              // a start edge

wire                    t_tick   = (t_cnt == 16'h0000);
wire                    r_tick   = (r_cnt == 16'h0000);
wire              [4:0] t_sum    = {1'b0, t_acc} + {1'b0, frac_i};
wire              [4:0] r_sum    = {1'b0, r_acc} + {1'b0, frac_i};

// div_m1 is at most 0xFFFE, so the carry cycle still fits 16 bits
wire             [19:0] t_gen_n  = t_restart ? {div_m1, 4'h0} :
                                   t_tick    ? {div_m1 + {15'h0000, t_sum[4]}, t_sum[3:0]} :
                                               {t_cnt - 16'h0001, t_acc};
wire             [19:0] r_gen_n  = r_restart ? {div_m1, 4'h0} :
                                   r_tick    ? {div_m1 + {15'h0000, r_sum[4]}, r_sum[3:0]} :
                                               {r_cnt - 16'h0001, r_acc};

arv_ipdff #(.WIDTH(20), .ARST_EN(ARST_EN)) u_t_gen (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(t_gen_n), .q_o({t_cnt, t_acc}));

arv_ipdff #(.WIDTH(20), .ARST_EN(ARST_EN)) u_r_gen (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(r_gen_n), .q_o({r_cnt, r_acc}));


//=============================================================================
// 3)  INPUT SYNCHRONISERS
//=============================================================================
// Both inputs idle high: reset to 1 so leaving reset shows no edge.

wire                    tx_line;
wire                    rx_pin_s;
wire                    cts_pin_s;
wire                    rx_lb_s;                // loopback path, synchronised like the pin

arv_synchronizer #(.W(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_rx_sync (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .async_i(rx_i), .sync_o(rx_pin_s));

arv_synchronizer #(.W(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_cts_sync (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .async_i(cts_n_i), .sync_o(cts_pin_s));

// The loopback source is a flop of this clock domain: two flops match the
// pin's latency without a synchroniser
wire                    lb_q0;
arv_ipdff #(.WIDTH(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_lb0 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(tx_line), .q_o(lb_q0));
arv_ipdff #(.WIDTH(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_lb1 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(lb_q0), .q_o(rx_lb_s));

wire                    rx_s     = loopback_i ? rx_lb_s : rx_pin_s;
wire                    cts_s    = loopback_i ? rts_n_i : cts_pin_s;

// The previous sample counts for an edge only from the second clocked cycle
// after the receiver is enabled: the synchroniser may hold samples from before
// the clock was gated, and a line low at the enable must rise first
wire                    rx_en_q0;
wire                    rx_en_q1;
wire                    rx_en_q1_n = rx_en_q0 & rx_en_i;
wire                    rx_prev;
wire                    rx_prev_n = rx_s & rx_en_q1;

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rx_en_q0 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(rx_en_i), .q_o(rx_en_q0));
arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rx_en_q1 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(rx_en_q1_n), .q_o(rx_en_q1));
arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_rx_prev (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(rx_prev_n), .q_o(rx_prev));


//=============================================================================
// 4)  TRANSMITTER
//=============================================================================

wire              [2:0] t_st;
wire              [3:0] t_tk;                   // tick within the bit
wire              [2:0] t_bit;                  // data bit index / second stop bit
wire              [7:0] t_sh;                   // shift register
wire                    t_par;                  // parity accumulated

reg               [2:0] t_st_n;
reg               [3:0] t_tk_n;
reg               [2:0] t_bit_n;
reg               [7:0] t_sh_n;
reg                     t_par_n;
reg                     t_line_n;
reg                     t_take;
reg                     t_done;

wire                    t_go     = tx_en_i & tx_valid_i & ~brk_i & (~cts_en_i | ~cts_s);
wire                    t_bitend = t_tick & (t_tk == 4'hF);

always @(*) begin
    t_st_n   = t_st;
    t_tk_n   = t_tick ? (t_tk + 4'h1) : t_tk;
    t_bit_n  = t_bit;
    t_sh_n   = t_sh;
    t_par_n  = t_par;
    t_line_n = tx_line;
    t_take   = 1'b0;
    t_done   = 1'b0;

    case (t_st)
        T_IDLE: begin
            t_tk_n = 4'h0;
            if (brk_i) begin
                t_st_n   = T_BRK;
                t_line_n = 1'b0;
            end else if (t_go) begin
                t_take   = 1'b1;
                t_st_n   = T_START;
                t_sh_n   = tx_data_i;
                t_par_n  = par_odd_i;
                t_line_n = 1'b0;
            end
        end
        T_START: begin
            if (t_bitend) begin
                t_st_n   = T_DATA;
                t_bit_n  = 3'd0;
                t_line_n = t_sh[0];
                t_par_n  = t_par ^ t_sh[0];
            end
        end
        T_DATA: begin
            if (t_bitend) begin
                t_sh_n = {1'b0, t_sh[7:1]};
                if (t_bit == nbits_m1) begin
                    t_st_n   = par_en_i ? T_PAR : T_STOP;
                    t_line_n = par_en_i ? t_par : 1'b1;
                    t_bit_n  = 3'd0;
                end else begin
                    t_bit_n  = t_bit + 3'd1;
                    t_line_n = t_sh[1];
                    t_par_n  = t_par ^ t_sh[1];
                end
            end
        end
        T_PAR: begin
            if (t_bitend) begin
                t_st_n   = T_STOP;
                t_line_n = 1'b1;
            end
        end
        T_STOP: begin
            if (t_bitend) begin
                if (stop2_i & (t_bit == 3'd0)) begin
                    t_bit_n = 3'd1;
                end else begin
                    t_st_n  = T_IDLE;
                    t_done  = ~tx_valid_i;
                end
            end
        end
        T_BRK: begin
            t_tk_n = 4'h0;
            if (~brk_i) begin
                t_st_n   = T_MARK;
                t_line_n = 1'b1;
            end
        end
        default: begin                                             // T_MARK
            if (t_bitend)
                t_st_n = T_IDLE;
        end
    endcase
end

assign t_restart = (t_st == T_IDLE) | (t_st == T_BRK);

arv_ipdff #(.WIDTH(3), .ARST_EN(ARST_EN)) u_t_st (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(t_st_n), .q_o(t_st));

arv_ipdff #(.WIDTH(4), .ARST_EN(ARST_EN)) u_t_tk (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(t_tk_n), .q_o(t_tk));

arv_ipdff #(.WIDTH(12), .ARST_EN(ARST_EN)) u_t_dp (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i({t_bit_n, t_sh_n, t_par_n}), .q_o({t_bit, t_sh, t_par}));

arv_ipdff #(.WIDTH(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_t_line (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(t_line_n), .q_o(tx_line));


//=============================================================================
// 5)  RECEIVER
//=============================================================================

wire              [2:0] r_st;
wire              [3:0] r_tk;                   // tick within the bit
wire              [2:0] r_bit;                  // data bit index
wire              [7:0] r_sh;                   // shift register (bits enter at the top)
wire                    r_par;                  // parity accumulated
wire                    r_smp0;                 // sample at the 7th tick
wire                    r_smp1;                 // sample at the 8th tick
wire                    r_zero;                 // every bit so far was 0
wire             [11:0] r_idle;                 // ticks since the last stop bit
wire                    r_arm;                  // a timeout may still be reported

reg               [2:0] r_st_n;
reg               [3:0] r_tk_n;
reg               [2:0] r_bit_n;
reg               [7:0] r_sh_n;
reg                     r_par_n;
reg                     r_zero_n;
reg                     r_push;
reg                     r_fe;
reg                     r_pe;

wire                    r_fall   = rx_prev & ~rx_s;
wire                    r_vote   = (r_smp0 & r_smp1) | (r_smp0 & rx_s) | (r_smp1 & rx_s);
wire                    r_mid    = r_tick & (r_tk == 4'h8);         // the 9th tick: third sample, the bit is decided
wire                    r_bitend = r_tick & (r_tk == 4'hF);

// A start edge already seen at the stop bit's third sample (a fast sender)
// starts the next character at once, one tick into its start bit: the edge
// came within the last tick
wire                    r_early  = (r_st == R_STOP) & r_mid & r_vote & ~rx_s;

assign r_restart = rx_en_i & (((r_st == R_IDLE) & r_fall) | r_early);

always @(*) begin
    r_st_n   = r_st;
    r_tk_n   = r_tick ? (r_tk + 4'h1) : r_tk;
    r_bit_n  = r_bit;
    r_sh_n   = r_sh;
    r_par_n  = r_par;
    r_zero_n = r_zero;
    r_push   = 1'b0;
    r_fe     = 1'b0;
    r_pe     = 1'b0;

    if (~rx_en_i) begin
        r_st_n = R_IDLE;
        r_tk_n = 4'h0;
    end else begin
        case (r_st)
            R_IDLE: begin
                r_tk_n = 4'h0;
                if (r_fall)
                    r_st_n = R_START;
            end
            R_START: begin
                if (r_mid & r_vote) begin
                    r_st_n = R_IDLE;                               // a glitch, not a start bit
                end else if (r_bitend) begin
                    r_st_n   = R_DATA;
                    r_bit_n  = 3'd0;
                    r_par_n  = par_odd_i;
                    r_zero_n = 1'b1;
                end
            end
            R_DATA: begin
                if (r_mid) begin
                    r_sh_n   = {r_vote, r_sh[7:1]};
                    r_par_n  = r_par ^ r_vote;
                    r_zero_n = r_zero & ~r_vote;
                end
                if (r_bitend) begin
                    if (r_bit == nbits_m1)
                        r_st_n = par_en_i ? R_PAR : R_STOP;
                    r_bit_n = r_bit + 3'd1;
                end
            end
            R_PAR: begin
                if (r_mid) begin
                    r_par_n  = r_par ^ r_vote;
                    r_zero_n = r_zero & ~r_vote;
                end
                if (r_bitend)
                    r_st_n = R_STOP;
            end
            default: begin                                         // R_STOP
                if (r_mid) begin
                    r_push = 1'b1;
                    r_fe   = ~r_vote;
                    r_pe   = par_en_i & r_par & ~(r_zero & ~r_vote);   // a break carries FE and BRK only
                    r_st_n = r_early ? R_START : R_IDLE;
                    r_tk_n = {3'b000, r_early};
                end
            end
        endcase
    end
end

// Received byte, aligned to bit 0 for fewer than 8 data bits
wire              [7:0] r_data   = (dbits_i == 2'd3) ? r_sh :
                                   (dbits_i == 2'd2) ? {1'b0, r_sh[7:1]} :
                                   (dbits_i == 2'd1) ? {2'b00, r_sh[7:2]} :
                                                       {3'b000, r_sh[7:3]};
wire                    r_brk    = r_fe & r_zero;

arv_ipdff #(.WIDTH(3), .ARST_EN(ARST_EN)) u_r_st (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(r_st_n), .q_o(r_st));

arv_ipdff #(.WIDTH(4), .ARST_EN(ARST_EN)) u_r_tk (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(r_tk_n), .q_o(r_tk));

arv_ipdff #(.WIDTH(13), .ARST_EN(ARST_EN)) u_r_dp (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i({r_bit_n, r_sh_n, r_par_n, r_zero_n}), .q_o({r_bit, r_sh, r_par, r_zero}));

// Samples at the 7th and 8th ticks of the bit (r_tk counts the ticks before)
wire                    smp_en   = r_tick & ((r_tk == 4'h6) | (r_tk == 4'h7));

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_r_smp0 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(smp_en), .d_i(rx_s), .q_o(r_smp0));
arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_r_smp1 (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(smp_en), .d_i(r_smp0), .q_o(r_smp1));

// Receive timeout: ticks counted in idle since the last stop bit, reported
// once per pause while the FIFO holds an entry
wire             [11:0] to_lim   = {rxto_i, 4'h0};
wire                    to_hit   = r_arm & (rxto_i != 8'h00) & rx_level_nz_i & (r_idle >= to_lim);
wire                    r_idle_c = (r_st != R_IDLE) | ~rx_en_i;

wire             [11:0] r_idle_n = r_idle_c ? 12'h000 : (r_idle + 12'h001);
wire                    r_idle_e = r_idle_c | (r_tick & (r_idle != 12'hFFF));

arv_ipdff #(.WIDTH(12), .ARST_EN(ARST_EN)) u_r_idle (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(r_idle_e), .d_i(r_idle_n), .q_o(r_idle));

arv_ipdff #(.WIDTH(1), .ARST_EN(ARST_EN)) u_r_arm (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(r_push | to_hit | ~rx_en_i),
    .d_i(r_push), .q_o(r_arm));


//=============================================================================
// 6)  OUTPUTS
//=============================================================================

assign tx_take_o   = t_take;
assign tx_done_o   = t_done;
assign tx_active_o = (t_st != T_IDLE);
assign tx_o        = loopback_i | tx_line;

assign rx_ev_o     = r_push;
assign rx_entry_o  = {r_brk, r_pe, r_fe, r_data};
assign rx_to_o     = to_hit;
assign rx_active_o = (r_st != R_IDLE);
assign rx_line_o   = rx_s;
assign cts_n_o     = cts_s;

endmodule // apb_uart_core

`default_nettype wire
