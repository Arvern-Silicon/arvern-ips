//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    uart_dev
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : uart_dev.v
// Module Description : Behavioural UART partner device (the other end of the
//                      serial line), simulation only.
//
//   Frame (both directions): start bit 0, dbits data bits LSB first, an
//   optional parity bit (even: data and parity hold an even count of 1s,
//   odd: an odd count), 1 or 2 stop bits 1; the line idles high. A line
//   level of X or Z reads 1.
//
//   Receive side (the DUT's transmissions on rx_i), while en_i = 1:
//   - A falling edge after the line was seen high starts a character; its
//     start edge t0 and the format and rx_bit_ns in force are captured.
//   - Every bit is sampled at t0 + (k + 0.5) * rx_bit_ns: the start bit
//     (sampled 1 = glitch: the edge is dropped), the data bits, the parity
//     bit, every stop bit. The character ends at the middle of its last
//     stop bit; any falling edge after that is the next start edge.
//   - Each character is logged at entry rx_cnt_o % LOG_N of rx_data (the
//     dbits data bits, zero-extended), rx_fe (a stop bit sampled 0), rx_pe
//     (parity enabled and wrong) and rx_brk; rx_cnt_o then increments.
//   - Break: every sample of the frame 0 (start, data, parity, all stop
//     bits). Logged at the last stop middle with data 0, fe 1, pe 0, brk 1;
//     the model then waits for the line to rise and only then increments
//     brk_cnt and sets last_brk_len (start edge to rise), so a test waiting
//     on brk_cnt sees the length of that break.
//   - With expect_clean = 1 a character counts one error in err_cnt_o (with
//     a $display per reason unless quiet) when any of:
//       glitch          start bit sampled 1;
//       framing error   a stop bit sampled 0 (not for a break);
//       parity error    parity enabled and wrong (not for a break);
//       bit timing      a transition of rx_i between the start edge and the
//                       last stop middle more than tol_frac * rx_bit_ns
//                       away from every boundary t0 + k * rx_bit_ns;
//       early start     the start edge more than tol_frac * rx_bit_ns
//                       before the end of the previous frame (its last stop
//                       bit), or before one bit time of mark after a break.
//     A break is legal and is never an error by itself.
//   - en_i = 0: the line is ignored; a character in progress is dropped at
//     its next sample.
//
//   Transmit side (tx_o to the DUT's rx), blocking tasks, one caller at a
//   time; bit boundaries are scheduled from the start edge (no drift):
//     send(d)                       one character in the current format
//     send_err(d, bad_par, bad_stop) parity bit inverted (no effect without
//                                   par_en) and/or the first stop bit sent
//                                   0; with one stop bit and bad_stop a
//                                   bit time of mark follows, so the line
//                                   always ends high
//     send_break(nbits)             low nbits bit times, high one bit time
//     glitch(width_ns)              low pulse of width_ns, then one bit time
//                                   of idle
//     idle(ns)                      line high for ns
//     send_str(s, n)                n characters of s, first character in
//                                   the most significant of the n low bytes
//                                   (a string literal)
//   send and send_err wait, with obey_rts = 1, until rts_n_i is low before
//   the start bit; a character started is always completed. With en_i = 0
//   the tasks run but tx_o stays high.
//
//   Housekeeping: clear_log (rx_cnt_o and brk_cnt to 0, err_cnt_o kept),
//   clear_errors (err_cnt_o to 0), wait_rx(n, max_ns) (returns once
//   rx_cnt_o >= n, polled every rx_bit_ns / 16, or after max_ns with a
//   message; the bench decides the failure).
//
//   Settable variables (defaults set at time 0; a test changes them after
//   time 0):
//     tx_bit_ns     transmit bit period (8680.5556 = 115200 baud)
//     rx_bit_ns     bit period expected from the DUT (8680.5556); set it to
//                   the DUT's exact period, (16 * DIV + FRAC) pclk cycles
//     dbits         data bits, 5 to 8 (8; clamped into the range)
//     par_en        parity bit (0)
//     par_odd       0 even, 1 odd parity (0)
//     stop2         two stop bits (0)
//     obey_rts      start a character only while rts_n_i is low (0)
//     expect_clean  count errors in the DUT's transmissions (1)
//     quiet         no error messages (0)
//     tol_frac      bit-timing tolerance, fraction of rx_bit_ns (0.02)
//----------------------------------------------------------------------------

`default_nettype none

/* verilator lint_off BLKSEQ */
/* verilator lint_off ZERODLY */
module uart_dev #(
    parameter LOG_N = 512                   // received characters kept
) (
    input  wire        en_i,                // 0: idle (tx_o high), receive side ignores the line
    input  wire        rx_i,                // the DUT's uart_tx_o (this device receives it)
    output reg         tx_o,                // to the DUT's uart_rx_i (this device transmits); idle 1
    input  wire        rts_n_i,             // the DUT's rts_n_o (low = the DUT may receive)
    output reg  [31:0] err_cnt_o,           // errors seen on the DUT's transmissions
    output reg  [31:0] rx_cnt_o             // characters received from the DUT since clear_log
);

// Settable variables
real       tx_bit_ns;
real       rx_bit_ns;
integer    dbits;
reg        par_en;
reg        par_odd;
reg        stop2;
reg        obey_rts;
reg        expect_clean;
reg        quiet;
real       tol_frac;

// Receive log (read by the bench)
/* verilator lint_off UNUSEDSIGNAL */
reg  [7:0] rx_data [0:LOG_N-1];
reg        rx_fe   [0:LOG_N-1];
reg        rx_pe   [0:LOG_N-1];
reg        rx_brk  [0:LOG_N-1];
integer    brk_cnt;
realtime   last_brk_len;
/* verilator lint_on UNUSEDSIGNAL */

// Receive state
real       r_t0;                            // start edge of the current character
real       r_bit;                           // its bit period
real       r_ok;                            // end of the previous frame (earliest clean start edge)
real       r_early;                         // bits by which the start edge is early
integer    r_nb;                            // data bits
integer    r_n;                             // bits of the frame, start to last stop
integer    r_k;
/* verilator lint_off UNUSEDSIGNAL */
integer    r_idx;                           // log entry
/* verilator lint_on UNUSEDSIGNAL */
reg        r_pen;
reg        r_podd;
reg        r_in;                            // between the start edge and the last stop middle
reg        r_tbad;                          // a transition off the bit boundaries
reg  [7:0] r_d;
reg        r_s;
reg        r_p;
reg        r_fe;
reg        r_pe;
reg        r_zero;                          // every sample of the frame 0
reg        r_drop;                          // en_i fell: character dropped
reg        r_glitch;

// Edge monitor
reg        m_lvl;
real       m_ph;
real       m_d;
real       m_bad_t0;                        // start edge of the last character with a timing error
real       m_tph;                           // phase of its first off-boundary transition, in bits

// Transmit state
reg        tx_q;
real       t_t0;
real       t_bit;
integer    t_k;
integer    t_i;
integer    t_nb;
reg        t_p;

integer    i;

initial
  begin
     tx_bit_ns    = 8680.5556;
     rx_bit_ns    = 8680.5556;
     dbits        = 8;
     par_en       = 1'b0;
     par_odd      = 1'b0;
     stop2        = 1'b0;
     obey_rts     = 1'b0;
     expect_clean = 1'b1;
     quiet        = 1'b0;
     tol_frac     = 0.02;
     for (i = 0; i < LOG_N; i = i + 1)
       begin
          rx_data[i] = 8'h00;
          rx_fe[i]   = 1'b0;
          rx_pe[i]   = 1'b0;
          rx_brk[i]  = 1'b0;
       end
     brk_cnt      = 0;
     last_brk_len = 0.0;
     err_cnt_o    = 32'd0;
     rx_cnt_o     = 32'd0;
     r_t0         = 0.0;
     r_bit        = 8680.5556;
     r_ok         = 0.0;
     r_in         = 1'b0;
     r_tbad       = 1'b0;
     m_bad_t0     = -1.0;
     m_tph        = 0.0;
     m_lvl        = 1'b1;
     tx_q         = 1'b1;
     tx_o         = 1'b1;
  end

function integer clamp_dbits;
   input integer v;
   clamp_dbits = (v < 5) ? 5 : (v > 8) ? 8 : v;
endfunction

//----------------------------------------------------------------------------
// Housekeeping
//----------------------------------------------------------------------------
task clear_log;
   begin
      rx_cnt_o = 32'd0;
      brk_cnt  = 0;
   end
endtask

task clear_errors;
   err_cnt_o = 32'd0;
endtask

task wait_rx;
   input integer n;
   input real    max_ns;
   real          t_end;
   real          step;
   begin
      t_end = $realtime + max_ns;
      while ((rx_cnt_o < n) && ($realtime < t_end))
        begin
           step = rx_bit_ns / 16.0;
           if (step > (t_end - $realtime))
             step = t_end - $realtime;
           if (step < 0.1)
             step = 0.1;
           #(step);
        end
      if (rx_cnt_o < n)
        $display("uart_dev %m: wait_rx timeout at %0.1f ns: %0d of %0d characters received",
                 $realtime, rx_cnt_o, n);
   end
endtask

//----------------------------------------------------------------------------
// Receive side
//----------------------------------------------------------------------------
always
  begin
     wait ((en_i === 1'b1) && (rx_i === 1'b1));
     @(rx_i);
     if ((en_i === 1'b1) && (rx_i === 1'b0))
       begin
          r_t0     = $realtime;
          r_bit    = rx_bit_ns;
          r_nb     = clamp_dbits(dbits);
          r_pen    = par_en;
          r_podd   = par_odd;
          r_n      = 2 + r_nb + (par_en ? 1 : 0) + (stop2 ? 1 : 0);
          r_early  = (r_ok - r_t0) / r_bit;
          r_in     = 1'b1;
          r_d      = 8'h00;
          r_p      = 1'b0;
          r_fe     = 1'b0;
          r_zero   = 1'b1;
          r_drop   = 1'b0;
          r_glitch = 1'b0;
          for (r_k = 0; (r_k < r_n) && !r_drop && !r_glitch; r_k = r_k + 1)
            begin
               #(r_t0 + (r_k + 0.5) * r_bit - $realtime);
               r_s = (rx_i !== 1'b0);
               if (en_i !== 1'b1)
                 r_drop = 1'b1;
               else
                 begin
                    r_zero = r_zero & ~r_s;
                    if (r_k == 0)
                      r_glitch = r_s;
                    else if (r_k <= r_nb)
                      r_d[r_k - 1] = r_s;
                    else if (r_pen && (r_k == (r_nb + 1)))
                      r_p = r_s;
                    else if (!r_s)
                      r_fe = 1'b1;
                 end
            end
          r_in   = 1'b0;
          r_tbad = (m_bad_t0 == r_t0);

          if (r_glitch)
            begin
               if (expect_clean)
                 begin
                    err_cnt_o = err_cnt_o + 32'd1;
                    if (!quiet)
                      $display("uart_dev %m: %0.1f ns: glitch (start bit sampled 1)", r_t0);
                 end
            end
          else if (!r_drop)
            begin
               r_pe  = r_pen & ((^r_d) ^ r_p ^ r_podd);
               r_idx = rx_cnt_o % LOG_N;
               rx_data[r_idx] = r_d;
               rx_fe[r_idx]   = r_fe | r_zero;
               rx_pe[r_idx]   = r_pe & ~r_zero;
               rx_brk[r_idx]  = r_zero;
               rx_cnt_o       = rx_cnt_o + 32'd1;
               if (expect_clean && (r_tbad || (r_early > tol_frac) ||
                                    (!r_zero && (r_fe || r_pe))))
                 begin
                    err_cnt_o = err_cnt_o + 32'd1;
                    if (!quiet)
                      begin
                         if (r_early > tol_frac)
                           $display("uart_dev %m: %0.1f ns: start edge %0.3f bits before the end of the previous frame",
                                    r_t0, r_early);
                         if (r_tbad)
                           $display("uart_dev %m: %0.1f ns: transition at %0.3f bits, off a bit boundary",
                                    r_t0, m_tph);
                         if (!r_zero && r_fe)
                           $display("uart_dev %m: %0.1f ns: framing error (data 0x%02h)", r_t0, r_d);
                         if (!r_zero && r_pe)
                           $display("uart_dev %m: %0.1f ns: parity error (data 0x%02h)", r_t0, r_d);
                      end
                 end
               if (r_zero)
                 begin
                    wait ((rx_i !== 1'b0) || (en_i !== 1'b1));
                    last_brk_len = $realtime - r_t0;
                    brk_cnt      = brk_cnt + 1;
                    r_ok         = $realtime + r_bit;
                 end
               else
                 r_ok = r_t0 + r_n * r_bit;
            end
       end
  end

// Bit timing: every transition inside a character on a bit boundary
always
  begin
     @(rx_i);
     if ((rx_i !== 1'b0) != m_lvl)
       begin
          m_lvl = (rx_i !== 1'b0);
          if (r_in && (m_bad_t0 != r_t0))
            begin
               m_ph = ($realtime - r_t0) / r_bit;
               m_d  = m_ph - $rtoi(m_ph + 0.5);
               if ((m_d > tol_frac) || (m_d < -tol_frac))
                 begin
                    m_bad_t0 = r_t0;
                    m_tph    = m_ph;
                 end
            end
       end
  end

//----------------------------------------------------------------------------
// Transmit side
//----------------------------------------------------------------------------
always
  begin
     @(en_i or tx_q);
     tx_o = (en_i === 1'b1) ? tx_q : 1'b1;
  end

// One bit of the current transmission, ending at t_t0 + t_k * t_bit
task tx_put;
   input v;
   begin
      tx_q = v;
      t_k  = t_k + 1;
      #(t_t0 + t_k * t_bit - $realtime);
   end
endtask

task send_err;
   input [7:0] d;
   input       bad_par;
   input       bad_stop;
   begin
      while (obey_rts && (rts_n_i !== 1'b0))
        @(rts_n_i or obey_rts);
      t_nb  = clamp_dbits(dbits);
      t_bit = tx_bit_ns;
      t_t0  = $realtime;
      t_k   = 0;
      t_p   = par_odd ^ bad_par;
      tx_put(1'b0);
      for (t_i = 0; t_i < t_nb; t_i = t_i + 1)
        begin
           t_p = t_p ^ d[t_i[2:0]];
           tx_put(d[t_i[2:0]]);
        end
      if (par_en)
        tx_put(t_p);
      tx_put(~bad_stop);
      if (stop2 || bad_stop)
        tx_put(1'b1);
   end
endtask

task send;
   input [7:0] d;
   send_err(d, 1'b0, 1'b0);
endtask

task send_str;
   input [8*64-1:0] s;
   input integer    n;
   integer          k;
   for (k = 0; k < n; k = k + 1)
     send(s[8*(n-1-k) +: 8]);
endtask

task send_break;
   input integer nbits;
   begin
      t_bit = tx_bit_ns;
      t_t0  = $realtime;
      t_k   = nbits - 1;
      tx_put(1'b0);
      tx_put(1'b1);
   end
endtask

task glitch;
   input real width_ns;
   begin
      tx_q = 1'b0;
      #(width_ns);
      tx_q = 1'b1;
      #(tx_bit_ns);
   end
endtask

task idle;
   input real ns;
   begin
      tx_q = 1'b1;
      #(ns);
   end
endtask

endmodule
/* verilator lint_on ZERODLY */
/* verilator lint_on BLKSEQ */

`default_nettype wire
