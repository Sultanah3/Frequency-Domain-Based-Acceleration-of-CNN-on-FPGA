function r = oaa_metrics(Y, Yref, name)
%OAA_METRICS  SNR of a conv1 result against the golden. Both inputs without bias.
%   r = oaa_metrics(Y, Yref)          returns the metrics
%   r = oaa_metrics(Y, Yref, name)    also prints one line
%   r.layer  : 10*log10(sum(Yref.^2) / sum(err.^2)) over the whole layer, dB
%   r.filter : the same for each filter (Cout x 1), dB
%   r.worst  : lowest filter SNR, r.iworst its filter index (0-based, as on the board)
%   r.maxerr : largest absolute error

e = Y - Yref;
r.layer  = 10*log10(sum(Yref(:).^2) / sum(e(:).^2));
r.filter = 10*log10(squeeze(sum(Yref.^2, [1 2]) ./ sum(e.^2, [1 2])));
[r.worst, i] = min(r.filter);
r.iworst = i - 1;
r.maxerr = max(abs(e(:)));

if nargin > 2
    fprintf('%-9s layer %6.2f dB | filter min %6.2f (m = %d), median %6.2f, max %6.2f dB | max|err| %.3g\n', ...
            name, r.layer, r.worst, r.iworst, median(r.filter), max(r.filter), r.maxerr);
end
end
