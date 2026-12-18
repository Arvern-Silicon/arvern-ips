//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    apb_i2c_core
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : apb_i2c_core.v
// Module Description : Bus engine of apb_i2c, independent of the APB port:
//                        + input stage: synchroniser (idle high) and spike
//                          filter per line
//                        + bit slots: SCL low phase (SDA set after the hold
//                          count), release, wait for SCL seen high (clock
//                          stretching, timeout), high count, action
//                        + START, repeated START, STOP, byte write with
//                          acknowledge check, byte read with ACK / NACK
//                        + not-acknowledge drop, abort, bus recovery
//
// A bit slot starts on the edge that pulls SCL low (S_LOW, cnt = 0). SDA takes
// the slot's value on the edge where cnt reaches SDA_HOLD - 1; SCL is released
// once cnt has reached SCL_LOW - 1, SDA is set and the pull is seen low. The
// high count starts on the edge that sees SCL high (S_HIGH) and ends after
// SCL_HIGH cycles (SCL_LOW for the set-up of a repeated START): there the slot
// samples SDA and pulls SCL low for the next slot, or ends in S_WAIT with SCL
// held low. A count of 0 acts as 1. A recovery clocks SCL at least once and
// decides on the SDA sampled at the end of each clock: with the clock gated
// the input stage holds old samples, so no decision is taken from idle.
//----------------------------------------------------------------------------
`default_nettype none

module  apb_i2c_core #(
    parameter               ASYNC_RST_EN = 1        // Reset style: 1=async active-low reset, 0=synchronous reset
) (
    input  wire             clk_i,                  // clock (pclk_i of apb_i2c)
    input  wire             rst_n_i,                // active-low reset, style per ASYNC_RST_EN

// Timing
    input  wire      [15:0] scl_low_i,              // SCL_LOW
    input  wire      [15:0] scl_high_i,             // SCL_HIGH
    input  wire      [15:0] sda_hold_i,             // SDA_HOLD
    input  wire       [3:0] filt_i,                 // FILT
    input  wire      [15:0] timeout_i,              // TIMEOUT after this edge (units of 256 cycles, 0 = none)
    input  wire             timeout_wr_i,           // TIMEOUT is written: a wait restarts its count

// Command FIFO head
    input  wire             run_i,                  // CTRL.EN: take entries
    input  wire             e_valid_i,              // an entry is at the head (masked by a flush in this cycle)
    input  wire             e_present_i,            // an entry is at the head (unmasked: the clock request)
    input  wire      [11:0] e_entry_i,              // {NACK_LAST, READ, STOP, START, DATA}
    output wire             e_take_o,               // the head is taken (popped)

// Actions (pulses on the ACCESS edge)
    input  wire             abort_i,                // ABORT
    input  wire             recover_i,              // RECOVER, already qualified by STATUS.IDLE
    input  wire             flush_i,                // CMD_FLUSH: ends a drop

// Receive FIFO
    input  wire             rx_room_i,              // the receive FIFO is not full
    output wire             rx_push_o,              // push rx_data_o
    output wire       [7:0] rx_data_o,              // byte read

// Events (pulses)
    output wire             done_o,                 // a STOP was sent
    output wire             nack_o,                 // a written byte was not acknowledged
    output wire             cmd_err_o,              // an entry without START was taken on a free bus
    output wire             bus_err_o,              // timeout, or SDA still low after a recovery

// Status
    output wire             busy_o,                 // work that needs clock edges
    output wire             st_idle_o,              // no entry, action or recovery in progress, bus not owned
    output wire             owned_o,                // the bus is owned
    output wire             stall_o,                // owned, waiting with SCL held low
    output wire             drop_o,                 // dropping the rest of a not-acknowledged transaction
    output wire             scl_o,                  // filtered SCL
    output wire             sda_o,                  // filtered SDA

// I2C lines
    input  wire             scl_i,                  // SCL pad level (asynchronous)
    input  wire             sda_i,                  // SDA pad level (asynchronous)
    output wire             scl_pd_o,               // 1 = pull SCL low
    output wire             sda_pd_o                // 1 = pull SDA low
);


//=============================================================================
// 1)  PARAMETERS AND DECLARATIONS
//=============================================================================

// pragma translate_off
generate
    if ((ASYNC_RST_EN != 0) && (ASYNC_RST_EN != 1)) begin : CHECK_ASYNC_RST_EN
        initial $fatal(1, "apb_i2c_core: ASYNC_RST_EN (%0d) must be 0 or 1.", ASYNC_RST_EN);
    end
endgenerate
// pragma translate_on

localparam              ARST_EN  = (ASYNC_RST_EN != 0);

// Engine states
localparam        [2:0] S_IDLE   = 3'd0,        // bus not owned, nothing in progress
                        S_FREE   = 3'd1,        // START: waiting tBUF with both lines high
                        S_HDSTA  = 3'd2,        // START: SDA low, SCL high (tHD;STA)
                        S_LOW    = 3'd3,        // bit slot: SCL low
                        S_RISE   = 3'd4,        // bit slot: SCL released, not yet seen high
                        S_HIGH   = 3'd5,        // bit slot: SCL high count
                        S_WAIT   = 3'd6,        // owned, SCL held low, between bytes
                        S_STOPW  = 3'd7;        // STOP: SDA released, not yet seen high

// Bit-slot kinds
localparam        [2:0] K_WBIT   = 3'd0,        // write a data bit
                        K_RBIT   = 3'd1,        // read a data bit
                        K_WACK   = 3'd2,        // read the target's acknowledge
                        K_RACK   = 3'd3,        // send ACK / NACK
                        K_RS     = 3'd4,        // repeated START set-up
                        K_STOP   = 3'd5,        // STOP
                        K_REC    = 3'd6;        // recovery clock

wire                    scl_s;                  // synchronised lines
wire                    sda_s;
wire                    scl_f;                  // filtered lines
wire                    sda_f;
wire              [3:0] scl_fc;                 // filter counters
wire              [3:0] sda_fc;

wire              [2:0] st;
wire              [2:0] kind;
wire             [15:0] cnt;                    // phase counter
wire             [23:0] to_cnt;                 // timeout counter: cycles left
wire              [2:0] bitn;                   // data bit index (7 first)
wire              [7:0] sh;                     // shift register
wire              [7:0] rcount;                 // read entry: bytes still to read after this one
wire                    e_stop;                 // current entry fields
wire                    e_nack_last;
wire                    e_addr_r;               // the current entry is an address with the read bit
wire                    nack_l;                 // the current read byte is answered with NACK
wire                    cont;                   // a read entry has another byte to read
wire                    owned;
wire                    drop;
wire                    abrt;                   // abort pending
wire                    tx_t;                   // a target is transmitting (address+R or a read byte ACKed)
wire                    dumb;                   // the byte in progress only releases a transmitting target
wire                    sdone;                  // SDA set in this low phase
wire              [3:0] rec_n;                  // recovery clocks sent
wire                    scl_pd;
wire                    sda_pd;


//=============================================================================
// 2)  INPUT STAGE
//=============================================================================
// Synchronisers reset to the idle level (1): leaving reset shows no edge. A
// new level is accepted once the synchronised line has held it FILT + 1
// cycles in a row.

arv_synchronizer #(.W(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_scl_sync (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .async_i(scl_i), .sync_o(scl_s));

arv_synchronizer #(.W(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_sda_sync (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .async_i(sda_i), .sync_o(sda_s));

wire                    scl_dif  = scl_s ^ scl_f;
wire                    sda_dif  = sda_s ^ sda_f;
wire                    scl_acc  = scl_dif & (scl_fc == filt_i);
wire                    sda_acc  = sda_dif & (sda_fc == filt_i);
wire              [3:0] scl_fc_n = (scl_dif & ~scl_acc) ? (scl_fc + 4'h1) : 4'h0;
wire              [3:0] sda_fc_n = (sda_dif & ~sda_acc) ? (sda_fc + 4'h1) : 4'h0;
wire                    scl_fc_e = scl_dif | (scl_fc != 4'h0);
wire                    sda_fc_e = sda_dif | (sda_fc != 4'h0);

arv_ipdff #(.WIDTH(4), .ARST_EN(ARST_EN)) u_scl_fc (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(scl_fc_e), .d_i(scl_fc_n), .q_o(scl_fc));

arv_ipdff #(.WIDTH(4), .ARST_EN(ARST_EN)) u_sda_fc (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(sda_fc_e), .d_i(sda_fc_n), .q_o(sda_fc));

arv_ipdff #(.WIDTH(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_scl_f (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(scl_acc), .d_i(scl_s), .q_o(scl_f));

arv_ipdff #(.WIDTH(1), .RST_VAL(1'b1), .ARST_EN(ARST_EN)) u_sda_f (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(sda_acc), .d_i(sda_s), .q_o(sda_f));


//=============================================================================
// 3)  COUNT LIMITS AND ENTRY FIELDS
//=============================================================================

wire             [15:0] low_lim  = scl_low_i  - {15'h0000, (scl_low_i  != 16'h0000)};
wire             [15:0] high_lim = scl_high_i - {15'h0000, (scl_high_i != 16'h0000)};
wire             [15:0] hold_lim = sda_hold_i - {15'h0000, (sda_hold_i != 16'h0000)};

wire                    h_start  = e_entry_i[8];
wire                    h_stop   = e_entry_i[9];
wire                    h_read   = e_entry_i[10];

wire                    to_exp   = (timeout_i != 16'h0000) & (to_cnt == 24'h000000);
wire             [23:0] to_load  = {(timeout_i - {15'h0000, (timeout_i != 16'h0000)}), 8'hFF};

// End of the high count of the current slot (tSU;STA for a repeated START)
wire                    high_end = (kind == K_RS) ? (cnt == low_lim) : (cnt == high_lim);

// SDA value of the current slot (1 = pull low)
wire                    slot_sda = ((kind == K_WBIT) & ~sh[7]) |
                                   ((kind == K_RACK) & ~nack_l) |
                                    (kind == K_STOP);

// SDA takes the slot's value once SDA_HOLD is reached and the own pull of SCL
// is seen (never while SCL may still be high); the low phase ends at SCL_LOW
// with SDA set
wire                    sda_go   = ~sdone & (cnt >= hold_lim) & ~scl_f;
wire                    low_end  =  sdone & (cnt >= low_lim)  & ~scl_f;
wire                    low_sat  = (cnt >= low_lim) & (cnt >= hold_lim);

// S_WAIT may proceed: take on the masked head, request the clock on the raw
// one (no path from the APB write data to pclk_en_o)
wire                    wait_go  = cont ? rx_room_i : (run_i & e_valid_i);
wire                    wait_req = cont ? rx_room_i : (run_i & e_present_i);


//=============================================================================
// 4)  ENGINE NEXT STATE
//=============================================================================

reg               [2:0] st_n;
reg               [2:0] kind_n;
reg              [15:0] cnt_n;
reg              [23:0] to_cnt_n;
reg               [2:0] bitn_n;
reg               [7:0] sh_n;
reg               [7:0] rcount_n;
reg                     e_stop_n;
reg                     e_nack_last_n;
reg                     e_addr_r_n;
reg                     nack_l_n;
reg                     cont_n;
reg                     owned_n;
reg                     drop_n;
reg                     abrt_n;
reg                     tx_t_n;
reg                     dumb_n;
reg                     sdone_n;
reg               [3:0] rec_n_n;
reg                     scl_pd_n;
reg                     sda_pd_n;
reg                     to_clr;               // the timeout counter restarts
reg                     take;
reg                     latch;                // the taken entry becomes the current one
reg                     push;
reg                     ev_done;
reg                     ev_nack;
reg                     ev_cmd_err;
reg                     ev_bus_err;

always @(*) begin
    st_n          = st;
    kind_n        = kind;
    cnt_n         = cnt + 16'h0001;
    to_cnt_n      = to_cnt - {23'h000000, (to_cnt != 24'h000000)};
    to_clr        = 1'b0;
    bitn_n        = bitn;
    sh_n          = sh;
    rcount_n      = rcount;
    e_stop_n      = e_stop;
    e_nack_last_n = e_nack_last;
    e_addr_r_n    = e_addr_r;
    nack_l_n      = nack_l;
    cont_n        = cont;
    owned_n       = owned;
    drop_n        = drop & ~flush_i & ~abort_i;
    abrt_n        = abrt;
    tx_t_n        = tx_t;
    dumb_n        = dumb;
    sdone_n       = 1'b0;
    rec_n_n       = rec_n;
    scl_pd_n      = scl_pd;
    sda_pd_n      = sda_pd;
    take          = 1'b0;
    latch         = 1'b0;
    push          = 1'b0;
    ev_done       = 1'b0;
    ev_nack       = 1'b0;
    ev_cmd_err    = 1'b0;
    ev_bus_err    = 1'b0;

    case (st)

        // Free bus: a recovery, a dropped or refused entry, or a START
        S_IDLE: begin
            cnt_n  = 16'h0000;
            to_clr = 1'b1;
            if (recover_i) begin
                rec_n_n  = 4'h0;
                kind_n   = K_REC;
                st_n     = S_LOW;
                scl_pd_n = 1'b1;
            end else if (run_i & e_valid_i) begin
                take = 1'b1;
                if (drop) begin
                    drop_n = drop_n & ~h_stop;
                end else if (~h_start | h_read) begin
                    ev_cmd_err = 1'b1;
                end else begin
                    latch = 1'b1;
                    st_n  = S_FREE;
                end
            end
        end

        // tBUF: both lines seen high for SCL_LOW cycles in a row
        S_FREE: begin
            if (abort_i) begin
                st_n = S_IDLE;
            end else if (~(scl_f & sda_f)) begin
                cnt_n = 16'h0000;
                if (to_exp) begin
                    ev_bus_err = 1'b1;
                    st_n       = S_IDLE;
                end
            end else begin
                to_cnt_n = to_cnt;
                if (cnt == low_lim) begin
                    sda_pd_n = 1'b1;
                    owned_n  = 1'b1;
                    st_n     = S_HDSTA;
                    cnt_n    = 16'h0000;
                end
            end
        end

        // tHD;STA, then SCL low and the entry's byte (an abort waits for it:
        // a START followed by a STOP is not a legal message)
        S_HDSTA: begin
            to_clr = 1'b1;
            if (abort_i)
                abrt_n = 1'b1;
            if (cnt == high_lim) begin
                scl_pd_n = 1'b1;
                cnt_n    = 16'h0000;
                kind_n   = K_WBIT;
                bitn_n   = 3'd7;
                st_n     = S_LOW;
            end
        end

        // Low phase: SDA once SDA_HOLD is reached and SCL is seen low, SCL
        // released at SCL_LOW; the wait for the own pull is under TIMEOUT. An
        // abort during the set-up of a repeated START turns it into a STOP.
        S_LOW: begin
            sdone_n = sdone | sda_go;
            cnt_n   = low_sat ? cnt : (cnt + 16'h0001);
            if (~scl_f)
                to_clr = 1'b1;
            if (abort_i & (kind == K_RS)) begin
                kind_n  = K_STOP;
                cnt_n   = 16'h0000;
                sdone_n = 1'b0;
            end else begin
                if (abort_i & (kind != K_REC))
                    abrt_n = 1'b1;
                if (sda_go)
                    sda_pd_n = slot_sda;
                if (low_end) begin
                    scl_pd_n = 1'b0;
                    st_n     = S_RISE;
                    to_clr   = 1'b1;
                end else if (scl_f & to_exp) begin
                    ev_bus_err = 1'b1;
                    st_n       = S_IDLE;
                    scl_pd_n   = 1'b0;
                    sda_pd_n   = 1'b0;
                    owned_n    = 1'b0;
                    drop_n     = 1'b0;
                    abrt_n     = 1'b0;
                    tx_t_n     = 1'b0;
                    dumb_n     = 1'b0;
                    cont_n     = 1'b0;
                end
            end
        end

        // SCL released: wait until it is seen high (stretching)
        S_RISE: begin
            if (abort_i & (kind != K_REC))
                abrt_n = 1'b1;
            cnt_n = 16'h0000;
            if (scl_f) begin
                st_n = S_HIGH;
            end else if (to_exp) begin
                ev_bus_err = 1'b1;
                st_n       = S_IDLE;
                scl_pd_n   = 1'b0;
                sda_pd_n   = 1'b0;
                owned_n    = 1'b0;
                drop_n     = 1'b0;
                abrt_n     = 1'b0;
                tx_t_n     = 1'b0;
                dumb_n     = 1'b0;
                cont_n     = 1'b0;
            end
        end

        // High count, then the slot's action. A transaction ends (abort, STOP)
        // with a STOP only once no target is transmitting: otherwise one more
        // byte is read, answered with NACK and dropped.
        S_HIGH: begin
            to_clr = 1'b1;
            if (abort_i & (kind != K_REC))
                abrt_n = 1'b1;
            if (high_end) begin
                cnt_n    = 16'h0000;
                scl_pd_n = 1'b1;
                st_n     = S_LOW;
                case (kind)
                    K_WBIT: begin
                        sh_n   = {sh[6:0], 1'b0};
                        bitn_n = bitn - 3'd1;
                        if (bitn == 3'd0)
                            kind_n = K_WACK;
                    end
                    K_RBIT: begin
                        sh_n   = {sh[6:0], sda_f};
                        bitn_n = bitn - 3'd1;
                        if (bitn == 3'd0) begin
                            kind_n   = K_RACK;
                            nack_l_n = ((rcount == 8'h00) & (e_nack_last | e_stop)) | abrt | abort_i | dumb;
                        end
                    end
                    K_WACK: begin
                        if (sda_f) begin
                            ev_nack = 1'b1;
                            drop_n  = ~e_stop & ~abrt & ~abort_i;
                            tx_t_n  = 1'b0;
                            kind_n  = K_STOP;
                        end else begin
                            tx_t_n  = e_addr_r;
                            if (abrt | abort_i | e_stop) begin
                                kind_n = e_addr_r ? K_RBIT : K_STOP;
                                bitn_n = 3'd7;
                                dumb_n = e_addr_r;
                                abrt_n = abrt | abort_i;
                            end else begin
                                st_n   = S_WAIT;
                            end
                        end
                    end
                    K_RACK: begin
                        push   = rx_room_i & ~dumb;
                        tx_t_n = ~nack_l;
                        if (abrt | abort_i | ((rcount == 8'h00) & e_stop) | dumb) begin
                            kind_n = nack_l ? K_STOP : K_RBIT;
                            bitn_n = 3'd7;
                            dumb_n = ~nack_l;
                            abrt_n = abrt | abort_i;
                        end else begin
                            cont_n   = (rcount != 8'h00);
                            rcount_n = rcount - 8'h01;
                            st_n     = S_WAIT;
                        end
                    end
                    K_RS: begin
                        scl_pd_n = 1'b0;
                        sda_pd_n = 1'b1;
                        st_n     = S_HDSTA;
                    end
                    K_STOP: begin
                        scl_pd_n = 1'b0;
                        sda_pd_n = 1'b0;
                        to_clr   = 1'b1;
                        st_n     = S_STOPW;
                    end
                    default: begin                         // K_REC
                        rec_n_n = rec_n + 4'h1;
                        if (sda_f) begin
                            kind_n = K_STOP;
                        end else if (rec_n == 4'h8) begin
                            ev_bus_err = 1'b1;
                            scl_pd_n   = 1'b0;
                            st_n       = S_IDLE;
                        end
                    end
                endcase
            end
        end

        // Owned, SCL held low: the next byte, the next entry, or a STOP
        S_WAIT: begin
            cnt_n  = 16'h0000;
            to_clr = 1'b1;
            if (abort_i) begin
                kind_n = (cont | tx_t) ? K_RBIT : K_STOP;
                bitn_n = 3'd7;
                dumb_n = cont | tx_t;
                abrt_n = 1'b1;
                cont_n = 1'b0;
                st_n   = S_LOW;
            end else if (cont) begin
                if (rx_room_i) begin
                    cont_n = 1'b0;
                    kind_n = K_RBIT;
                    bitn_n = 3'd7;
                    st_n   = S_LOW;
                end
            end else if (wait_go) begin
                take = 1'b1;
                if (h_start & h_read) begin
                    ev_cmd_err = 1'b1;
                end else begin
                    latch = 1'b1;
                    if (h_start) begin
                        kind_n = K_RS;
                        tx_t_n = 1'b0;
                        st_n   = S_LOW;
                    end else if (h_read) begin
                        cont_n = 1'b1;
                    end else begin
                        kind_n = K_WBIT;
                        bitn_n = 3'd7;
                        st_n   = S_LOW;
                    end
                end
            end
        end

        // STOP: the bus is free once SDA is seen high
        default: begin                                             // S_STOPW
            cnt_n = 16'h0000;
            if (sda_f | to_exp) begin
                ev_done    = sda_f;
                ev_bus_err = ~sda_f;
                owned_n    = 1'b0;
                abrt_n     = 1'b0;
                tx_t_n     = 1'b0;
                dumb_n     = 1'b0;
                cont_n     = 1'b0;
                drop_n     = drop_n & sda_f;
                st_n       = S_IDLE;
            end
        end
    endcase

    // A taken entry becomes the current one
    if (latch) begin
        sh_n          = e_entry_i[7:0];
        rcount_n      = e_entry_i[7:0];
        e_stop_n      = h_stop;
        e_nack_last_n = e_entry_i[11];
        e_addr_r_n    = h_start & e_entry_i[0];
    end
end


//=============================================================================
// 5)  ENGINE REGISTERS
//=============================================================================

wire                    counting = (st == S_FREE) | (st == S_HDSTA) | (st == S_LOW) | (st == S_HIGH) |
                                   (cnt != 16'h0000);
wire                    to_ld    = to_clr | timeout_wr_i;  // every state outside a wait reloads
wire             [23:0] to_d     = to_ld ? to_load : to_cnt_n;

arv_ipdff #(.WIDTH(3), .ARST_EN(ARST_EN)) u_st (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(st_n), .q_o(st));

arv_ipdff #(.WIDTH(3), .ARST_EN(ARST_EN)) u_kind (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(kind_n), .q_o(kind));

arv_ipdff #(.WIDTH(16), .ARST_EN(ARST_EN)) u_cnt (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(counting), .d_i(cnt_n), .q_o(cnt));

arv_ipdff #(.WIDTH(24), .ARST_EN(ARST_EN)) u_to_cnt (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(to_d), .q_o(to_cnt));

arv_ipdff #(.WIDTH(3), .ARST_EN(ARST_EN)) u_bitn (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(bitn_n), .q_o(bitn));

arv_ipdff #(.WIDTH(8), .ARST_EN(ARST_EN)) u_sh (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(sh_n), .q_o(sh));

arv_ipdff #(.WIDTH(8), .ARST_EN(ARST_EN)) u_rcount (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(rcount_n), .q_o(rcount));

arv_ipdff #(.WIDTH(3), .ARST_EN(ARST_EN)) u_entry (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(latch),
    .d_i({e_addr_r_n, e_nack_last_n, e_stop_n}), .q_o({e_addr_r, e_nack_last, e_stop}));

arv_ipdff #(.WIDTH(4), .ARST_EN(ARST_EN)) u_rec_n (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1), .d_i(rec_n_n), .q_o(rec_n));

arv_ipdff #(.WIDTH(10), .ARST_EN(ARST_EN)) u_flags (
    .clk_i(clk_i), .rst_n_i(rst_n_i), .en_i(1'b1),
    .d_i({sdone_n, dumb_n, tx_t_n, nack_l_n, cont_n, owned_n, drop_n, abrt_n, scl_pd_n, sda_pd_n}),
    .q_o({sdone, dumb, tx_t, nack_l, cont, owned, drop, abrt, scl_pd, sda_pd}));


//=============================================================================
// 6)  OUTPUTS
//=============================================================================

assign e_take_o   = take;
assign rx_push_o  = push;
assign rx_data_o  = sh;
assign done_o     = ev_done;
assign nack_o     = ev_nack;
assign cmd_err_o  = ev_cmd_err;
assign bus_err_o  = ev_bus_err;

assign st_idle_o  = (st == S_IDLE);
assign stall_o    = (st == S_WAIT) & ~wait_req & ~scl_f;    // once the own pull of SCL is seen
assign busy_o     = ~(st == S_IDLE) & ~stall_o;
assign owned_o    = owned;
assign drop_o     = drop;
assign scl_o      = scl_f;
assign sda_o      = sda_f;
assign scl_pd_o   = scl_pd;
assign sda_pd_o   = sda_pd;

endmodule // apb_i2c_core

`default_nettype wire
