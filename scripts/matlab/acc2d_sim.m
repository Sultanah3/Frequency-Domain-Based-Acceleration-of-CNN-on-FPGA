function img_done = acc2d_sim(data_in, valid_in, bias, B, K, H, COUT)
%ACC2D_SIM  What acc2d.v computes, for the Simulink model (testbench only).
%   Adds every NC x NC block from ifft2d at its place (overlap-add), crops to
%   HO x HO and adds the bias words (bias, COUT x 1, from the bias ROM block),
%   as acc2d writes them to SDRAM.
%   Block order as the model sends it: tile by tile (raster), all COUT filters
%   of a tile, inside a block row by row.
%   At the last sample the result (HO x HO x COUT words) goes to acc_out in the
%   base workspace and img_done rises.

coder.extrinsic('assignin');

NC = B + K - 1;  NT = ceil(H / B);  HO = H - K + 1;  NG = (NT-1)*B + NC;

persistent Y c r m tc tr
if isempty(Y)
    Y = zeros(NG, NG, COUT);
    c = 0;  r = 0;  m = 0;  tc = 0;  tr = 0;
end

img_done = false;
if valid_in
    Y(tr*B+r+1, tc*B+c+1, m+1) = Y(tr*B+r+1, tc*B+c+1, m+1) + double(data_in);

    c = c + 1;
    if c == NC, c = 0;  r = r + 1; end
    if r == NC, r = 0;  m = m + 1; end
    if m == COUT, m = 0;  tc = tc + 1; end
    if tc == NT, tc = 0;  tr = tr + 1; end
    if tr == NT
        tr = 0;
        assignin('base', 'acc_out', Y(K:K+HO-1, K:K+HO-1, :) + reshape(bias, 1, 1, []));
        img_done = true;
    end
end
end
