classdef Sensor < qsense.Device
    % A single QSense sensor (Python: sensor.Sensor).
    %
    % qsense.Sensor()          a sensor connected directly (dongle or UART)
    % qsense.Sensor(address)   a peripheral behind a hub (address is the uint64 address)
    %
    % Events: downloadPacketReceived (arg: StreamPacket), downloadFailed
    % (declared but never raised in the original), downloadDone.

    properties (Constant)
        DOWNLOAD_CHUNK_SIZE = 237
    end

    properties
        hubIndex = -1
        downloadPacketReceived
        downloadFailed
        downloadDone
    end

    properties (Dependent)
        packetCount
    end

    properties (Access = private)
        fileAddress = 0
    end

    methods
        function obj = Sensor(address)
            obj@qsense.Device();
            obj.downloadPacketReceived = qsense.Event();
            obj.downloadFailed = qsense.Event();
            obj.downloadDone = qsense.Event();
            if nargin > 0 && ~isempty(address)
                obj.address = uint64(address);
                obj.state = qsense.DeviceState.CONNECTED;
                obj.isPeripheral = true;
            end
        end

        function n = get.packetCount(obj)
            if isempty(obj.ctrl)
                n = 0;
            else
                n = obj.ctrl.packetCount;
            end
        end

        function reset(obj)
            reset@qsense.Device(obj);
            obj.hubIndex = -1;
        end

        function setLedAnimation(obj, red, green, blue, animation)
            if obj.isPeripheral, return; end
            try
                obj.write_(qsense.MemMap.ADDR_UI_STATE, uint8([animation, blue, green, red]));
            catch
            end
        end

        function startLogging(obj)
            obj.setLogging_(1);
        end

        function stopLogging(obj)
            obj.setLogging_(0);
        end

        function eraseFile(obj)
            obj.assertConnected_();
            try
                obj.write_(qsense.MemMap.ADDR_ERASE_FILE, uint8(1));
            catch ME
                qsense.debugLog('Erase failed', ME);
            end
        end

        function startDownload(obj)
            % Download the log. NOTE: the device file is erased when this completes.
            obj.assertConnected_();
            try
                if obj.ctrl.version >= qsense.MemMap.LOGGING_MIN_VERSION
                    obj.fileAddress = 0;
                    obj.ble.readMemory(qsense.MemMap.FILE_ADDR, obj.DOWNLOAD_CHUNK_SIZE);
                end
            catch ME
                qsense.debugLog('Start download failed', ME);
            end
        end

        function onData(obj, sender, e)
            mm = qsense.MemMap;
            if e.address == mm.CTRL_ADDR && numel(e.data) == mm.CTRL_SIZE
                obj.applyCtrl_(e.data);
                if obj.state == qsense.DeviceState.INITIALIZING
                    obj.sendTime_();
                end
                obj.checkPin_();
            elseif e.address == mm.CONF_ADDR && obj.streamingData
                if ~isempty(obj.ctrl)
                    obj.streamPacketReceived.emit(obj, qsense.StreamPacket(e.data));
                end
            elseif e.address >= mm.FILE_ADDR && numel(e.data) == obj.DOWNLOAD_CHUNK_SIZE
                if isempty(obj.ctrl)
                    return
                end
                if ~any(e.data)
                    obj.fileAddress = 0;
                    obj.eraseFile();
                    obj.readMemory();
                    obj.ctrl.packetCount = 0;
                    obj.downloadDone.emit(obj);
                else
                    obj.downloadPacketReceived.emit(obj, qsense.StreamPacket(e.data));
                    obj.fileAddress = obj.fileAddress + qsense.StreamPacket.PACKET_SIZE;
                    obj.ble.readMemory(mm.FILE_ADDR + obj.fileAddress, obj.DOWNLOAD_CHUNK_SIZE);
                end
            end
        end
    end

    methods (Access = private)
        function setLogging_(obj, value)
            obj.assertConnected_();
            if obj.isPeripheral, return; end
            try
                if obj.ctrl.version >= qsense.MemMap.LOGGING_MIN_VERSION
                    obj.write_(qsense.MemMap.ADDR_LOGGING, uint8(value));
                end
            catch ME
                qsense.debugLog('Logging command failed', ME);
            end
        end
    end
end
