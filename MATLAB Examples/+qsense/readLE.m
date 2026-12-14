function v = readLE(buf, offset, nbytes)
%READLE Read an unsigned little-endian integer from a uint8 row vector.
%   v = qsense.readLE(buf, offset, nbytes)   offset is 0-based (as in the device
%   memory map). nbytes is 1, 2, 4 or 8. Returns double, except 8 bytes which
%   returns uint64 (so 64-bit ids and addresses keep full precision).
seg = buf(offset+1:offset+nbytes);
switch nbytes
    case 1
        v = double(seg);
    case 2
        v = double(typecast(seg, 'uint16'));
    case 4
        v = double(typecast(seg, 'uint32'));
    case 8
        v = typecast(seg, 'uint64');
    otherwise
        error('qsense:readLE', 'Unsupported size %d', nbytes);
end
end
