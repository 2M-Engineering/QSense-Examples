classdef Opcode
    % Usage: qsense.Opcode.READ
    properties (Constant)
        NOT_USED = 0
        READ = 1
        DATA = 2
        ABORT = 3
        STREAM = 4
        DATA_WITHOUT_RESPONSE = 5
        RELAY_READ = 6
        RELAY_WRITE = 7
        HIBERNATE = 255
    end
end
