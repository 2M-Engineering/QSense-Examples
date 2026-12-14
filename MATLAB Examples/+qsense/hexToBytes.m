function b = hexToBytes(text)
%HEXTOBYTES Convert a hex string to a uint8 row vector.
%   Returns an empty vector (and logs) if the text contains non-hex characters.
%   A trailing odd nibble is dropped.
text = char(text);
v = double(text(:).');
isDigit = v >= 48 & v <= 57;
isUpper = v >= 65 & v <= 70;
isLower = v >= 97 & v <= 102;
if ~all(isDigit | isUpper | isLower)
    qsense.debugLog('Corrupt packet');
    b = zeros(1, 0, 'uint8');
    return
end
n = floor(numel(v) / 2) * 2;
v = v(1:n);
d = zeros(1, n);
d(isDigit(1:n)) = v(isDigit(1:n)) - 48;
d(isUpper(1:n)) = v(isUpper(1:n)) - 55;
d(isLower(1:n)) = v(isLower(1:n)) - 87;
d = reshape(d, 2, []);
b = uint8(d(1, :) * 16 + d(2, :));
if isempty(b)
    b = zeros(1, 0, 'uint8');
end
end
