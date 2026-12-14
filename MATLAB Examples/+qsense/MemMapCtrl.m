classdef MemMapCtrl < handle
    % Device control block parsing and hub configuration serialisation
    % (Python: memmap.MemMapCtrl). This is a handle class because the hub code
    % mutates the block in place.
    %
    % state is a 1x6 uint8 vector: bytes 1-4 are the status flags read from
    % 0x1A, bytes 5-6 are the configuration bytes read from 0x2A.
    % id and address are uint64; hubWhitelist is a 1xN uint64 row vector.

    properties
        whoAmI = 0
        id = uint64(0)
        address = uint64(0)
        version = 0
        battery = 0
        motionLevel = 0
        pin = 0
        uiState = 0
        time = 0
        milliseconds = 0
        state = []
        name = ''
        dataMode = 0
        esbRadio = 0
        hubMode = 0
        annotation = 0
        algorithmSelection = 0
        logging = false
        packetCount = 0
        hubSyncStatus = 0
        hubButtonStartEnable = 0
        hubDataSize = 0
        hubStatus = 0
        hubStartTime = 0
        hubStopTime = 0
        hubWhitelist = zeros(1, 0, 'uint64')
        hubSamplingCounter = zeros(1, 0)
    end

    methods
        function obj = MemMapCtrl(buf)
            mm = qsense.MemMap;
            buf = uint8(buf(:).');
            n = numel(buf);

            if n >= 4
                obj.whoAmI = qsense.readLE(buf, mm.ADDR_WHOAMI, 4);
            end
            if n >= 12
                obj.id = qsense.readLE(buf, mm.ADDR_ID, 8);
            end
            if n >= 20
                obj.address = qsense.readLE(buf, mm.ADDR_ADDRESS, 8);
            end
            if n >= 24
                obj.version = qsense.readLE(buf, mm.ADDR_VERSION, 4);
            end
            isSensor = obj.whoAmI == mm.WHOAMI;

            if n >= 25
                obj.battery = qsense.readLE(buf, mm.ADDR_BATTERY, 1);
            end
            if n >= 26
                obj.motionLevel = qsense.readLE(buf, mm.ADDR_MOTION_LEVEL, 1) / 255.0;
            end
            if n >= 30
                obj.state = zeros(1, 6, 'uint8');
                a = mm.ADDR_OFFSET_COMPENSATED;
                obj.state(1:4) = buf(a+1:a+4);
            end
            if ~isSensor && n >= 31
                obj.hubSyncStatus = qsense.readLE(buf, mm.ADDR_SYNC_STATUS, 1);
            end
            if n >= 32
                obj.milliseconds = qsense.readLE(buf, mm.ADDR_100HZ_TICKS, 1) * 10;
            end
            if n >= 36
                obj.pin = qsense.readLE(buf, mm.ADDR_PIN, 4);
            end
            if n >= 40
                obj.time = qsense.readLE(buf, mm.ADDR_TIME, 4);
            end
            if n >= 41
                obj.annotation = qsense.readLE(buf, mm.ADDR_ANNOTATION, 1);
            end
            if n >= 42
                if isSensor
                    obj.logging = qsense.readLE(buf, mm.ADDR_LOGGING, 1) == 1;
                else
                    obj.hubButtonStartEnable = qsense.readLE(buf, mm.ADDR_BUTTON_START_ENABLE, 1);
                end
            end
            if n >= 44
                a = mm.ADDR_STATE;
                obj.state(5:6) = buf(a+1:a+2);
            end
            if n >= 48
                obj.uiState = qsense.readLE(buf, mm.ADDR_UI_STATE, 4);
            end
            if n >= 60
                a = mm.ADDR_DEVICE_NAME;
                raw = double(buf(a+1:a+12));
                raw(raw >= 128) = 63;            % non-ASCII -> '?'
                obj.name = char(raw);
                if ~isSensor
                    obj.name(obj.name == char(0)) = [];
                end
            end
            if n >= 61
                obj.dataMode = qsense.readLE(buf, mm.ADDR_DATA_MODE, 1);
            end
            if n >= 62
                obj.esbRadio = qsense.readLE(buf, mm.ADDR_ESB_RADIO, 1);
            end
            if n >= 63
                obj.hubMode = qsense.readLE(buf, mm.ADDR_HUB_MODE, 1);
            end
            if n >= 64
                obj.algorithmSelection = qsense.readLE(buf, mm.ADDR_ALGORITHM_SELECTION, 1);
            end
            if n >= 85
                obj.packetCount = qsense.readLE(buf, mm.ADDR_PACKET_COUNT, 4);
            end

            if isSensor
                if obj.version < mm.LOGGING_MIN_VERSION
                    obj.packetCount = 0;
                end
                return
            end

            if n == mm.CTRL_SIZE_HUB
                obj.hubDataSize = qsense.readLE(buf, mm.ADDR_DATA_SIZE, 4);
                obj.hubStatus = qsense.readLE(buf, mm.ADDR_STATUS, 4);
                obj.hubStartTime = qsense.readLE(buf, mm.ADDR_START_TIME, 4);
                obj.hubStopTime = qsense.readLE(buf, mm.ADDR_STOP_TIME, 4);
                count = min(9, qsense.readLE(buf, mm.ADDR_WHITELIST + 54, 2));
                wl = zeros(1, count, 'uint64');
                for i = 0:count-1
                    a = mm.ADDR_WHITELIST + i * 6;
                    wl(i+1) = typecast([buf(a+1:a+6), uint8([0 0])], 'uint64');
                end
                obj.hubWhitelist = wl;
                a = mm.ADDR_SAMPLING_COUNTER;
                obj.hubSamplingCounter = double(typecast(buf(a+1:a+40), 'uint32'));
            end
            if isempty(obj.name)
                h = qsense.uintToHex(obj.id);
                obj.name = ['QSMHub-' h(1:min(4, numel(h)))];
            end
        end

        function out = toBytes(obj)
            % Hub configuration block. Same bytes as the C# ToByteArray (except time).
            mm = qsense.MemMap;
            out = zeros(1, mm.CTRL_SIZE_HUB, 'uint8');

            out = putLE(out, mm.ADDR_WHOAMI, uint32(obj.whoAmI));
            out = putLE(out, mm.ADDR_ID, uint64(obj.id));
            out = putLE(out, mm.ADDR_ADDRESS, uint64(obj.address));
            out = putLE(out, mm.ADDR_VERSION, uint32(obj.version));
            out(mm.ADDR_BATTERY + 1) = uint8(bitand(obj.battery, 255));
            out(mm.ADDR_MOTION_LEVEL + 1) = uint8(bitand(fix(obj.motionLevel * 255), 255));
            % Bytes 0x1A-0x1D stay zero, as in the original.
            out(mm.ADDR_SYNC_STATUS + 1) = uint8(obj.hubSyncStatus);
            out = putLE(out, mm.ADDR_PIN, uint32(obj.pin));
            out = putLE(out, mm.ADDR_TIME, uint32(qsense.localNowSeconds()));
            out(mm.ADDR_ANNOTATION + 1) = uint8(obj.annotation);
            out(mm.ADDR_BUTTON_START_ENABLE + 1) = uint8(obj.hubButtonStartEnable);
            out(mm.ADDR_STATE + 1:mm.ADDR_STATE + 2) = obj.state(5:6);
            out = putLE(out, mm.ADDR_UI_STATE, uint32(obj.uiState));
            nameBytes = qsense.asciiBytes(obj.name);
            nameBytes = nameBytes(1:min(12, numel(nameBytes)));
            out(mm.ADDR_DEVICE_NAME + 1:mm.ADDR_DEVICE_NAME + numel(nameBytes)) = nameBytes;
            out(mm.ADDR_DATA_MODE + 1) = uint8(obj.dataMode);
            out(mm.ADDR_ESB_RADIO + 1) = uint8(obj.esbRadio);
            out(mm.ADDR_HUB_MODE + 1) = uint8(obj.hubMode);
            out(mm.ADDR_ALGORITHM_SELECTION + 1) = uint8(obj.algorithmSelection);
            out = putLE(out, mm.ADDR_DATA_SIZE, uint32(obj.hubDataSize));
            out = putLE(out, mm.ADDR_STATUS, uint32(obj.hubStatus));
            out = putLE(out, mm.ADDR_START_TIME, uint32(obj.hubStartTime));
            out = putLE(out, mm.ADDR_STOP_TIME, uint32(obj.hubStopTime));
            if numel(obj.hubWhitelist) > 9
                error('qsense:Whitelist', 'The hub whitelist holds at most 9 addresses');
            end
            out = putLE(out, mm.ADDR_WHITELIST + 54, uint16(numel(obj.hubWhitelist)));
            for i = 1:numel(obj.hubWhitelist)
                start = mm.ADDR_WHITELIST + (i - 1) * 6;
                full = typecast(uint64(obj.hubWhitelist(i)), 'uint8');
                out(start+1:start+6) = full(1:6);
            end
            for i = 1:numel(obj.hubSamplingCounter)
                out = putLE(out, mm.ADDR_SAMPLING_COUNTER + 4 * (i - 1), uint32(obj.hubSamplingCounter(i)));
            end
        end
    end
end

function out = putLE(out, offset, value)
% Write a typed integer little-endian at a 0-based offset.
b = typecast(value, 'uint8');
out(offset+1:offset+numel(b)) = b;
end
