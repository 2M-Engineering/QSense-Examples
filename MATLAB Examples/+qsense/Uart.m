classdef Uart < handle
    % A sensor or hub connected directly over UART/USB (Python: uart.Uart).
    %
    %   u = qsense.Uart('QSense');      % 'QSense' for a sensor, 'QSenseHub' for a hub
    %   u.connect('COM5');
    %
    % Events: sensorConnected (arg: serial number), sensorDisconnected (declared
    % but never raised in the original).

    properties (Constant)
        QSENSE_DESCRIPTION = 'QSense'
        HUB_DESCRIPTION = 'QSenseHub'
    end

    properties
        sensorConnected
        sensorDisconnected
    end

    properties (Dependent)
        device
        comport
    end

    properties (Access = private)
        dev
        parser = []
        hOnParserDisconnected
    end

    methods
        function obj = Uart(name)
            if strcmp(name, obj.QSENSE_DESCRIPTION)
                obj.dev = qsense.Sensor();
            elseif strcmp(name, obj.HUB_DESCRIPTION)
                obj.dev = qsense.Hub();
            else
                error('qsense:Uart:UnknownDevice', 'Unknown device name ''%s''', name);
            end
            obj.sensorConnected = qsense.Event();
            obj.sensorDisconnected = qsense.Event();
            obj.hOnParserDisconnected = @obj.onParserDisconnected_;
            obj.dev.initializationDone.add(@(~, serial) obj.sensorConnected.emit(obj, serial));
        end

        function d = get.device(obj)
            d = obj.dev;
        end

        function p = get.comport(obj)
            if isempty(obj.parser)
                p = '';
            else
                p = obj.parser.comport;
            end
        end

        function connect(obj, port)
            if isempty(port)
                return
            end
            obj.parser = qsense.UartSerialCommunication(port);
            obj.parser.disconnected.add(obj.hOnParserDisconnected);
            obj.dev.init(obj.parser);
        end

        function disconnect(obj)
            if ~isempty(obj.parser)
                obj.parser.close();
            end
        end

        function enableBootloader(obj)
            if ~isempty(obj.parser)
                obj.parser.enableBootloader();
            end
        end

        function reboot(obj)
            if ~isempty(obj.parser)
                obj.parser.reboot();
            end
        end
    end

    methods (Access = private)
        function onParserDisconnected_(obj, ~, ~)
            if ~isempty(obj.parser)
                obj.parser.disconnected.remove(obj.hOnParserDisconnected);
            end
            obj.parser = [];
        end
    end
end
