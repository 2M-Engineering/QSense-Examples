classdef (Abstract) Communication < handle
    % Transport you implement (ICommunication in C#).
    %
    % write() receives an uppercase hex string to send to the device. For incoming
    % data call  obj.dataReceived.emit(obj, hexString).

    properties
        dataReceived
    end

    methods
        function obj = Communication()
            obj.dataReceived = qsense.Event();
        end
    end

    methods (Abstract)
        write(obj, data)
    end
end
