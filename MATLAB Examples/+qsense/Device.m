classdef (Abstract) Device < handle
    % Common behaviour of Sensor and Hub (Python: device.Device).
    %
    % Events (handlers are called as handler(sender, arg)):
    %   batteryReceived, deviceNameChanged, magFieldMappingDone, motionLevelReceived,
    %   stateReceived, streamPacketReceived, initializationDone,
    %   memoryAccessWasDisabled, communicationError
    %
    % stateReceived passes a struct with the fields isOffsetCompensationOn,
    % isOffsetCompensated, isMagFieldMappingOn, isMagFieldMapped,
    % magFieldMappingProgress, accSensitivity, gyroSensitivity, isAutoCalibrationOn,
    % samplingRate, dataBuffering, connectionInterval, magFieldMapQuality.

    properties
        name = ''
        serialNumber = ''
        version = ''
        battery = 0
        connectionInterval = 0
        motionLevel = 0
        accSensitivity = 0
        gyrSensitivity = 0
        dataBuffering = 0
        samplingRate = 0
        mode = qsense.DataMode.MIXED
        magFieldMapped = false
        magneticFieldMappingOn = false
        offsetCompensated = false
        offsetCompensationOn = false
        autoCalibrationOn = false
        magFieldMappingProgress = 0
        isPeripheral = false
        address = uint64(0)
        id = uint64(0)

        batteryReceived
        deviceNameChanged
        magFieldMappingDone
        motionLevelReceived
        stateReceived
        streamPacketReceived
        initializationDone
        memoryAccessWasDisabled
        communicationError
    end

    properties (Dependent)
        type
        isConnected
        isInitializing
        isStreaming
        isLogging
        maxPacketSize
        algorithmSelection
        isTimeSyncEnabled
        isTimeSyncMaster
    end

    properties (Access = protected)
        state = qsense.DeviceState.DISCONNECTED
        parser = []
        ble
        ctrl = []
        streamingData = false
        accScale = 0
        gyrScale = 0
        prevState = []
        hOnData
        hOnTx
        hOnWriteComplete
        hOnReceived
        hOnMappingState
    end

    methods (Abstract)
        startLogging(obj)
        stopLogging(obj)
        onData(obj, sender, e)   % internal: called with each completed read/stream
    end

    methods
        function obj = Device()
            obj.ble = qsense.Ble2M();
            obj.batteryReceived = qsense.Event();
            obj.deviceNameChanged = qsense.Event();
            obj.magFieldMappingDone = qsense.Event();
            obj.motionLevelReceived = qsense.Event();
            obj.stateReceived = qsense.Event();
            obj.streamPacketReceived = qsense.Event();
            obj.initializationDone = qsense.Event();
            obj.memoryAccessWasDisabled = qsense.Event();
            obj.communicationError = qsense.Event();
            obj.hOnData = @obj.onData;
            obj.hOnTx = @obj.onTx_;
            obj.hOnWriteComplete = @obj.onWriteComplete_;
            obj.hOnReceived = @obj.onReceived_;
            obj.hOnMappingState = @obj.onMappingState_;
            obj.clearInfo_();
        end

        % ---- properties ------------------------------------------------
        function t = get.type(obj)
            if isempty(obj.ctrl) || obj.ctrl.whoAmI == qsense.MemMap.WHOAMI
                t = qsense.DeviceType.SENSOR;
            else
                t = qsense.DeviceType.HUB;
            end
        end

        function tf = get.isConnected(obj)
            st = qsense.DeviceState;
            tf = obj.state ~= st.DISCONNECTED && obj.state ~= st.INITIALIZING;
        end

        function tf = get.isInitializing(obj)
            tf = obj.state == qsense.DeviceState.INITIALIZING;
        end

        function tf = get.isStreaming(obj)
            tf = obj.state == qsense.DeviceState.STREAMING;
        end

        function tf = get.isLogging(obj)
            if isempty(obj.ctrl)
                tf = false;
            elseif obj.type == qsense.DeviceType.SENSOR
                tf = obj.ctrl.logging;
            else
                tf = bitand(obj.ctrl.hubStatus, 1) ~= 0;
            end
        end

        function v = get.maxPacketSize(obj)
            v = obj.ble.maxPacketSize;
        end

        function set.maxPacketSize(obj, v)
            obj.ble.maxPacketSize = v;
        end

        function v = get.algorithmSelection(obj)
            v = obj.ctrl.algorithmSelection;
        end

        function tf = get.isTimeSyncEnabled(obj)
            tf = ~isempty(obj.ctrl) && bitand(obj.ctrl.esbRadio, 127) ~= 0;
        end

        function tf = get.isTimeSyncMaster(obj)
            tf = obj.isTimeSyncEnabled && bitand(obj.ctrl.esbRadio, 128) ~= 0;
        end

        % ---- connection ------------------------------------------------
        function init(obj, parser)
            % parser: a qsense.Communication (or [] when none).
            h = obj.handlers_();
            for i = 1:size(h, 1)
                h{i, 1}.add(h{i, 2});
            end
            if ~isempty(parser)
                obj.parser = parser;
                parser.dataReceived.add(obj.hOnReceived);
            end
            % Enable memory writes on the device.
            obj.ble.writeMemory(qsense.MemMap.ADDR_PIN, typecast(uint32(qsense.MemMap.PIN), 'uint8'));
            obj.state = qsense.DeviceState.INITIALIZING;
        end

        function disconnect(obj)
            obj.state = qsense.DeviceState.DISCONNECTED;
            if ~isempty(obj.parser)
                obj.parser.dataReceived.remove(obj.hOnReceived);
                obj.parser = [];
            end
            h = obj.handlers_();
            for i = 1:size(h, 1)
                h{i, 1}.remove(h{i, 2});
            end
            obj.ble.dispose();
            obj.ble = qsense.Ble2M();
            obj.streamingData = false;
            obj.battery = 0.0;
            auto = obj.autoCalibrationOn;
            obj.clearCalibration_();
            obj.autoCalibrationOn = auto;
        end

        function reset(obj)
            obj.disconnect();
            obj.ctrl = [];
            obj.id = uint64(0);
            obj.address = uint64(0);
            obj.clearInfo_();
        end

        function readMemory(obj)
            st = qsense.DeviceState;
            obj.assertConnected_();
            if obj.state >= st.CONNECTED && obj.state <= st.FIELD_MAPPING
                obj.ble.readMemory(qsense.MemMap.CTRL_ADDR, obj.ctrlSize_());
            end
        end

        % ---- configuration ---------------------------------------------
        function setAccSensitivity(obj, value)
            if obj.isPeripheral, return; end
            d = double(obj.configBytes_());
            d(1) = bitand(bitor(bitand(d(1), 243), bitshift(value, 2)), 255);
            obj.write_(qsense.MemMap.ADDR_STATE, uint8(d));
            obj.accScale = qsense.Scale.ACC(value + 1);
        end

        function setGyrSensitivity(obj, value)
            if obj.isPeripheral, return; end
            d = double(obj.configBytes_());
            d(1) = bitand(bitor(bitand(d(1), 15), bitshift(value, 4)), 255);
            obj.write_(qsense.MemMap.ADDR_STATE, uint8(d));
            obj.gyrScale = qsense.Scale.GYR(value + 1);
        end

        function setDataBuffering(obj, value)
            if obj.isPeripheral, return; end
            d = double(obj.configBytes_());
            d(2) = bitand(bitor(bitshift(value, 4), bitand(d(2), 15)), 255);
            obj.write_(qsense.MemMap.ADDR_STATE, uint8(d));
            obj.dataBuffering = value;
        end

        function setSamplingRate(obj, value)
            if obj.isPeripheral, return; end
            d = double(obj.configBytes_());
            d(2) = bitor(bitand(value, 15), bitand(d(2), 240));
            obj.write_(qsense.MemMap.ADDR_STATE, uint8(d));
            obj.samplingRate = value;
        end

        function setSensorConfig(obj, accSens, gyrSens, samplingRate, buffering, autocalibrateOn)
            if nargin < 6
                autocalibrateOn = false;
            end
            if obj.isPeripheral, return; end
            current = obj.configBytes_();
            d = double(current);
            d(1) = bitand(bitor(bitor(bitor(bitand(d(1), 3), bitshift(accSens, 2)), ...
                bitshift(gyrSens, 4)), 128 * double(logical(autocalibrateOn))), 255);
            d(2) = bitand(bitor(bitand(samplingRate, 15), bitshift(buffering, 4)), 255);
            data = uint8(d);
            if ~isequal(data, current)
                obj.write_(qsense.MemMap.ADDR_STATE, data);
            end
            obj.accScale = qsense.Scale.ACC(accSens + 1);
            obj.gyrScale = qsense.Scale.GYR(gyrSens + 1);
            obj.samplingRate = samplingRate;
            obj.dataBuffering = buffering;
        end

        function setDataMode(obj, value)
            if obj.isPeripheral || ~obj.ble.connected, return; end
            obj.write_(qsense.MemMap.ADDR_DATA_MODE, uint8(value));
            obj.mode = value;
        end

        function setDeviceName(obj, name)
            if obj.isPeripheral || ~obj.ble.connected, return; end
            b = qsense.asciiBytes(name);
            b = b(1:min(12, numel(b)));
            b(end+1:12) = 0;
            obj.write_(qsense.MemMap.ADDR_DEVICE_NAME, b);
            obj.name = name;
            obj.deviceNameChanged.emit(obj, name);
        end

        function setAlgorithm(obj, value)
            if obj.isPeripheral || ~obj.ble.connected, return; end
            obj.write_(qsense.MemMap.ADDR_ALGORITHM_SELECTION, uint8(value));
            obj.ctrl.algorithmSelection = value;
        end

        function setAnnotation(obj, value)
            obj.assertConnected_();
            if ~obj.isPeripheral
                obj.write_(qsense.MemMap.ADDR_ANNOTATION, uint8(value));
            end
        end

        % ---- calibration -----------------------------------------------
        function enableAutocalibration(obj)
            obj.changeConfig_(128, 255);
        end

        function disableAutocalibration(obj)
            obj.changeConfig_(0, 127);
        end

        function startMagFieldMapping(obj)
            obj.calibrate_(qsense.DeviceState.FIELD_MAPPING, 2, 255, true);
        end

        function stopMagFieldMapping(obj)
            obj.calibrate_(qsense.DeviceState.CONNECTED, 0, 253, true);
        end

        function startOffsetCompensation(obj)
            obj.calibrate_(qsense.DeviceState.OFFSET_COMPENSATION, 1, 255, false);
        end

        % ---- synchronisation -------------------------------------------
        function startSync(obj, networkKey, isMaster)
            if nargin < 3
                isMaster = false;
            end
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            obj.write_(qsense.MemMap.ADDR_ESB_RADIO, ...
                uint8(bitor(bitand(networkKey, 127), 128 * double(logical(isMaster)))));
            obj.write_(qsense.MemMap.ADDR_HUB_MODE, uint8(2));
        end

        function stopSync(obj)
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            obj.write_(qsense.MemMap.ADDR_ESB_RADIO, uint8(0));
            obj.write_(qsense.MemMap.ADDR_HUB_MODE, uint8(0));
        end

        % ---- streaming -------------------------------------------------
        function startStreaming(obj)
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            obj.state = qsense.DeviceState.STREAMING;
            try
                % Set before sending, so a fast reply is not dropped.
                obj.streamingData = true;
                if obj.ble.connected
                    if obj.type == qsense.DeviceType.HUB
                        address = qsense.MemMap.DATA_ADDR;
                    else
                        address = qsense.MemMap.CONF_ADDR;
                    end
                    obj.ble.streamMemory(address, qsense.MemMap.CONF_SIZE);
                end
            catch ME
                obj.streamingData = false;
                qsense.debugLog('Start streaming failed', ME);
            end
        end

        function stopStreaming(obj)
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            obj.state = qsense.DeviceState.CONNECTED;
            try
                if obj.ble.connected
                    obj.ble.abort();
                end
                obj.streamingData = false;
            catch ME
                qsense.debugLog('Stop streaming failed', ME);
            end
        end
    end

    methods (Access = protected)
        function n = ctrlSize_(~)
            n = qsense.MemMap.CTRL_SIZE;
        end

        function h = handlers_(obj)
            % Nx2 cell: {event, handler}. Subclasses may append more rows.
            h = {obj.ble.data, obj.hOnData; ...
                 obj.ble.tx, obj.hOnTx; ...
                 obj.ble.writeComplete, obj.hOnWriteComplete};
        end

        function afterCalibrationWrite_(~, ~, ~)
            % Hook for Hub.
        end

        function clearInfo_(obj)
            obj.name = '';
            obj.serialNumber = '';
            obj.version = '';
            obj.battery = 0.0;
            obj.connectionInterval = 0.0;
            obj.motionLevel = 0.0;
            obj.accSensitivity = 0;
            obj.gyrSensitivity = 0;
            obj.dataBuffering = 0;
            obj.samplingRate = 0;
            obj.mode = qsense.DataMode.MIXED;
            obj.clearCalibration_();
        end

        function clearCalibration_(obj)
            obj.magFieldMapped = false;
            obj.magneticFieldMappingOn = false;
            obj.offsetCompensated = false;
            obj.offsetCompensationOn = false;
            obj.autoCalibrationOn = false;
            obj.magFieldMappingProgress = 0;
        end

        function assertConnected_(obj)
            if obj.state == qsense.DeviceState.DISCONNECTED
                error('qsense:NotConnected', ...
                    ['The QSense Motion Device is not connected. ' ...
                     'Make sure that you call init() before calling this method.']);
            end
        end

        function b = configBytes_(obj)
            b = uint8(obj.ctrl.state(5:6));
        end

        function write_(obj, address, data)
            if obj.ble.connected
                obj.ble.writeMemory(address, uint8(data(:).'));
            end
        end

        function data = modifyConfig_(obj, setBits, keepMask)
            data = obj.configBytes_();
            data(1) = uint8(bitor(bitand(double(data(1)), keepMask), setBits));
            obj.write_(qsense.MemMap.ADDR_STATE, data);
        end

        function changeConfig_(obj, setBits, keepMask)
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            try
                obj.modifyConfig_(setBits, keepMask);
            catch ME
                qsense.debugLog('Writing configuration failed', ME);
            end
        end

        function calibrate_(obj, newState, setBits, keepMask, resetProgress)
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            obj.state = newState;
            if resetProgress
                obj.stateReceived.remove(obj.hOnMappingState);
                if newState == qsense.DeviceState.FIELD_MAPPING
                    obj.stateReceived.add(obj.hOnMappingState);
                end
            end
            try
                if obj.ble.connected
                    data = obj.modifyConfig_(setBits, keepMask);
                    obj.afterCalibrationWrite_(newState, data);
                    if resetProgress
                        obj.magFieldMappingProgress = 0;
                    end
                end
                obj.streamingData = false;
            catch ME
                qsense.debugLog('Calibration command failed', ME);
            end
        end

        % ---- incoming and outgoing data --------------------------------
        function onReceived_(obj, ~, text)
            try
                obj.ble.receive(qsense.hexToBytes(text));
            catch ME
                qsense.debugLog('Receive failed', ME);
                obj.communicationError.emit(obj);
            end
        end

        function onTx_(obj, ~, packet)
            try
                if ~isempty(obj.parser)
                    obj.parser.write(qsense.bytesToHex(packet));
                end
            catch ME
                qsense.debugLog('Write failed', ME);
                obj.communicationError.emit(obj);
            end
        end

        function onWriteComplete_(obj, ~, e)
            mm = qsense.MemMap;
            if e.address == mm.ADDR_PIN
                obj.ble.readMemory(mm.CTRL_ADDR, obj.ctrlSize_());
            elseif e.address == mm.ADDR_TIME && numel(e.data) == 4 ...
                    && obj.state == qsense.DeviceState.INITIALIZING
                obj.initializationDone.emit(obj, obj.serialNumber);
                obj.state = qsense.DeviceState.CONNECTED;
            end
        end

        function onMappingState_(obj, ~, e)
            obj.magFieldMappingProgress = e.magFieldMappingProgress;
            if obj.magFieldMappingProgress == 100
                obj.stateReceived.remove(obj.hOnMappingState);
                obj.state = qsense.DeviceState.CONNECTED;
                obj.magFieldMappingDone.emit(obj);
            end
        end

        function args = extractState_(obj, s)
            s = double(s);
            obj.offsetCompensated = s(1) == 1;
            obj.magFieldMapped = s(2) == 1;
            obj.magFieldMappingProgress = s(3) * 10;
            obj.connectionInterval = s(4) * 1.25;
            obj.offsetCompensationOn = bitand(s(5), 1) == 1;
            obj.magneticFieldMappingOn = bitand(s(5), 2) == 1;   % always false, as in C#
            obj.accSensitivity = bitshift(bitand(s(5), 12), -2);
            obj.gyrSensitivity = bitshift(bitand(s(5), 112), -4);
            obj.autoCalibrationOn = bitand(s(5), 128) ~= 0;
            obj.samplingRate = bitand(s(6), 15);
            obj.dataBuffering = bitshift(s(6), -4);
            args = struct( ...
                'isOffsetCompensationOn', obj.offsetCompensationOn, ...
                'isOffsetCompensated', obj.offsetCompensated, ...
                'isMagFieldMappingOn', obj.magneticFieldMappingOn, ...
                'isMagFieldMapped', obj.magFieldMapped, ...
                'magFieldMappingProgress', obj.magFieldMappingProgress, ...
                'accSensitivity', obj.accSensitivity, ...
                'gyroSensitivity', obj.gyrSensitivity, ...
                'isAutoCalibrationOn', obj.autoCalibrationOn, ...
                'samplingRate', obj.samplingRate, ...
                'dataBuffering', obj.dataBuffering, ...
                'connectionInterval', obj.connectionInterval, ...
                'magFieldMapQuality', qsense.MagFieldMapQuality.BAD);
        end

        function applyCtrl_(obj, data)
            % Update public fields from a control block and raise change events.
            c = qsense.MemMapCtrl(data);
            obj.ctrl = c;
            obj.id = c.id;
            obj.address = c.address;
            idHex = qsense.uintToHex(c.id);
            obj.serialNumber = upper([qsense.uintToHex(c.address) '-' idHex(1:min(4, numel(idHex)))]);
            v = c.version;
            obj.version = sprintf('v%d.%d.%d', bitand(bitshift(v, -16), 255), ...
                bitand(bitshift(v, -8), 255), bitand(v, 255));
            oldName = obj.name;
            oldBattery = obj.battery;
            oldMotion = obj.motionLevel;
            nm = c.name;
            k = find(nm == char(0), 1);
            if ~isempty(k)
                nm = nm(1:k-1);
            end
            obj.name = nm;
            obj.battery = double(c.battery);
            obj.motionLevel = c.motionLevel;
            obj.mode = c.dataMode;

            newState = obj.extractState_(c.state);
            if obj.state == qsense.DeviceState.OFFSET_COMPENSATION && newState.isOffsetCompensated
                obj.state = qsense.DeviceState.CONNECTED;
            end
            % StateUpdate in C#
            newState = obj.extractState_(c.state);
            obj.accScale = qsense.Scale.ACC(newState.accSensitivity + 1);
            obj.gyrScale = qsense.Scale.GYR(newState.gyroSensitivity + 1);
            if ~isequal(obj.prevState, c.state)
                obj.prevState = c.state;
                obj.stateReceived.emit(obj, newState);
            end

            if ~strcmp(oldName, obj.name)
                obj.deviceNameChanged.emit(obj, obj.name);
            end
            if oldBattery ~= obj.battery
                obj.batteryReceived.emit(obj, obj.battery);
            end
            if oldMotion ~= obj.motionLevel
                obj.motionLevelReceived.emit(obj, obj.motionLevel);
            end
        end

        function sendTime_(obj)
            obj.ble.writeMemory(qsense.MemMap.ADDR_TIME, ...
                typecast(uint32(qsense.localNowSeconds()), 'uint8'));
        end

        function checkPin_(obj)
            mm = qsense.MemMap;
            if ~ismember(obj.ctrl.pin, [mm.PIN, mm.PIN_TEST])
                obj.memoryAccessWasDisabled.emit(obj, obj.serialNumber);
            end
        end
    end
end
