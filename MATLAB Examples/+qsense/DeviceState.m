classdef DeviceState
    % Internal connection state of a Device (Python: device._State).
    properties (Constant)
        DISCONNECTED = 0
        INITIALIZING = 1
        CONNECTED = 2
        OFFSET_COMPENSATION = 3
        FIELD_MAPPING = 4
        STREAMING = 5
    end
end
