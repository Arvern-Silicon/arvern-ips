//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    i2c_target
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : i2c_target.v
// Module Description : Behavioural I2C target with a 1-byte register pointer
//                      (EEPROM-like, 24C02 style), simulation only.
//
//   References: UM10204 rev. 7, section and line number of its text
//   extraction (pdftotext -layout).
//   Bus (open drain): the model only pulls a line low (*_pd_o = 1), never
//   drives it high; a line reads 1 unless it is 0 (Z and X read 1).
//   - START: SDA falls while SCL is high; STOP: SDA rises while SCL is
//     high (3.1.4, l. 511-512). An SDA edge is a condition when SCL was
//     already high before it and both lines still hold their levels
//     T_FILT_NS later; an SDA edge in the same instant as an SCL edge is
//     data, and an SDA edge caused by this model's own sda_pd_o is never a
//     condition.
//   - Data is sampled on the rising SCL edge (3.1.3, l. 478: data stable
//     while SCL is high). The model changes its SDA drive TVD_NS after a
//     falling SCL edge (tVD;DAT, table 11, l. 2869); TVD_NS must stay below
//     tLOW (l. 2844).
//   - Bytes are 8 bits MSB first, each followed by an acknowledge bit
//     (3.1.5, l. 542-544). ACK = SDA held low by the receiver during the
//     9th clock, NACK = SDA high (3.1.6, l. 580-590).
//   - After a START the address byte is received. ADDR with nack_addr = 0 is
//     acknowledged, anything else leaves the model passive until the next
//     START or STOP.
//   - Write (R/W = 0): the first data byte sets ptr (modulo the memory size),
//     each next byte is stored at mem[ptr], ptr increments (wrapping) and
//     wr_cnt_o counts it. A byte answered with NACK (nack_byte) is not
//     stored and leaves ptr unchanged; the model is then passive until the
//     next START or STOP.
//   - Read (R/W = 1): mem[ptr] is loaded and ptr increments when a byte
//     starts (after the address ACK, after each controller ACK); rd_cnt_o
//     counts a byte once its 8 bits are clocked. A controller NACK ends the
//     read: SDA is released and the model is passive. A repeated START keeps
//     ptr (write pointer, Sr, read).
//   - START or STOP at any time restarts the byte state machine.
//   Clock stretching (3.1.9, l. 730-742): after seeing SCL fall the model
//   may hold it low (stretch_bit_ns, stretch_ack_ns); it never shortens a
//   high phase.
//   Bus clear (3.1.16, l. 1206-1208): wedge_bits models a target that holds
//   SDA low until the controller's recovery clocks free it.
//
//   err_cnt_o counts, at most once per event:
//     - a START or STOP after 1 to 8 rising SCL edges of a byte frame,
//       i.e. 2 to 9 rising edges counted in the frame when the condition is
//       seen (a legal Sr or STOP right after an acknowledge bit follows one
//       rising edge, the one of the clock it occurs in), while the model
//       tracks bytes (addressed or passive after a START);
//     - a START or STOP while the model transmits a byte (no controller NACK
//       seen first);
//     - a transmitted 1 read back as 0 on the rising SCL edge.
//   While this model's scl_stuck or sda_stuck is set the byte state machine
//   is held idle and counts nothing; a wedge counts nothing. Another
//   target's stuck or wedge knobs are seen as ordinary bus activity (its
//   SDA pull on an idle bus is a START, its release a STOP).
//   starts / stops count every START (repeated ones included) and STOP seen
//   with en_i = 1, whatever the address.
//
//   Test knobs (set hierarchically by the bench, all off after time 0):
//     stretch_bit_ns  hold SCL low this long after every falling SCL edge
//                     (0 = never)
//     stretch_ack_ns  hold SCL low this long after the falling SCL edge that
//                     ends the acknowledge bit of every byte of a transfer
//                     addressed to and acknowledged by this model (0 =
//                     never); the larger of the two applies
//     nack_addr       1: do not acknowledge ADDR (absent for that transfer)
//     nack_byte       NACK the n-th data byte of a write transfer, 1 = the
//                     pointer byte, counted from each START (0 = never)
//     scl_stuck       1: hold SCL low while set
//     sda_stuck       1: hold SDA low while set
//     wedge_bits      N > 0 (set while the bus is idle): pull SDA low at once
//                     and keep it low through the next N SCL clocks (rising
//                     edges); release it TVD_NS after the falling edge of the
//                     N-th clock, then wait for a START. Counts down as the
//                     clocks pass; writing 0 meanwhile releases SDA at once.
//                     Cancelled by en_i = 0 or a stuck knob.
//     mem[]           memory, initialised to mem[i] = i ^ 8'hA5
//     ptr             register pointer (bits above MEM_AW ignored)
//   Task clear_counters zeroes err_cnt_o, wr_cnt_o and rd_cnt_o.
//   en_i = 0: the bus is ignored, both lines released, knobs kept.
//   MEM_AW range: 1 to 8.
//----------------------------------------------------------------------------

`default_nettype none

/* verilator lint_off BLKSEQ */
/* verilator lint_off ZERODLY */
module i2c_target #(
    parameter [6:0] ADDR      = 7'h50,      // 7-bit target address
    parameter       MEM_AW    = 8,          // memory = 1<<MEM_AW bytes
    parameter real  TVD_NS    = 300.0       // data-valid delay: SDA changes this long after SCL falls (must stay < tLOW of the mode)
) (
    input  wire        en_i,                // 0: absent (ignores the bus, releases both lines)
    input  wire        scl_i,               // SCL line level
    input  wire        sda_i,               // SDA line level
    output wire        scl_pd_o,            // 1 = pull SCL low (clock stretching, stuck-low injection)
    output wire        sda_pd_o,            // 1 = pull SDA low
    output reg  [31:0] err_cnt_o,           // protocol errors seen
    output reg  [31:0] wr_cnt_o,            // data bytes written into memory (after the pointer byte)
    output reg  [31:0] rd_cnt_o             // bytes transmitted to the controller
);

localparam real   T_FILT_NS = 1.0;          // START/STOP confirmation delay
localparam        MEM_SZ    = 1 << MEM_AW;
localparam  [7:0] PTR_MASK  = 8'hFF >> (8 - MEM_AW);

localparam  [2:0] S_IDLE    = 3'd0;         // waiting for START
localparam  [2:0] S_ADDR    = 3'd1;         // receiving the address byte
localparam  [2:0] S_WR      = 3'd2;         // receiving data bytes
localparam  [2:0] S_RD      = 3'd3;         // transmitting data bytes
localparam  [2:0] S_SKIP    = 3'd4;         // passive: not addressed, NACK given or read ended
localparam  [2:0] S_WEDGE   = 3'd5;         // holding SDA low (wedge_bits)

// Test knobs
integer    stretch_bit_ns;
integer    stretch_ack_ns;
reg        nack_addr;
integer    nack_byte;
reg        scl_stuck;
reg        sda_stuck;
integer    wedge_bits;

// Memory and pointer
reg  [7:0] mem [0:MEM_SZ-1];
reg  [7:0] ptr;

// Condition counters
integer    starts;
integer    stops;

// Byte state machine
reg  [2:0] state;
reg  [3:0] bitn;                            // rising SCL edges in the current byte frame
reg  [7:0] shreg;
reg  [7:0] tx;
reg        rw;
reg        ours;                            // address acknowledged in this transfer
reg        mack;                            // controller acknowledged the last byte
reg        wr_nack;                         // the current write byte is answered with NACK
integer    byte_n;                          // data bytes of the current write transfer
integer    wedge_left;
integer    str;

// Line tracking
reg        hold;
reg        scl_n;
reg        sda_n;
reg        scl_q;
reg        sda_q;
real       scl_t;                           // time of the last SCL edge
real       sda_t;                           // time of the last SDA edge
real       own_t;                           // time of the last sda_pd_o change
reg        sda_tgl;                         // SDA edge seen: start the confirmation delay
reg        chk_tgl;                         // confirmation delay elapsed
reg        chk_q;
reg        wdg_tgl;                         // wedge_bits changed
reg        wdg_q;

// SDA drive
reg        sda_req;                         // requested SDA pull
reg        sda_imm;                         // apply the request at once
reg        sda_go;                          // request event
reg        sda_drv;

// SCL stretch
reg        str_go;                          // stretch event
real       str_end;                         // stretch deadline
reg        scl_str;

integer    i;

initial
  begin
     if ((MEM_AW < 1) || (MEM_AW > 8))
       begin
          $display("i2c_target: MEM_AW = %0d out of range 1-8", MEM_AW);
          $finish;
       end
     stretch_bit_ns = 0;
     stretch_ack_ns = 0;
     nack_addr      = 1'b0;
     nack_byte      = 0;
     scl_stuck      = 1'b0;
     sda_stuck      = 1'b0;
     wedge_bits     = 0;
     for (i = 0; i < MEM_SZ; i = i + 1)
       mem[i] = i[7:0] ^ 8'hA5;
     ptr        = 8'h00;
     starts     = 0;
     stops      = 0;
     err_cnt_o  = 32'd0;
     wr_cnt_o   = 32'd0;
     rd_cnt_o   = 32'd0;
     state      = S_IDLE;
     bitn       = 4'd0;
     shreg      = 8'h00;
     tx         = 8'h00;
     rw         = 1'b0;
     ours       = 1'b0;
     mack       = 1'b0;
     wr_nack    = 1'b0;
     byte_n     = 0;
     wedge_left = 0;
     str        = 0;
     hold       = 1'b0;
     scl_n      = 1'b1;
     sda_n      = 1'b1;
     scl_q      = 1'b1;
     sda_q      = 1'b1;
     scl_t      = -1.0;
     sda_t      = -1.0;
     own_t      = -1.0;
     sda_tgl    = 1'b0;
     chk_tgl    = 1'b0;
     chk_q      = 1'b0;
     wdg_tgl    = 1'b0;
     wdg_q      = 1'b0;
     sda_req    = 1'b0;
     sda_imm    = 1'b0;
     sda_go     = 1'b0;
     sda_drv    = 1'b0;
     str_go     = 1'b0;
     str_end    = 0.0;
     scl_str    = 1'b0;
  end

task clear_counters;
   begin
      err_cnt_o = 32'd0;
      wr_cnt_o  = 32'd0;
      rd_cnt_o  = 32'd0;
   end
endtask

// SDA request: applied TVD_NS later, or at once with imm
task sda_set;
   input v;
   input imm;
   begin
      if ((v != sda_req) || imm)
        begin
           sda_req = v;
           sda_imm = imm;
           sda_go  = ~sda_go;
        end
   end
endtask

task err_inc;
   err_cnt_o = err_cnt_o + 32'd1;
endtask

task fsm_reset;
   begin
      state      = S_IDLE;
      bitn       = 4'd0;
      ours       = 1'b0;
      wedge_left = 0;
   end
endtask

task load_tx;
   begin
      tx      = mem[ptr[MEM_AW-1:0]];
      ptr     = (ptr + 8'd1) & PTR_MASK;
      sda_set(~tx[7], 1'b0);
   end
endtask

//----------------------------------------------------------------------------
// Byte state machine
//----------------------------------------------------------------------------
always @(posedge scl_i or negedge scl_i or posedge sda_i or negedge sda_i or
         posedge chk_tgl or negedge chk_tgl or posedge en_i or negedge en_i or
         posedge wdg_tgl or negedge wdg_tgl)
  begin
     scl_n = (scl_i !== 1'b0);
     sda_n = (sda_i !== 1'b0);
     hold  = (en_i !== 1'b1) | scl_stuck | sda_stuck;

     if (sda_n != sda_q)
       begin
          sda_q   = sda_n;
          sda_t   = $realtime;
          sda_tgl = ~sda_tgl;
       end

     if (hold)
       begin
          if (state != S_IDLE)
            fsm_reset;
          wedge_bits = 0;
          sda_set(1'b0, 1'b1);
       end

     // Wedge request or abort from the bench
     if (wdg_tgl != wdg_q)
       begin
          wdg_q = wdg_tgl;
          if (!hold)
            begin
               if ((wedge_bits > 0) && (state != S_WEDGE))
                 begin
                    fsm_reset;
                    state      = S_WEDGE;
                    wedge_left = wedge_bits;
                    sda_set(1'b1, 1'b1);
                 end
               else if ((state == S_WEDGE) && (wedge_bits != wedge_left))
                 begin
                    if (wedge_bits > 0)
                      wedge_left = wedge_bits;
                    else if (wedge_left > 0)
                      begin
                         fsm_reset;
                         sda_set(1'b0, 1'b1);
                      end
                 end
            end
       end

     if (scl_n != scl_q)
       begin
          scl_q = scl_n;
          scl_t = $realtime;

          // Clock stretching
          if (!scl_n && (en_i === 1'b1))
            begin
               str = stretch_bit_ns;
               if (ours && (bitn == 4'd9) && (stretch_ack_ns > str))
                 str = stretch_ack_ns;
               if (str > 0)
                 begin
                    if (($realtime + str) > str_end)
                      str_end = $realtime + str;
                    str_go = ~str_go;
                 end
            end

          if (hold || (state == S_IDLE))
            begin
            end
          else if (scl_n)
            begin
               // Rising SCL edge: sample
               if (state == S_WEDGE)
                 begin
                    if (wedge_left > 0)
                      begin
                         wedge_left = wedge_left - 1;
                         wedge_bits = wedge_left;
                      end
                 end
               else
                 begin
                    if (bitn < 4'd8)
                      begin
                         shreg = {shreg[6:0], sda_n};
                         if ((state == S_RD) && tx[3'd7 - bitn[2:0]] && !sda_n)
                           err_inc;
                      end
                    else if (bitn == 4'd8)
                      mack = ~sda_n;
                    if (bitn < 4'd9)
                      bitn = bitn + 4'd1;
                 end
            end
          else
            begin
               // Falling SCL edge: next SDA drive
               if (state == S_WEDGE)
                 begin
                    if (wedge_left == 0)
                      begin
                         fsm_reset;
                         sda_set(1'b0, 1'b0);
                      end
                 end
               else if (bitn == 4'd8)
                 begin
                    // Acknowledge bit follows
                    case (state)
                      S_ADDR:
                        if ((shreg[7:1] == ADDR) && !nack_addr)
                          begin
                             ours = 1'b1;
                             rw   = shreg[0];
                             sda_set(1'b1, 1'b0);
                          end
                        else
                          state = S_SKIP;
                      S_WR:
                        begin
                           byte_n  = byte_n + 1;
                           wr_nack = (nack_byte > 0) && (byte_n == nack_byte);
                           if (!wr_nack)
                             begin
                                if (byte_n == 1)
                                  ptr = shreg & PTR_MASK;
                                else
                                  begin
                                     mem[ptr[MEM_AW-1:0]] = shreg;
                                     ptr      = (ptr + 8'd1) & PTR_MASK;
                                     wr_cnt_o = wr_cnt_o + 32'd1;
                                  end
                                sda_set(1'b1, 1'b0);
                             end
                        end
                      S_RD:
                        begin
                           rd_cnt_o = rd_cnt_o + 32'd1;
                           sda_set(1'b0, 1'b0);
                        end
                      default:
                        ;
                    endcase
                 end
               else if (bitn == 4'd9)
                 begin
                    // Acknowledge bit done
                    bitn = 4'd0;
                    sda_set(1'b0, 1'b0);
                    case (state)
                      S_ADDR:
                        if (rw)
                          begin
                             state = S_RD;
                             load_tx;
                          end
                        else
                          begin
                             state  = S_WR;
                             byte_n = 0;
                          end
                      S_WR:
                        if (wr_nack)
                          state = S_SKIP;
                      S_RD:
                        if (mack)
                          load_tx;
                        else
                          state = S_SKIP;
                      default:
                        ;
                    endcase
                 end
               else if ((state == S_RD) && (bitn != 4'd0))
                 sda_set(~tx[3'd7 - bitn[2:0]], 1'b0);
            end
       end

     // START / STOP, T_FILT_NS after the SDA edge
     if (chk_tgl != chk_q)
       begin
          chk_q = chk_tgl;
          if (!hold && (state != S_WEDGE) && scl_n && (scl_t < sda_t) &&
              (own_t != sda_t) && (($realtime - sda_t) > (0.5 * T_FILT_NS)))
            begin
               if ((state == S_RD) ||
                   ((state != S_IDLE) && (bitn > 4'd1)))
                 err_inc;
               sda_set(1'b0, 1'b0);
               bitn = 4'd0;
               ours = 1'b0;
               if (!sda_n)
                 begin
                    starts = starts + 1;
                    state  = S_ADDR;
                    byte_n = 0;
                 end
               else
                 begin
                    stops = stops + 1;
                    state = S_IDLE;
                 end
            end
       end
  end

//----------------------------------------------------------------------------
// Delays and event trackers (explicit event controls: a plain
// always @(x) without a delay would be combinational logic in Verilator)
//----------------------------------------------------------------------------
always @(sda_tgl)
  begin
     #(T_FILT_NS);
     chk_tgl = ~chk_tgl;
  end

always
  begin
     @(wedge_bits);
     wdg_tgl = ~wdg_tgl;
  end

// A request arriving during the wait is applied at its end
always @(sda_go)
  begin
     if (!sda_imm)
       #(TVD_NS);
     sda_drv = sda_req;
  end

// SCL held low until str_end, which a new stretch may extend
always @(str_go)
  begin
     scl_str = 1'b1;
     while (($realtime + 0.05) < str_end)
       #(str_end - $realtime);
     scl_str = 1'b0;
  end

assign scl_pd_o = (en_i === 1'b1) & (scl_str | scl_stuck);
assign sda_pd_o = (en_i === 1'b1) & (sda_drv | sda_stuck);

always
  begin
     @(sda_pd_o);
     own_t = $realtime;
  end

endmodule
/* verilator lint_on ZERODLY */
/* verilator lint_on BLKSEQ */

`default_nettype wire
