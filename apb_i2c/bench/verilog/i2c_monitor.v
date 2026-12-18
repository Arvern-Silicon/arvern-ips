//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    i2c_monitor
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : i2c_monitor.v
// Module Description : Passive I2C bus monitor for the apb_i2c bench: decodes
//                      START / repeated START / STOP / bytes into a log and
//                      checks the UM10204 rev 7 bus timing minimums. Written
//                      from UM10204 (line numbers of um10204.txt below) and
//                      the apb_i2c contract, not from any RTL.
//
//  Levels: a line is a clean 0/1 that changes at an instant (the bench
//  models rise time as a delay of the 0->1 change); a time is measured
//  between the two logic transitions, which stand for the 0.3/0.7 VDD
//  crossings every Table 11 value refers to (um10204.txt:2837). X/Z levels
//  are ignored.
//
//  Spike filter (tSP, um10204.txt:2797 and Table 10 note [8], :2830): a new
//  level is accepted once it has held TSP = 50 ns; the edge then takes the
//  time of the original transition. A pulse of 50 ns or less (when the bench
//  drives the lines from the active region) is never decoded, logged or
//  measured. The filter is the same in every mode. Decoding therefore lags
//  the bus by 50 ns.
//  Simultaneous edges (same timestep on both lines) are decoded in a fixed
//  order: an SCL fall before the SDA change (tHD;DAT = 0 is legal,
//  :2853/:2884), an SDA change before an SCL rise (a data change with
//  tSU;DAT = 0, which the setup check reports).
//
//  Decoding (um10204.txt:509-513 S/P definitions, :476 data validity):
//   - SDA falling while SCL is high: START, logged as repeated START (Sr)
//     while a transaction is open (after a START, before a STOP).
//   - SDA rising while SCL is high: STOP, logged even with no transaction
//     open (the STOP that ends a bus clear, :1199).
//   - Inside a transaction, a bit is sampled at each SCL rise and counts once
//     its SCL fall ends the high phase (the rise before a condition carries
//     no bit). A byte (8 data bits, MSB first, then the acknowledge) is
//     logged at the rise of its 9th clock. No bits are decoded outside a
//     transaction.
//   - Protocol violation: a START or STOP inside a transaction after 1..8
//     counted bits of a byte, that is not at a byte boundary (this includes
//     SDA moving during the 9th clock's high phase; the byte logged at that
//     rise is then withdrawn). Suppressed while bus_clear_ok = 1.
//
//  Timing checks (mode 0/1/2, Table 11 at um10204.txt:2835-2865, Figure 38
//  at :2956), each "measured < minimum" is a violation:
//   tLOW     :2844  SCL fall -> next SCL rise
//   tHIGH    :2845  SCL rise -> next SCL fall; not for a high phase that
//                   holds a START, Sr or STOP (covered by the checks below)
//   tHD;STA  :2842  SDA fall of a START/Sr -> next SCL fall
//   tSU;STA  :2846  Sr only: last SCL rise -> SDA fall
//   tSU;STO  :2862  last SCL rise -> SDA rise of the STOP
//   tBUF     :2863  SDA rise of the last STOP -> SDA fall of a START (not Sr)
//   tSU;DAT  :2855  last SDA change while SCL low -> next SCL rise (also the
//                   SDA moves before a STOP / Sr, which need the same setup)
//   tHD;DAT  :2849-2853, notes [1]/[2] :2884-2885: minimum 0, so SDA may
//                   change at the SCL fall, never while SCL is high. Any
//                   such change decodes as a START or STOP: mid-byte it is
//                   the protocol violation above; at a byte boundary a late
//                   fall shows as an Sr failing tHD;STA, a late rise as a
//                   STOP whose high phase then ends with an SCL fall and no
//                   START, reported here as tHD;DAT (suppressed while
//                   bus_clear_ok = 1).
//   Minimums (ns)   tLOW tHIGH tHD;STA tSU;STA tSU;DAT tSU;STO tBUF
//     Sm   mode 0   4700  4000   4000    4700    250     4000   4700
//     Fm   mode 1   1300   600    600     600    100      600   1300
//     Fm+  mode 2    500   260    260     260     50      260    500
//  Only minimums are checked: fSCL is not measured, so a target stretching
//  SCL low (or a controller stalling) is never a violation.
//
//  Test-settable variables (hierarchical, defaults in brackets):
//   mode          0 Sm, 1 Fm, 2 Fm+, -1 protocol decoding only [-1]
//   quiet         1: count violations without printing them [0]
//   stretch_ok    informative; clock stretching is always legal [1]
//   bus_clear_ok  1: a START/STOP after a partial byte, and an SCL fall
//                 after a STOP, are not violations (bus clear) [0]
//
//  Log (the first LOG_N events are stored; ev_cnt_o keeps counting past it):
//   ev_type[i]    0 START, 1 repeated START, 2 STOP, 3 BYTE
//   ev_data[i]    the byte (BYTE)
//   ev_ack[i]     the 9th bit: 0 ACK, 1 NACK (BYTE)
//  Tasks: clear_log (ev_cnt_o and the log), clear_errors (err_cnt_o),
//  dump_log (one line per event: S, Sr, P, 0xAB A / 0xAB N).
//  With en_i = 0 the bus is still decoded (the state stays right) but
//  nothing is logged or counted.
//----------------------------------------------------------------------------
`default_nettype none

module i2c_monitor #(
    parameter LOG_N = 256                // events kept in the log
) (
    input  wire        en_i,             // checks and logging active
    input  wire        scl_i,            // SCL line level
    input  wire        sda_i,            // SDA line level
    output reg  [31:0] err_cnt_o,        // timing or protocol violations
    output reg  [31:0] ev_cnt_o          // events logged since the last clear
);

localparam real TSP = 50.0;              // spike filter (ns)
localparam real EPS = 0.01;              // comparison margin (ns)

localparam [1:0] EV_S = 2'd0, EV_SR = 2'd1, EV_P = 2'd2, EV_BYTE = 2'd3;

localparam P_TLOW = 0, P_THIGH = 1, P_THDSTA = 2, P_TSUSTA = 3,
           P_TSUDAT = 4, P_TSUSTO = 5, P_TBUF = 6;

//=============================================================================
// Test-settable variables and log
//=============================================================================
integer     mode;
reg         quiet;
/* verilator lint_off UNUSEDSIGNAL */
reg         stretch_ok;
/* verilator lint_on UNUSEDSIGNAL */
reg         bus_clear_ok;

reg   [1:0] ev_type [0:LOG_N-1];
reg   [7:0] ev_data [0:LOG_N-1];
reg         ev_ack  [0:LOG_N-1];

//=============================================================================
// State
//=============================================================================
reg         scl_f, sda_f;                // filtered levels
integer     scl_nchg, sda_nchg;          // raw change counts
integer     scl_wk, sda_wk;              // change counts delayed by TSP
realtime    scl_chg_t, sda_chg_t;        // last raw change times

realtime    scl_fall_t, scl_rise_t, sta_t, stop_t, sdachg_t;
reg         fall_ok, rise_ok, sta_ok, stop_ok, sdachg_ok;
reg         cond_in_high;                // a START/Sr/STOP in this SCL high phase
reg         stop_in_high;                // a STOP in this SCL high phase, no START after it

reg         open;                        // transaction open
integer     bitcnt;                      // bits of the byte counted (0..8)
reg   [7:0] shreg;
reg         pend_bit, pend_ok;           // bit sampled at the last rise
reg         logged_at_rise;              // a byte was logged at the last rise
reg         ovf_rep;
integer     i_ev;

initial begin
   mode         = -1;
   quiet        = 1'b0;
   stretch_ok   = 1'b1;
   bus_clear_ok = 1'b0;
   err_cnt_o    = 32'd0;
   ev_cnt_o     = 32'd0;
   scl_f        = 1'b1;
   sda_f        = 1'b1;
   scl_nchg     = 0;
   sda_nchg     = 0;
   scl_chg_t    = 0.0;
   sda_chg_t    = 0.0;
   scl_fall_t   = 0.0;
   scl_rise_t   = 0.0;
   sta_t        = 0.0;
   stop_t       = 0.0;
   sdachg_t     = 0.0;
   fall_ok      = 1'b0;
   rise_ok      = 1'b0;
   sta_ok       = 1'b0;
   stop_ok      = 1'b0;
   sdachg_ok    = 1'b0;
   cond_in_high = 1'b0;
   stop_in_high = 1'b0;
   open         = 1'b0;
   bitcnt       = 0;
   shreg        = 8'h00;
   pend_bit     = 1'b1;
   pend_ok      = 1'b0;
   logged_at_rise = 1'b0;
   ovf_rep      = 1'b0;
   for (i_ev = 0; i_ev < LOG_N; i_ev = i_ev + 1) begin
      ev_type[i_ev] = 2'd0;
      ev_data[i_ev] = 8'h00;
      ev_ack[i_ev]  = 1'b0;
   end
end

//=============================================================================
// Reporting
//=============================================================================
function real tmin;
   input integer p;
   begin
      case (mode)
        0: case (p)
             P_TLOW:   tmin = 4700.0;
             P_THIGH:  tmin = 4000.0;
             P_THDSTA: tmin = 4000.0;
             P_TSUSTA: tmin = 4700.0;
             P_TSUDAT: tmin =  250.0;
             P_TSUSTO: tmin = 4000.0;
             default:  tmin = 4700.0;          // tBUF
           endcase
        1: case (p)
             P_TLOW:   tmin = 1300.0;
             P_THIGH:  tmin =  600.0;
             P_THDSTA: tmin =  600.0;
             P_TSUSTA: tmin =  600.0;
             P_TSUDAT: tmin =  100.0;
             P_TSUSTO: tmin =  600.0;
             default:  tmin = 1300.0;
           endcase
        default: case (p)
             P_TLOW:   tmin =  500.0;
             P_THIGH:  tmin =  260.0;
             P_THDSTA: tmin =  260.0;
             P_TSUSTA: tmin =  260.0;
             P_TSUDAT: tmin =   50.0;
             P_TSUSTO: tmin =  260.0;
             default:  tmin =  500.0;
           endcase
      endcase
   end
endfunction

function [8*7-1:0] tname;
   input integer p;
   begin
      case (p)
        P_TLOW:   tname = "tLOW";
        P_THIGH:  tname = "tHIGH";
        P_THDSTA: tname = "tHD;STA";
        P_TSUSTA: tname = "tSU;STA";
        P_TSUDAT: tname = "tSU;DAT";
        P_TSUSTO: tname = "tSU;STO";
        default:  tname = "tBUF";
      endcase
   end
endfunction

task viol_count;
   begin
      err_cnt_o = err_cnt_o + 32'd1;
   end
endtask

// Timing check: parameter p measured over meas ns
task tchk;
   input integer p;
   input real    meas;
   begin
      if (en_i && (mode >= 0) && (mode <= 2) && (meas < tmin(p) - EPS)) begin
         viol_count;
         if (!quiet)
           $display("[%0.1f ns] %m: %0s = %0.1f ns < min %0.1f ns (mode %0d)",
                    $realtime, tname(p), meas, tmin(p), mode);
      end
   end
endtask

task log_ev;
   input [1:0] ty;
   input [7:0] dat;
   input       ack;
   begin
      if (en_i) begin
         if (ev_cnt_o < LOG_N) begin
            ev_type[ev_cnt_o] = ty;
            ev_data[ev_cnt_o] = dat;
            ev_ack[ev_cnt_o]  = ack;
         end else if (!ovf_rep) begin
            ovf_rep = 1'b1;
            $display("[%0.1f ns] %m: log full (LOG_N = %0d), later events counted only",
                     $realtime, LOG_N);
         end
         ev_cnt_o = ev_cnt_o + 32'd1;
      end
   end
endtask

//=============================================================================
// Decoder
//=============================================================================
task do_scl;
   input       v;
   input real  t;
   begin
      scl_f = v;
      if (!v) begin                                    // SCL fall
         if (rise_ok && !cond_in_high) tchk(P_THIGH, t - scl_rise_t);
         if (sta_ok) tchk(P_THDSTA, t - sta_t);
         if (stop_in_high && !bus_clear_ok && en_i && (mode >= 0) && (mode <= 2)) begin
            viol_count;
            if (!quiet)
              $display("[%0.1f ns] %m: tHD;DAT: SDA rose while SCL high (STOP at %0.1f ns) and SCL fell with no START",
                       $realtime, stop_t);
         end
         if (pend_ok) begin
            if (bitcnt == 8) bitcnt = 0;
            else begin
               shreg  = {shreg[6:0], pend_bit};
               bitcnt = bitcnt + 1;
            end
         end
         sta_ok         = 1'b0;
         stop_in_high   = 1'b0;
         cond_in_high   = 1'b0;
         pend_ok        = 1'b0;
         logged_at_rise = 1'b0;
         sdachg_ok      = 1'b0;
         scl_fall_t     = t;
         fall_ok        = 1'b1;
      end else begin                                   // SCL rise
         if (fall_ok)   tchk(P_TLOW, t - scl_fall_t);
         if (sdachg_ok) tchk(P_TSUDAT, t - sdachg_t);
         sdachg_ok  = 1'b0;
         scl_rise_t = t;
         rise_ok    = 1'b1;
         if (open) begin
            pend_bit = sda_f;
            pend_ok  = 1'b1;
            if (bitcnt == 8) begin
               logged_at_rise = en_i;
               log_ev(EV_BYTE, shreg, sda_f);
            end
         end
      end
   end
endtask

task do_sda;
   input       v;
   input real  t;
   begin
      sda_f = v;
      if (!scl_f) begin                                // data change
         sdachg_t  = t;
         sdachg_ok = 1'b1;
      end else begin                                   // START or STOP
         if (open && (bitcnt != 0) && !bus_clear_ok && en_i) begin
            viol_count;
            if (!quiet)
              $display("[%0.1f ns] %m: protocol: %0s after %0d bit(s) of a byte",
                       $realtime, v ? "STOP" : "START", bitcnt);
         end
         if (logged_at_rise) ev_cnt_o = ev_cnt_o - 32'd1;
         logged_at_rise = 1'b0;
         pend_ok        = 1'b0;
         bitcnt         = 0;
         shreg          = 8'h00;
         cond_in_high   = 1'b1;
         if (!v) begin                                 // START / Sr
            if (open) begin
               if (rise_ok) tchk(P_TSUSTA, t - scl_rise_t);
               log_ev(EV_SR, 8'h00, 1'b0);
            end else begin
               if (stop_ok) tchk(P_TBUF, t - stop_t);
               log_ev(EV_S, 8'h00, 1'b0);
            end
            open         = 1'b1;
            sta_t        = t;
            sta_ok       = 1'b1;
            stop_in_high = 1'b0;
         end else begin                                // STOP
            if (rise_ok) tchk(P_TSUSTO, t - scl_rise_t);
            log_ev(EV_P, 8'h00, 1'b0);
            open         = 1'b0;
            stop_t       = t;
            stop_ok      = 1'b1;
            stop_in_high = 1'b1;
            sta_ok       = 1'b0;
            rise_ok      = 1'b0;
         end
      end
   end
endtask

//=============================================================================
// Spike filter: each raw change wakes the decoder TSP later; a line whose
// level has held TSP since its last change and differs from the filtered
// level yields an edge at that change time.
//=============================================================================
always @(scl_i) begin
   scl_nchg  = scl_nchg + 1;
   scl_chg_t = $realtime;
   scl_wk   <= #(TSP) scl_nchg;
end

always @(sda_i) begin
   sda_nchg  = sda_nchg + 1;
   sda_chg_t = $realtime;
   sda_wk   <= #(TSP) sda_nchg;
end

reg scl_rdy, sda_rdy;

always @(scl_wk or sda_wk) begin
   scl_rdy = ((scl_i === 1'b0) || (scl_i === 1'b1)) && (scl_i !== scl_f) &&
             ($realtime - scl_chg_t >= TSP - EPS);
   sda_rdy = ((sda_i === 1'b0) || (sda_i === 1'b1)) && (sda_i !== sda_f) &&
             ($realtime - sda_chg_t >= TSP - EPS);
   if (scl_rdy && sda_rdy) begin
      if ((scl_chg_t < sda_chg_t) || ((scl_chg_t == sda_chg_t) && !scl_i)) begin
         do_scl(scl_i, scl_chg_t);
         do_sda(sda_i, sda_chg_t);
      end else begin
         do_sda(sda_i, sda_chg_t);
         do_scl(scl_i, scl_chg_t);
      end
   end else if (scl_rdy) begin
      do_scl(scl_i, scl_chg_t);
   end else if (sda_rdy) begin
      do_sda(sda_i, sda_chg_t);
   end
end

//=============================================================================
// Bench tasks
//=============================================================================
task clear_log;
   begin
      ev_cnt_o       = 32'd0;
      ovf_rep        = 1'b0;
      logged_at_rise = 1'b0;
      for (i_ev = 0; i_ev < LOG_N; i_ev = i_ev + 1) begin
         ev_type[i_ev] = 2'd0;
         ev_data[i_ev] = 8'h00;
         ev_ack[i_ev]  = 1'b0;
      end
   end
endtask

task clear_errors;
   begin
      err_cnt_o = 32'd0;
   end
endtask

task dump_log;
   begin
      $display("%m: %0d event(s), %0d violation(s)", ev_cnt_o, err_cnt_o);
      for (i_ev = 0; (i_ev < ev_cnt_o) && (i_ev < LOG_N); i_ev = i_ev + 1) begin
         case (ev_type[i_ev])
           EV_S:    $display("  %0d: S", i_ev);
           EV_SR:   $display("  %0d: Sr", i_ev);
           EV_P:    $display("  %0d: P", i_ev);
           default: $display("  %0d: 0x%h %0s", i_ev, ev_data[i_ev], ev_ack[i_ev] ? "N" : "A");
         endcase
      end
   end
endtask

endmodule

`default_nettype wire
