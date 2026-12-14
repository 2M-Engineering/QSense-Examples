classdef BleState
    % Internal state of the request/response protocol (Python: ble2m._State).
    properties (Constant)
        IDLE = 0
        READING = 1
        WRITING = 2
        STREAMING = 3
        RELAY_READING = 4
    end
end
