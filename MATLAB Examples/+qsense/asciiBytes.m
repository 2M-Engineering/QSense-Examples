function b = asciiBytes(text)
%ASCIIBYTES Encode text as ASCII bytes; characters above 127 become '?'.
%   Python: text.encode("ascii", "replace")
v = double(char(text));
v(v > 127) = 63;
b = uint8(v(:).');
if isempty(b)
    b = zeros(1, 0, 'uint8');
end
end
