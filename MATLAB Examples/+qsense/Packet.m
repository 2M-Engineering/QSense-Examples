classdef Packet
    % Wire packet: 1-byte opcode, 4-byte address, 2-byte length (little-endian),
    % followed by the payload.

    properties
        type = 0
        address = 0
        length = 0
        data = zeros(1, 0, 'uint8')
    end

    methods
        function obj = Packet(type, address, length, data)
            if nargin > 0
                obj.type = type;
                obj.address = address;
                obj.length = length;
                obj.data = uint8(data(:).');
            end
        end

        function b = toBytes(obj)
            d = uint8(obj.data(:).');
            b = [uint8(obj.type), ...
                 typecast(uint32(obj.address), 'uint8'), ...
                 typecast(uint16(obj.length), 'uint8'), ...
                 d];
        end
    end

    methods (Static)
        function p = fromBytes(raw)
            raw = uint8(raw(:).');
            if numel(raw) < 7
                error('qsense:Packet:TooShort', ...
                      'Packet needs at least 7 bytes, got %d', numel(raw));
            end
            p = qsense.Packet(double(raw(1)), ...
                              double(typecast(raw(2:5), 'uint32')), ...
                              double(typecast(raw(6:7), 'uint16')), ...
                              raw(8:end));
        end
    end
end
