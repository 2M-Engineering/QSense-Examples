function s = bytesToHex(b)
%BYTESTOHEX Convert bytes to an uppercase hex string (two characters per byte).
if isempty(b)
    s = '';
    return
end
b = double(b(:).');
digits = '0123456789ABCDEF';
hi = floor(b / 16);
lo = mod(b, 16);
s = reshape([digits(hi + 1); digits(lo + 1)], 1, []);
end
