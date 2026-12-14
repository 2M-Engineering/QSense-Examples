classdef StreamPacket < handle
    % One decoded data packet (Python: stream_packet.StreamPacket).
    %
    % Differences from Python, to be idiomatic in MATLAB:
    %   quaternions        Nx4 double, columns [w x y z]
    %   freeAcceleration   1x3 double
    %   raw                1xN struct array with fields acc, gyr, mag (each 1x3 or empty)
    %   acc / gyr / mag    (dependent) Nx3 matrices, or [] when not in this mode

    properties (Constant)
        PACKET_SIZE = 237
    end

    properties
        dataMode = 0
        interference = 0
        buffering = 0
        battery = 0
        annotation = 0
        seconds = 0
        milliseconds = 0
        syncOk = false
        raw = struct('acc', {}, 'gyr', {}, 'mag', {})
        quaternions = zeros(0, 4)
        freeAcceleration = zeros(1, 0)
    end

    properties (Dependent)
        timestamp
        acc
        gyr
        mag
    end

    methods
        function obj = StreamPacket(buf)
            if nargin > 0 && ~isempty(buf)
                buf = uint8(buf(:).');
                if numel(buf) ~= qsense.StreamPacket.PACKET_SIZE
                    error('qsense:StreamPacket:WrongSize', 'Wrong PacketSize');
                end
                obj.parse_(buf);
            end
        end

        function t = get.timestamp(obj)
            t = datetime(1970, 1, 1) + seconds(obj.seconds) + milliseconds(obj.milliseconds);
        end

        function v = get.acc(obj)
            v = obj.channel_('acc');
        end

        function v = get.gyr(obj)
            v = obj.channel_('gyr');
        end

        function v = get.mag(obj)
            v = obj.channel_('mag');
        end

        function packets = split(obj, count)
            % Split a hub packet into one packet per device (hub first).
            % Returns a 1xcount cell array of StreamPacket.
            dm = qsense.DataMode;
            packets = cell(1, count);
            for k = 1:count
                p = qsense.StreamPacket();
                p.dataMode = obj.dataMode;
                p.buffering = obj.buffering;
                p.seconds = obj.seconds;
                p.milliseconds = obj.milliseconds;
                p.interference = obj.interference;
                p.battery = obj.battery;
                p.annotation = obj.annotation;
                p.syncOk = obj.syncOk;
                if obj.dataMode == dm.RAW
                    p.raw = obj.raw(k);
                elseif obj.dataMode == dm.GYRO100_ACC100
                    p.raw = obj.raw([k, k + count]);
                elseif obj.dataMode == dm.QUAT100_ACC50 || obj.dataMode == dm.QUAT100_MAG50
                    p.raw = obj.raw(k);
                    p.quaternions = obj.quaternions([k, k + count], :);
                else
                    error('qsense:StreamPacket:WrongMode', 'Wrong data mode');
                end
                packets{k} = p;
            end
        end
    end

    methods (Access = private)
        function v = channel_(obj, field)
            if isempty(obj.raw) || isempty(obj.raw(1).(field))
                v = [];
                return
            end
            v = vertcat(obj.raw.(field));
        end

        function parse_(obj, buf)
            dm = qsense.DataMode;
            sc = qsense.Scale;
            mode = bitand(double(buf(1)), 15);
            obj.dataMode = mode;
            obj.buffering = bitshift(double(buf(1)), -4);
            obj.seconds = qsense.readLE(buf, 1, 4);
            obj.milliseconds = qsense.readLE(buf, 5, 2) * 1.25;
            if mode == 0 && obj.buffering == 0 && obj.seconds == 0
                return    % empty packet
            end
            obj.interference = bitand(double(buf(8)), 7);
            obj.battery = bitshift(double(buf(8)), -3);
            obj.annotation = double(buf(9));
            obj.syncOk = bitand(double(buf(10)), 1) == 1;
            accScale = sc.ACC(bitshift(bitand(double(buf(10)), 48), -4) + 1);
            gyrScale = sc.GYR(bitshift(bitand(double(buf(10)), 14), -1) + 1);
            n = obj.buffering;

            if mode == dm.MIXED
                obj.quaternions = f32(buf, 10, 4);
                obj.freeAcceleration = f32(buf, 26, 3);
                obj.raw = parseRaws(n, @(j) parseRaw9(buf, 38 + 18*j, accScale, gyrScale, true, true, true));
            elseif mode == dm.RAW
                obj.raw = parseRaws(n, @(j) parseRaw9(buf, 10 + 18*j, accScale, gyrScale, true, true, true));
            elseif mode == dm.QUAT
                q = zeros(n, 4);
                for j = 0:n-1
                    q(j+1, :) = f32(buf, 10 + 16*j, 4);
                end
                obj.quaternions = q;
            elseif mode == dm.OPTIMIZED
                obj.quaternions = int16Quats(buf, n);
                obj.raw = parseRaws(n, @(j) parseRaw9(buf, 90 + 12*j, accScale, gyrScale, true, true, false));
            elseif mode == dm.QUAT_MAG
                obj.quaternions = int16Quats(buf, n);
                obj.raw = parseRaws(n, @(j) parseRaw9(buf, 90 + 6*j, 0, 0, false, false, true));
            elseif mode == dm.QUAT100_ACC50 || mode == dm.QUAT100_MAG50
                count = bufferingCount(n);
                isAcc = mode == dm.QUAT100_ACC50;
                obj.quaternions = int16Quats(buf, count);
                obj.raw = parseRaws(floor(count / 2), ...
                    @(j) parseRaw9(buf, 170 + 6*j, accScale, gyrScale, isAcc, false, ~isAcc));
            elseif mode == dm.GYRO100_ACC100
                % The format always carries 20 samples; the C# code fails for other values.
                if bufferingCount(n) ~= 20
                    error('qsense:StreamPacket:Buffering', 'Gyro100Acc100 requires buffering of 20');
                end
                packed = [buf(11:235), uint8([0 0])];
                raws = repmat(struct('acc', zeros(1,0), 'gyr', zeros(1,0), 'mag', zeros(1,0)), 1, 20);
                for i = 0:19
                    v = zeros(1, 6);
                    for k = 0:5
                        v(k+1) = readPacked(15, i*6 + k, packed);
                    end
                    raws(i+1).acc = v(1:3) * accScale * 2;
                    raws(i+1).gyr = v(4:6) * gyrScale * 2;
                end
                obj.raw = raws;
            end
        end
    end
end

% ---- local helpers -------------------------------------------------------

function v = f32(buf, offset, count)
% count little-endian float32 values starting at a 0-based offset, as double.
v = double(typecast(buf(offset+1:offset+4*count), 'single'));
end

function raws = parseRaws(n, fcn)
raws = repmat(struct('acc', zeros(1,0), 'gyr', zeros(1,0), 'mag', zeros(1,0)), 1, n);
for j = 0:n-1
    raws(j+1) = fcn(j);
end
if n == 0
    raws = struct('acc', {}, 'gyr', {}, 'mag', {});
end
end

function r = parseRaw9(buf, pos, accScale, gyrScale, hasAcc, hasGyr, hasMag)
% Python: Raw9Dof.parse. Each included channel is three int16 values times a scale.
r = struct('acc', zeros(1,0), 'gyr', zeros(1,0), 'mag', zeros(1,0));
names = {'acc', 'gyr', 'mag'};
scales = [accScale, gyrScale, qsense.Scale.MAG];
included = [hasAcc, hasGyr, hasMag];
for c = 1:3
    if included(c)
        r.(names{c}) = double(typecast(buf(pos+1:pos+6), 'int16')) * scales(c);
        pos = pos + 6;
    end
end
end

function q = int16Quats(buf, count)
% Python: _int16_quats. Normalised quaternions from int16 values / 32767.
q = zeros(count, 4);
for j = 0:count-1
    v = double(typecast(buf(10+8*j+1:10+8*j+8), 'int16')) / 32767.0;
    nrm = sqrt(sum(v .^ 2));
    if nrm == 0
        q(j+1, :) = NaN;         % same as System.Numerics
    else
        q(j+1, :) = v / nrm;
    end
end
end

function c = bufferingCount(n)
% Python: _BUFFERING_COUNT (note 11 -> 20 samples and 12 -> 40 samples).
switch n
    case {1, 2, 4, 5, 8, 10}
        c = n;
    case 11
        c = 20;
    case 12
        c = 40;
    otherwise
        error('qsense:StreamPacket:Buffering', 'Unknown buffering value %d', n);
end
end

function value = readPacked(dataBits, index, buf)
% Read the index-th signed dataBits-wide value from a bit-packed buffer.
bitPos = index * dataBits;
byteIndex = floor(bitPos / 8);
bitIndex = mod(bitPos, 8);
word = typecast(buf(byteIndex+1:byteIndex+4), 'uint32');
value = double(bitand(bitshift(word, -bitIndex), uint32(2^dataBits - 1)));
if bitand(value, 2^(dataBits - 1)) ~= 0
    value = value - 2^dataBits;
end
end
