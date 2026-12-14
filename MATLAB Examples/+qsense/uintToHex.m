function s = uintToHex(value)
%UINTTOHEX Uppercase hex of an unsigned integer without leading zeros.
%   Python: format(value, "X"). Exact for the full uint64 range.
bytes = typecast(uint64(value), 'uint8');      % little-endian
s = qsense.bytesToHex(fliplr(bytes));
s = regexprep(s, '^0+(?=.)', '');
end
