classdef MemMap
    % Device memory map constants (Python: memmap.py).
    % Addresses are plain doubles. Usage: qsense.MemMap.CTRL_ADDR
    properties (Constant)
        CTRL_ADDR = hex2dec('00000000')
        CONF_ADDR = hex2dec('00000100')
        DATA_ADDR = hex2dec('10000000')
        FILE_ADDR = hex2dec('20000000')
        CTRL_SIZE = hex2dec('55')
        CTRL_SIZE_HUB = hex2dec('C0')
        CONF_SIZE = 237
        DATA_SIZE = hex2dec('3D0')
        FILE_SIZE = hex2dec('008ADE00')
        WHOAMI = hex2dec('324D5351')      % "QSM2"
        PIN = hex2dec('65766F6C')
        PIN_TEST = hex2dec('74736574')

        ADDR_WHOAMI = hex2dec('00')
        ADDR_ID = hex2dec('04')
        ADDR_ADDRESS = hex2dec('0C')
        ADDR_VERSION = hex2dec('14')
        ADDR_BATTERY = hex2dec('18')
        ADDR_MOTION_LEVEL = hex2dec('19')
        ADDR_OFFSET_COMPENSATED = hex2dec('1A')
        ADDR_MAG_FIELD_MAPPED = hex2dec('1B')
        ADDR_MAG_FIELD_MAPPING_PROGRESS = hex2dec('1C')
        ADDR_CONN_INTERVAL = hex2dec('1D')
        ADDR_100HZ_TICKS = hex2dec('1F')
        ADDR_PIN = hex2dec('20')
        ADDR_TIME = hex2dec('24')
        ADDR_ANNOTATION = hex2dec('28')
        ADDR_LOGGING = hex2dec('29')
        ADDR_STATE = hex2dec('2A')
        ADDR_UI_STATE = hex2dec('2C')
        ADDR_DEVICE_NAME = hex2dec('30')
        ADDR_DATA_MODE = hex2dec('3C')
        ADDR_ESB_RADIO = hex2dec('3D')
        ADDR_HUB_MODE = hex2dec('3E')
        ADDR_ALGORITHM_SELECTION = hex2dec('3F')
        ADDR_SET_QUATERNION = hex2dec('40')
        ADDR_ERASE_FILE = hex2dec('50')
        ADDR_PACKET_COUNT = hex2dec('51')
        % Hub only
        ADDR_SYNC_STATUS = hex2dec('1E')
        ADDR_BUTTON_START_ENABLE = hex2dec('29')
        ADDR_DATA_SIZE = hex2dec('50')
        ADDR_STATUS = hex2dec('54')
        ADDR_START_TIME = hex2dec('58')
        ADDR_STOP_TIME = hex2dec('5C')
        ADDR_WHITELIST = hex2dec('60')
        ADDR_SAMPLING_COUNTER = hex2dec('98')

        LOGGING_MIN_VERSION = 2 * 65536 + 3 * 256 + 2   % v2.3.2
    end
end
