function [Y, b] = golden_conv1(root)
%GOLDEN_CONV1  Reference output of AlexNet conv1, stride 1, no bias, double precision.
%   [Y, b] = golden_conv1(root)
%   Y : 217 x 217 x 96, cross-correlation of the test image (uint8 / 255) with W
%   b : 96 x 1 bias, returned separately (not added to Y)
%   Inputs are the same files the model and the board use:
%   resources/fujian_mountain_227.png and vectors/phase1_inputs.mat.

if nargin < 1, root = fullfile(fileparts(mfilename('fullpath')), '..', '..'); end

X = double(imresize(imread(fullfile(root, 'resources', 'fujian_mountain_227.png')), [227 227])) / 255;
p = load(fullfile(root, 'vectors', 'phase1_inputs.mat'), 'W', 'b');
W = double(p.W);
b = double(p.b(:));

[K, ~, Cin, Cout] = size(W);
Y = zeros(size(X,1)-K+1, size(X,2)-K+1, Cout);
for m = 1:Cout
    for c = 1:Cin
        Y(:,:,m) = Y(:,:,m) + conv2(X(:,:,c), rot90(W(:,:,c,m), 2), 'valid');
    end
end
end
