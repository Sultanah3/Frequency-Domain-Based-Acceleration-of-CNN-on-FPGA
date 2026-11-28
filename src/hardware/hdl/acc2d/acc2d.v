`timescale 1ns / 1ps

// Overlap-add accumulator.
// Adds every NC x NC block from ifft2d into the output image in SDRAM.
// The FIFO holds the raw samples only. Position, crop, first touch and
// address are worked out on the read side, since the samples leave the
// FIFO in the order they arrived. A sample outside the valid region is
// dropped in one cycle. The first touch of a pixel writes sample + bias;
// later touches read, add and write. The filters are processed in passes
// of COUT_PASS (one kernel set per pass). Within a pass, blocks arrive tile
// by tile in raster order, all COUT_PASS filters of a tile before the next.
//   address = OUT_BASE + 4 * (m * HO * HO + row * HO + col)
// Every counter that enters the address has a twin register that steps by
// a constant with it and clears with it, so no multiplier is used.
// ready_out drops when the FIFO has no room for two more blocks.
module acc2d #(
    parameter B         = 64,
    parameter K         = 11,
    parameter H         = 227,
    parameter COUT      = 96,
    parameter COUT_PASS = 2,
    parameter OUT_BASE  = 32'h0
) (
    input  wire               clk,
    input  wire               reset,
    input  wire signed [24:0] data_in,
    input  wire               valid_in,
    output wire               ready_out,
    output reg                img_done,
    output wire        [31:0] avm_address,
    output wire               avm_read,
    output wire               avm_write,
    output wire        [31:0] avm_writedata,
    input  wire        [31:0] avm_readdata,
    input  wire               avm_readdatavalid,
    input  wire               avm_waitrequest
);

  localparam NC = B + K - 1;  // block side
  localparam NT = (H + B - 1) / B;  // tiles per side
  localparam HO = H - K + 1;  // output side
  localparam GW = $clog2(NT * B + K);  // full-convolution coordinate width
  localparam NP = COUT / COUT_PASS;  // passes
  localparam MW = COUT_PASS > 1 ? $clog2(COUT_PASS) : 1;
  localparam PW = NP > 1 ? $clog2(NP) : 1;
  localparam [22:0] FS = HO * HO;  // one filter plane

  localparam IDLE = 2'd0, RD = 2'd1, RD_WAIT = 2'd2, WR = 2'd3;
  reg [1:0] state;

  // 1. FIFO: raw samples from ifft2d
  wire signed [24:0] fifo_q;
  wire               fifo_empty, fifo_almost_full;
  wire               pop = state == IDLE && !fifo_empty;

  acc2d_fifo u_fifo (
      .aclr       (reset),
      .clock      (clk),
      .data       (data_in),
      .wrreq      (valid_in),
      .rdreq      (pop),
      .almost_full(fifo_almost_full),
      .empty      (fifo_empty),
      .q          (fifo_q)
  );

  assign ready_out = !fifo_almost_full;

  // 2. Position of the sample at the FIFO head: column c and row r in the
  // block, filter mp in the pass, tile column tc, tile row tr and pass p.
  // Twin registers:
  //   roff   = r * HO
  //   trbase = tr * B * HO
  //   mpoff  = mp * FS
  //   pm     = p * COUT_PASS,  poff = p * COUT_PASS * FS
  reg [$clog2(NC)-1:0] c, r;
  reg [MW-1:0] mp;
  reg [$clog2(NT)-1:0] tc, tr;
  reg [PW-1:0] p;
  reg [6:0] pm;
  reg [22:0] roff, trbase, mpoff, poff;

  wire c_end = c == NC - 1;
  wire r_end = r == NC - 1;
  wire mp_end = mp == COUT_PASS - 1;
  wire tc_end = tc == NT - 1;
  wire tr_end = tr == NT - 1;
  wire p_end = p == NP - 1;

  always @(posedge clk or posedge reset)
    if (reset) {p, tr, tc, mp, r, c, pm, roff, trbase, mpoff, poff} <= 0;
    else if (pop) begin
      c <= c_end ? 0 : c + 1'b1;
      if (c_end) begin
        r    <= r_end ? 0 : r + 1'b1;
        roff <= r_end ? 0 : roff + HO;
        if (r_end) begin
          mp    <= mp_end ? 0 : mp + 1'b1;
          mpoff <= mp_end ? 0 : mpoff + FS;
          if (mp_end) begin
            tc <= tc_end ? 0 : tc + 1'b1;
            if (tc_end) begin
              tr     <= tr_end ? 0 : tr + 1'b1;
              trbase <= tr_end ? 0 : trbase + B * HO;
              if (tr_end) begin
                p    <= p_end ? 0 : p + 1'b1;
                pm   <= p_end ? 0 : pm + COUT_PASS;
                poff <= p_end ? 0 : poff + COUT_PASS * FS;
              end
            end
          end
        end
      end
    end

  // Filter m and its plane offset m * HO * HO
  wire [6:0] m = pm + mp;
  wire [22:0] mbase = poff + mpoff;

  // 3. Crop to the valid region, first touch (the tiles above and to the left
  // came earlier) and the word address of the pixel. B is a power of two,
  // so tr * B and tc * B are shifts.
  wire [GW-1:0] gr = tr * B + r;
  wire [GW-1:0] gc = tc * B + c;
  wire keep = gr >= K - 1 && gr < K - 1 + HO && gc >= K - 1 && gc < K - 1 + HO;
  wire first = (r >= K - 1 || tr == 0) && (c >= K - 1 || tc == 0);
  wire [22:0] addr = mbase + trbase + roff + gc - ((K - 1) * HO + (K - 1));

  // 4. Bias of filter m. The ROM registers its address, so bias follows m one
  // cycle late. That only differs on the first sample of a block, popped
  // right after a dropped sample; r = c = 0 is never a kept first touch,
  // so the late value is never added.
  wire signed [15:0] bias;

  bias_rom u_bias_rom (
      .address(m),
      .clock  (clk),
      .q      (bias)
  );

  // 5. Memory side: write on the first touch, otherwise read, add and write.
  // Avalon requests are held while waitrequest is high.
  reg [22:0] wr_addr;
  reg [31:0] wdata;

  always @(posedge clk or posedge reset)
    if (reset) state <= IDLE;
    else
      case (state)
        IDLE:    if (pop && keep) state <= first ? WR : RD;
        RD:      if (!avm_waitrequest) state <= RD_WAIT;
        RD_WAIT: if (avm_readdatavalid) state <= WR;
        WR:      if (!avm_waitrequest) state <= IDLE;
      endcase

  always @(posedge clk)
    if (pop) begin
      wr_addr <= addr;
      wdata   <= fifo_q + (first ? bias : 16'sd0);
    end else if (state == RD_WAIT && avm_readdatavalid) wdata <= wdata + avm_readdata;

  // 6. The last output pixel belongs to the last tile of the last pass only,
  // so its write ends the image
  always @(posedge clk or posedge reset)
    if (reset) img_done <= 1'b0;
    else img_done <= state == WR && !avm_waitrequest && wr_addr == COUT * HO * HO - 1;

  assign avm_address   = OUT_BASE + {wr_addr, 2'b00};
  assign avm_read      = state == RD;
  assign avm_write     = state == WR;
  assign avm_writedata = wdata;

endmodule