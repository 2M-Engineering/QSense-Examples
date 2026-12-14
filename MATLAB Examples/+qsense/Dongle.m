classdef Dongle < handle
    % QSense wireless BLE USB dongle with up to 13 sensors/hubs (Python: dongle.Dongle).
    %
    %   d = qsense.Dongle('COM3');           % or '/dev/ttyACM0'
    %   d.startScanning();
    %
    % devices is a 1x13 cell array of qsense.Sensor (or qsense.Hub). Channel
    % indexes in events and in devices{} are 1-based.
    %
    % Events: sensorConnected / sensorDisconnected (arg: channel index),
    % dongleScanStopped, communicationError, deviceCommunicationError (arg: channel index).
    %
    % Timers and serial callbacks only run while MATLAB is idle, so use pause()
    % or drawnow in scripts. Call close() (or delete the object) when finished.

    properties (Constant)
        MAX_NODES = 13
        DEVICE_NAME = ['QSense' char(0)]
        PREFIX = '$'
        POSTFIX = newline
        OPCODE_RECEIVE = 'R'
        OPCODE_CONNECT = 'C'
        OPCODE_DISCONNECT = 'D'
        OPCODE_STOPSCAN = 'I'
        OPCODE_STATUS = 'S'
        OPCODE_CONNECT_WHITELIST = 'W'
        OPCODE_TRANSMIT = 'T'

        % Channel status values sent by the dongle
        STATUS_IDLE = 0
        STATUS_SCANNING = 1
        STATUS_CONNECTED = 2
    end

    properties
        devices = {}
        sensorConnected
        sensorDisconnected
        dongleScanStopped
        communicationError
        deviceCommunicationError
    end

    properties (Dependent)
        comport
        isScanning
    end

    properties (Access = private)
        parser = []
        channels = {}
        packetIndex = 0
        opcode = ''
        hiNibble = 0
        dataBuffer = []
        maxDataSize = 0
        notifyConnection = false(1, 13)
        scanStarted = false
        readTimer
        hOnPortData
        hOnDeviceInitialized
        hOnDeviceCommError
        hOnMemoryAccessDisabled
    end

    methods
        function obj = Dongle(port)
            % port: serial port of the QSense wireless BLE USB dongle.
            obj.hOnPortData = @obj.onPortData_;
            obj.hOnDeviceInitialized = @obj.onDeviceInitialized_;
            obj.hOnDeviceCommError = @obj.onDeviceCommunicationError_;
            obj.hOnMemoryAccessDisabled = @obj.onMemoryAccessDisabled_;

            obj.sensorConnected = qsense.Event();
            obj.sensorDisconnected = qsense.Event();
            obj.dongleScanStopped = qsense.Event();
            obj.communicationError = qsense.Event();
            obj.deviceCommunicationError = qsense.Event();

            obj.parser = qsense.SerialCommunication(port);
            obj.parser.dataReceived.add(obj.hOnPortData);
            obj.channels = cell(1, obj.MAX_NODES);
            for i = 1:obj.MAX_NODES
                obj.channels{i} = qsense.DongleCommunication(obj.parser, i - 1);
            end
            obj.devices = obj.newDevices_(@qsense.Sensor);   % sensors by default
            obj.readTimer = qsense.RearmTimer(2.0, @() obj.onReadTimer_());
            obj.getStatus_();
            obj.readTimer.start();
        end

        function delete(obj)
            try
                obj.close();
            catch
            end
        end

        function p = get.comport(obj)
            if isempty(obj.parser)
                p = '';
            else
                p = obj.parser.comport;
            end
        end

        function tf = get.isScanning(obj)
            tf = obj.scanStarted;
        end

        % ---- public commands -------------------------------------------
        function disconnect(obj)
            % Disconnect from all connected sensors.
            obj.readTimer.stop();
            obj.scanStarted = false;
            for i = 1:numel(obj.devices)
                obj.devices{i}.disconnect();
            end
            obj.send_([obj.PREFIX obj.OPCODE_DISCONNECT obj.POSTFIX]);
            obj.readTimer.start();
        end

        function startScanning(obj)
            obj.readTimer.stop();
            obj.devices = obj.newDevices_(@qsense.Sensor);
            name = qsense.bytesToHex(uint8(obj.DEVICE_NAME));
            obj.send_(sprintf('%s%s%02X%s%s', obj.PREFIX, obj.OPCODE_CONNECT, ...
                obj.MAX_NODES, name, obj.POSTFIX));
            obj.readTimer.start();
        end

        function connectWhitelist(obj, serialNumbers, scanningForHubs)
            % serialNumbers: cellstr like {'ADDRESS-XXXX'}; only the address part is used.
            if nargin < 3
                scanningForHubs = false;
            end
            obj.readTimer.stop();
            if scanningForHubs
                obj.devices = obj.newDevices_(@qsense.Hub);
            else
                obj.devices = obj.newDevices_(@qsense.Sensor);
            end
            serialNumbers = cellstr(serialNumbers);
            s = sprintf('%s%s%02X', obj.PREFIX, obj.OPCODE_CONNECT_WHITELIST, numel(serialNumbers));
            for k = 1:numel(serialNumbers)
                parts = strsplit(serialNumbers{k}, '-');
                address = uint64(hex2dec(parts{1}));       % 48-bit addresses are exact in a double
                b = typecast(address, 'uint8');
                s = [s qsense.bytesToHex(b(1:6))]; %#ok<AGROW>
            end
            s = [s obj.POSTFIX];
            try
                if numel(s) <= 64
                    obj.parser.write(s);
                else
                    for i = 1:63:numel(s)      % the dongle takes at most 63 characters at a time
                        obj.parser.write(s(i:min(i + 62, numel(s))));
                    end
                end
            catch
                obj.communicationError.emit(obj);
            end
            obj.readTimer.start();
        end

        function stopScanning(obj)
            obj.readTimer.stop();
            obj.scanStarted = false;
            obj.send_([obj.PREFIX obj.OPCODE_STOPSCAN obj.POSTFIX]);
            obj.readTimer.start();
        end

        function close(obj)
            if ~isempty(obj.readTimer)
                obj.readTimer.stop();     % the C# version left its timer running
            end
            for i = 1:numel(obj.devices)
                % Drop each device's timer, which references the device.
                try
                    obj.devices{i}.disconnect();
                catch
                end
            end
            if ~isempty(obj.parser)
                obj.parser.close();
            end
        end
    end

    methods (Access = private)
        function d = newDevices_(obj, ctor)
            d = cell(1, obj.MAX_NODES);
            for i = 1:obj.MAX_NODES
                d{i} = ctor();
            end
        end

        function send_(obj, text)
            try
                obj.parser.write(text);
            catch
                obj.communicationError.emit(obj);
            end
        end

        function getStatus_(obj)
            obj.send_([obj.PREFIX obj.OPCODE_STATUS obj.POSTFIX]);
        end

        function onReadTimer_(obj)
            obj.readTimer.stop();
            for i = 1:numel(obj.devices)
                device = obj.devices{i};
                if device.isConnected && ~device.isStreaming
                    device.readMemory();
                end
            end
            obj.getStatus_();
            obj.readTimer.start();
        end

        function onPortData_(obj, ~, segment)
            obj.parseData_(segment);
        end

        function parseData_(obj, segment)
            for k = 1:numel(segment)
                c = segment(k);
                if c == obj.PREFIX
                    obj.packetIndex = 0;
                else
                    obj.packetIndex = obj.packetIndex + 1;
                end

                if obj.packetIndex == 1
                    obj.opcode = c;
                    obj.dataBuffer = [];
                end

                if obj.packetIndex > 1
                    if c == obj.POSTFIX
                        if obj.opcode == obj.OPCODE_RECEIVE
                            try
                                index = obj.dataBuffer(1);
                                data = qsense.bytesToHex(obj.dataBuffer(2:end));
                                obj.channels{index + 1}.invokeDataEvent(data);
                            catch
                                obj.communicationError.emit(obj);
                                continue    % packet index is deliberately not reset, as in C#
                            end
                        elseif obj.opcode == obj.OPCODE_STATUS
                            obj.maxDataSize = obj.dataBuffer(1);
                            obj.onStatus_(obj.maxDataSize, obj.dataBuffer(2:end));
                        end
                        obj.packetIndex = 0;
                    elseif isHexChar(c)
                        if mod(obj.packetIndex, 2) == 0
                            obj.hiNibble = hex2dec(c);
                        else
                            obj.dataBuffer(end+1) = obj.hiNibble * 16 + hex2dec(c);
                        end
                    else
                        obj.packetIndex = obj.packetIndex - 1;
                    end
                end
            end
        end

        function onStatus_(obj, maxDataSize, statuses)
            obj.readTimer.stop();
            connectedEvents = [];
            disconnectedEvents = [];
            for i = 1:obj.MAX_NODES
                device = obj.devices{i};
                if statuses(i) == obj.STATUS_CONNECTED
                    if ~device.isInitializing && ~device.isConnected
                        device.init(obj.channels{i});
                        device.maxPacketSize = maxDataSize;
                        device.initializationDone.add(obj.hOnDeviceInitialized);
                        device.communicationError.remove(obj.hOnDeviceCommError);
                        device.communicationError.add(obj.hOnDeviceCommError);
                        device.memoryAccessWasDisabled.remove(obj.hOnMemoryAccessDisabled);
                        device.memoryAccessWasDisabled.add(obj.hOnMemoryAccessDisabled);
                    elseif obj.notifyConnection(i)
                        obj.notifyConnection(i) = false;
                        connectedEvents(end+1) = i; %#ok<AGROW>
                    end
                elseif device.isConnected
                    disconnectedEvents(end+1) = i; %#ok<AGROW>
                    device.disconnect();
                end
            end

            scanning = any(statuses == obj.STATUS_SCANNING);
            if ~obj.scanStarted && scanning
                obj.scanStarted = true;
            elseif obj.scanStarted && ~scanning
                obj.scanStarted = false;
                obj.dongleScanStopped.emit(obj);
            end

            for h = connectedEvents
                obj.sensorConnected.emit(obj, h);
            end
            for h = disconnectedEvents
                obj.sensorDisconnected.emit(obj, h);
            end
            obj.readTimer.start();
        end

        function onMemoryAccessDisabled_(obj, ~, serialNumber)
            for i = 1:numel(obj.devices)
                if strcmp(obj.devices{i}.serialNumber, serialNumber)
                    obj.devices{i}.disconnect();
                    obj.sensorDisconnected.emit(obj, i);
                    return
                end
            end
        end

        function onDeviceInitialized_(obj, ~, serialNumber)
            for i = 1:numel(obj.devices)
                if strcmp(obj.devices{i}.serialNumber, serialNumber)
                    obj.devices{i}.initializationDone.remove(obj.hOnDeviceInitialized);
                    obj.notifyConnection(i) = true;
                    return
                end
            end
        end

        function onDeviceCommunicationError_(obj, sender, ~)
            for i = 1:numel(obj.devices)
                if obj.devices{i} == sender
                    obj.deviceCommunicationError.emit(obj, i);
                    return
                end
            end
        end
    end
end

function tf = isHexChar(c)
tf = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
end
