classdef DongleCommunication < qsense.Communication
    % Per-channel transport that wraps data for the dongle's transmit command.

    properties (Access = private)
        parser
        index
    end

    methods
        function obj = DongleCommunication(parser, index)
            % index is the 0-based channel number sent to the dongle.
            obj@qsense.Communication();
            obj.parser = parser;
            obj.index = index;
        end

        function write(obj, data)
            obj.parser.write(sprintf('%s%s%02X%s%s', qsense.Dongle.PREFIX, ...
                qsense.Dongle.OPCODE_TRANSMIT, obj.index, data, qsense.Dongle.POSTFIX));
        end

        function invokeDataEvent(obj, data)
            obj.dataReceived.emit(obj, data);
        end
    end
end
