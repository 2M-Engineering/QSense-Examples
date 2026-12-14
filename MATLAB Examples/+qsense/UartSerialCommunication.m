classdef UartSerialCommunication < qsense.SerialCommunication
    % Serial transport for a device connected directly over UART/USB.
    %
    % PLACEHOLDER: the original UART SerialCommunication.cs was not provided, so
    % the baud rate is the dongle's and the bootloader/reboot commands are not
    % implemented (they raise an error, as the Python version raised AttributeError).

    methods
        function obj = UartSerialCommunication(portName)
            obj@qsense.SerialCommunication(portName);
        end

        function enableBootloader(~)
            error('qsense:NotImplemented', 'enableBootloader is not implemented');
        end

        function reboot(~)
            error('qsense:NotImplemented', 'reboot is not implemented');
        end
    end
end
