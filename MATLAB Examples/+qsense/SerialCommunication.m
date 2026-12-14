classdef SerialCommunication < qsense.Communication
    % Serial transport to the dongle, built on MATLAB's serialport (R2019b or newer).
    %
    % Python used a reader thread; here a BytesAvailableFcn callback reads
    % whatever has arrived. Callbacks run while MATLAB is idle (at the prompt or
    % inside pause / drawnow), so scripts need to pause() between commands.

    properties (Constant)
        BAUD_RATE = 460800
    end

    properties
        disconnected
    end

    properties (Access = private)
        port = []
        portName = ''
        disconnectRaised = false
    end

    properties (Dependent)
        comport
    end

    methods
        function obj = SerialCommunication(portName)
            obj@qsense.Communication();
            obj.disconnected = qsense.Event();
            obj.portName = char(portName);
            obj.port = serialport(obj.portName, qsense.SerialCommunication.BAUD_RATE, ...
                'DataBits', 8, 'Parity', 'none', 'StopBits', 1, 'Timeout', 0.1);
            setDTR(obj.port, true);
            try
                obj.port.ErrorOccurredFcn = @(~, ~) obj.raiseDisconnected_();
            catch
                % Older releases have no ErrorOccurredFcn; unplugging is then only
                % noticed when a write fails.
            end
            configureCallback(obj.port, 'byte', 1, @(src, evt) obj.onBytes_(src));
        end

        function p = get.comport(obj)
            p = obj.portName;
        end

        function write(obj, data)
            if ~isempty(obj.port)
                b = double(char(data));
                b(b > 127) = 63;        % ascii, errors replaced by '?'
                write(obj.port, uint8(b), 'uint8');
            end
        end

        function close(obj)
            if ~isempty(obj.port)
                try
                    configureCallback(obj.port, 'off');
                catch
                end
                try
                    delete(obj.port);
                catch
                end
                obj.port = [];
            end
            obj.raiseDisconnected_();
        end
    end

    methods (Access = protected)
        function raiseDisconnected_(obj)
            if ~obj.disconnectRaised
                obj.disconnectRaised = true;
                obj.disconnected.emit(obj);
            end
        end
    end

    methods (Access = private)
        function onBytes_(obj, src)
            try
                n = src.NumBytesAvailable;
                if n > 0
                    bytes = double(read(src, n, 'uint8'));
                    bytes(bytes > 127) = 63;     % ascii, errors replaced by '?'
                    obj.dataReceived.emit(obj, char(bytes(:).'));
                end
            catch ME
                qsense.debugLog('Error while handling serial data', ME);
            end
        end
    end
end
