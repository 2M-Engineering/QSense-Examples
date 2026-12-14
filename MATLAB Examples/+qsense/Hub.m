classdef Hub < qsense.Device
    % A QSense hub with up to 9 peripherals (Python: hub.Hub).
    %
    % peripherals is a cell array of qsense.Sensor ([] where no sensor is
    % connected yet). Peripheral and relay handles are 1-based in MATLAB and
    % converted to the 0-based wire handles internally.
    %
    % Events: peripheralConnected / peripheralDisconnected (arg: 1-based index),
    % downloadHubPacketReceived (arg: struct(name, packet)), downloadFailed
    % (arg: MException), downloadDone.

    properties (Constant)
        DATA_FILE_NAME = 'data.txt'
    end

    properties
        peripherals = {}
        peripheralConnected
        peripheralDisconnected
        downloadHubPacketReceived
        downloadFailed
        downloadDone
    end

    properties (Dependent)
        dataSize
        status
        whitelist
    end

    properties (Access = private)
        hOnRelayData
    end

    methods
        function obj = Hub()
            obj@qsense.Device();
            obj.peripheralConnected = qsense.Event();
            obj.peripheralDisconnected = qsense.Event();
            obj.downloadHubPacketReceived = qsense.Event();
            obj.downloadFailed = qsense.Event();
            obj.downloadDone = qsense.Event();
            obj.hOnRelayData = @obj.onRelayData_;
        end

        function v = get.dataSize(obj)
            if isempty(obj.ctrl)
                v = 0;
            else
                v = mod(obj.ctrl.hubDataSize - qsense.MemMap.CTRL_SIZE_HUB, 2^32);
            end
        end

        function v = get.status(obj)
            if isempty(obj.ctrl)
                v = 0;
            else
                v = obj.ctrl.hubStatus;
            end
        end

        function v = get.whitelist(obj)
            if isempty(obj.ctrl)
                v = zeros(1, 0, 'uint64');
            else
                v = obj.ctrl.hubWhitelist;
            end
        end

        function disconnect(obj)
            disconnect@qsense.Device(obj);
            for i = 1:numel(obj.peripherals)
                p = obj.peripherals{i};
                if ~isempty(p)
                    p.disconnect();
                end
            end
        end

        function reset(obj)
            reset@qsense.Device(obj);
            obj.peripherals = {};
        end

        function relaySetLedAnimation(obj, handle, red, green, blue, animation)
            % handle: 1-based peripheral index.
            try
                if obj.ble.connected
                    obj.ble.relayWriteMemory(handle - 1, qsense.MemMap.ADDR_UI_STATE, ...
                        uint8([animation, blue, green, red]));
                end
            catch
            end
        end

        function startLogging(obj)
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            try
                obj.write_(qsense.MemMap.ADDR_START_TIME, ...
                    typecast(uint32(qsense.localNowSeconds()), 'uint8'));
            catch ME
                qsense.debugLog('Start logging failed', ME);
            end
        end

        function stopLogging(obj)
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            try
                obj.ble.writeMemory(qsense.MemMap.ADDR_STOP_TIME, ...
                    typecast(uint32(qsense.localNowSeconds()), 'uint8'));
            catch ME
                qsense.debugLog('Stop logging failed', ME);
            end
        end

        function startDownload(obj, drive, minTimestamp)
            % Read data.txt from the hub's drive, then truncate it to its header.
            %
            % Only packets with seconds > minTimestamp are reported; the others
            % are lost when the file is truncated.
            if nargin < 3
                minTimestamp = 0;
            end
            mm = qsense.MemMap;
            obj.assertConnected_();
            if isempty(drive) || ~isfolder(drive)
                error('qsense:FileNotFound', 'Drive does not exist.');
            end
            path = fullfile(drive, obj.DATA_FILE_NAME);
            names = {qsense.uintToHex(obj.address)};
            try
                f = fopen(path, 'rb');
                if f < 0
                    error('qsense:FileNotFound', 'Could not open %s', path);
                end
                closer = onCleanup(@() fclose(f));
                header = fread(f, mm.CTRL_SIZE_HUB, '*uint8').';
                if numel(header) < mm.CTRL_SIZE_HUB
                    obj.downloadFailed.emit(obj, MException('qsense:Download', 'Empty file'));
                    return
                end
                obj.ctrl = qsense.MemMapCtrl(header);
                wl = obj.ctrl.hubWhitelist;
                for i = 1:numel(wl)
                    names{end+1} = qsense.uintToHex(wl(i)); %#ok<AGROW>
                end
                psz = qsense.StreamPacket.PACKET_SIZE;
                block = psz * numel(names);
                while true
                    chunk = fread(f, block, '*uint8').';
                    if numel(chunk) ~= block
                        break
                    end
                    for k = 1:numel(names)
                        packet = qsense.StreamPacket(chunk((k-1)*psz+1:k*psz));
                        if packet.seconds > minTimestamp
                            obj.downloadHubPacketReceived.emit(obj, struct('name', names{k}, 'packet', packet));
                        end
                    end
                end
                clear closer     % close the file before it is rewritten
                obj.ctrl.hubDataSize = mm.CTRL_SIZE_HUB;
                writeFile(path, obj.ctrl.toBytes());
                obj.downloadDone.emit(obj);
            catch ex
                obj.downloadFailed.emit(obj, ex);
            end
        end

        function setupHubConfig(obj, drive, whitelist, mode, samplingRate, buffering, ...
                                accRange, gyroRange, algorithm, autocalibrateOn)
            if obj.type ~= qsense.DeviceType.HUB
                error('qsense:NotAHub', ['The QSense Motion Device is not a hub. ' ...
                    'This method can only be called on hub devices.']);
            end
            if isempty(drive) || ~isfolder(drive)
                error('qsense:FileNotFound', 'Drive does not exist.');
            end
            c = obj.ctrl;
            c.hubStartTime = 0;
            c.hubStopTime = 0;
            c.hubButtonStartEnable = 0;
            c.hubWhitelist = uint64(whitelist(:).');
            c.dataMode = mode;
            s5 = bitor(bitor(bitor(bitand(double(c.state(5)), 3), bitshift(accRange, 2)), ...
                bitshift(gyroRange, 4)), 128 * double(logical(autocalibrateOn)));
            c.state(5) = uint8(bitand(s5, 255));
            c.state(6) = uint8(bitand(bitor(bitand(samplingRate, 15), bitshift(buffering, 4)), 255));
            c.algorithmSelection = algorithm;

            obj.mode = mode;
            obj.samplingRate = samplingRate;
            obj.accSensitivity = accRange;
            obj.gyrSensitivity = gyroRange;
            obj.autoCalibrationOn = logical(autocalibrateOn);

            c.esbRadio = randi([1, 126]);
            c.hubMode = 1;
            writeFile(fullfile(drive, obj.DATA_FILE_NAME), c.toBytes());
        end

        function onData(obj, sender, e)
            mm = qsense.MemMap;
            st = qsense.DeviceState;
            if e.address == mm.CTRL_ADDR && numel(e.data) == mm.CTRL_SIZE_HUB
                obj.applyCtrl_(e.data);
                if obj.state == st.INITIALIZING
                    obj.peripherals = cell(1, numel(obj.whitelist));
                    obj.sendTime_();
                end
                if obj.state >= st.CONNECTED && obj.state <= st.FIELD_MAPPING ...
                        && obj.type == qsense.DeviceType.HUB
                    obj.updatePeripherals_();
                end
                obj.checkPin_();
            elseif e.address == mm.DATA_ADDR && obj.streamingData
                if isempty(obj.ctrl) || ~any(e.data(1:8))
                    return
                end
                n = numel(obj.whitelist);
                packets = qsense.StreamPacket(e.data).split(n + 1);
                obj.streamPacketReceived.emit(obj, packets{1});
                for i = 1:n
                    p = obj.peripherals{i};
                    if ~isempty(p) && p.isConnected
                        p.streamPacketReceived.emit(p, packets{i + 1});
                    end
                end
            end
        end
    end

    methods (Access = protected)
        function n = ctrlSize_(~)
            n = qsense.MemMap.CTRL_SIZE_HUB;
        end

        function h = handlers_(obj)
            h = [handlers_@qsense.Device(obj); {obj.ble.relayData, obj.hOnRelayData}];
        end

        function afterCalibrationWrite_(obj, newState, data)
            if obj.type ~= qsense.DeviceType.HUB
                return
            end
            obj.ble.relayWriteMemory(255, qsense.MemMap.ADDR_STATE, data, true);   % broadcast
            if newState == qsense.DeviceState.FIELD_MAPPING
                for i = 1:numel(obj.peripherals)
                    if ~isempty(obj.peripherals{i})
                        obj.peripherals{i}.magFieldMappingProgress = 0;
                    end
                end
            end
        end
    end

    methods (Access = private)
        function updatePeripherals_(obj)
            status = obj.status;
            wl = obj.whitelist;
            n = numel(obj.peripherals);
            isConn = @(i) bitand(bitshift(status, -16), bitshift(1, i - 1)) ~= 0;   % i is 1-based

            for i = 1:n
                p = obj.peripherals{i};
                if (isempty(p) || ~p.isConnected) && isConn(i)
                    obj.peripherals{i} = qsense.Sensor(wl(i));
                    obj.peripheralConnected.emit(obj, i);
                elseif ~isempty(p) && p.isConnected && ~isConn(i)
                    obj.peripheralDisconnected.emit(obj, i);
                    p.disconnect();
                end
            end
            for i = 1:n
                if isConn(i)
                    obj.ble.relayReadMemory(i - 1, qsense.MemMap.CTRL_ADDR, ...
                        qsense.MemMap.CTRL_SIZE, i ~= 1);
                end
            end
        end

        function onRelayData_(obj, sender, e)
            idx = e.handle + 1;
            if idx > numel(obj.peripherals)
                return
            end
            p = obj.peripherals{idx};
            if ~isempty(p) && p.isConnected
                p.onData(sender, e);
            end
        end
    end
end

function writeFile(path, bytes)
f = fopen(path, 'wb');
if f < 0
    error('qsense:FileWrite', 'Could not write %s', path);
end
c = onCleanup(@() fclose(f));
fwrite(f, bytes, 'uint8');
end
