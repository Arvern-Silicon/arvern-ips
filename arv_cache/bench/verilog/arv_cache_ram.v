//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    arv_cache_ram
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : arv_cache_ram.v
// Module Description : Behavioural model of one cache's memories, for the
//                      RAM port of arv_icache / arv_dcache (the caches do not
//                      instantiate it): per way one tag RAM and one data RAM,
//                      each a single-port synchronous RAM (one read or one
//                      write per cycle).
//                        + read: address and enable in a cycle, data on the
//                          output in the next cycle
//                        + the output holds while the RAM is not enabled
//                        + a write leaves the output unchanged here; the
//                          contract allows any value until the next read
//                          (ARV_CACHE_RAM_Q_WRITE_RANDOM: a random one)
//                        + ARV_CACHE_RAM_Q_IDLE_RANDOM (bench negative
//                          control only): a random output while not enabled,
//                          which breaks the contract
//                        + data RAM writes are byte-masked
//                      One enable per way: a read enables every way, a write
//                      only the way written.
//                      SRAM macros or FPGA block RAM with these properties
//                      replace it; FPGA tools infer block RAM from it.
//----------------------------------------------------------------------------
`default_nettype none

module  arv_cache_ram #(
    parameter               WAYS     = 1,                 // ways (one tag RAM and one data RAM each)
    parameter               TAG_W    = 16,                // tag RAM word width (tag bits)
    parameter               SET_AW   = 9,                 // tag RAM address width (sets)
    parameter               DATA_AW  = 12                 // data RAM address width (sets x words per line)
) (
    input  wire                  clk_i,                   // clock

// TAG RAMS (common address, per-way write enable)
    input  wire       [WAYS-1:0] tag_en_i,                // per-way: read or write this cycle
    input  wire       [WAYS-1:0] tag_we_i,                // per-way write enable (0: read)
    input  wire     [SET_AW-1:0] tag_addr_i,              // set
    input  wire      [TAG_W-1:0] tag_wdata_i,             // tag written
    output wire [WAYS*TAG_W-1:0] tag_rdata_o,             // per-way tag read

// DATA RAMS (common address, per-way byte write enable)
    input  wire       [WAYS-1:0] data_en_i,               // per-way: read or write this cycle
    input  wire     [WAYS*4-1:0] data_we_i,               // per-way byte write enable (all 0: read)
    input  wire    [DATA_AW-1:0] data_addr_i,             // {set, word}
    input  wire           [31:0] data_wdata_i,            // word written
    output wire    [WAYS*32-1:0] data_rdata_o             // per-way word read
);

genvar gw;
generate
for (gw = 0; gw < WAYS; gw = gw + 1) begin : g_way

    reg  [TAG_W-1:0] tag_mem  [0:(1<<SET_AW)-1];
    reg  [TAG_W-1:0] tag_q;
    reg       [31:0] data_mem [0:(1<<DATA_AW)-1];
    reg       [31:0] data_q;

    always @(posedge clk_i) begin
        if (tag_en_i[gw]) begin
            if (tag_we_i[gw]) begin
                tag_mem[tag_addr_i] <= tag_wdata_i;
`ifdef ARV_CACHE_RAM_Q_WRITE_RANDOM
                tag_q <= $random;
`endif
            end else
                tag_q <= tag_mem[tag_addr_i];
        end
`ifdef ARV_CACHE_RAM_Q_IDLE_RANDOM
        else tag_q <= $random;
`endif
    end

    always @(posedge clk_i) begin
        if (data_en_i[gw]) begin
            if (|data_we_i[gw*4 +: 4]) begin
`ifdef ARV_CACHE_RAM_Q_WRITE_RANDOM
                data_q <= $random;
`endif
                if (data_we_i[gw*4+0]) data_mem[data_addr_i][ 7: 0] <= data_wdata_i[ 7: 0];
                if (data_we_i[gw*4+1]) data_mem[data_addr_i][15: 8] <= data_wdata_i[15: 8];
                if (data_we_i[gw*4+2]) data_mem[data_addr_i][23:16] <= data_wdata_i[23:16];
                if (data_we_i[gw*4+3]) data_mem[data_addr_i][31:24] <= data_wdata_i[31:24];
            end else begin
                data_q <= data_mem[data_addr_i];
            end
        end
`ifdef ARV_CACHE_RAM_Q_IDLE_RANDOM
        else data_q <= $random;
`endif
    end

    assign tag_rdata_o [gw*TAG_W +: TAG_W] = tag_q;
    assign data_rdata_o[gw*32    +: 32   ] = data_q;

end
endgenerate

endmodule
`default_nettype wire
