"""Device memory map and control-block (de)serialisation."""
import struct
from datetime import datetime

from .enums import DataMode, to_enum
from .utilities import unix_timestamp_from_datetime

CTRL_ADDR = 0x00000000
CONF_ADDR = 0x00000100
DATA_ADDR = 0x10000000
FILE_ADDR = 0x20000000
CTRL_SIZE = 0x55
CTRL_SIZE_HUB = 0xC0
CONF_SIZE = 237
DATA_SIZE = 0x3D0
FILE_SIZE = 0x008ADE00
WHOAMI = 0x324D5351  # "QSM2"
PIN = 0x65766F6C
PIN_TEST = 0x74736574

ADDR_WHOAMI = 0x00
ADDR_ID = 0x04
ADDR_ADDRESS = 0x0C
ADDR_VERSION = 0x14
ADDR_BATTERY = 0x18
ADDR_MOTION_LEVEL = 0x19
ADDR_OFFSET_COMPENSATED = 0x1A
ADDR_MAG_FIELD_MAPPED = 0x1B
ADDR_MAG_FIELD_MAPPING_PROGRESS = 0x1C
ADDR_CONN_INTERVAL = 0x1D
ADDR_100HZ_TICKS = 0x1F
ADDR_PIN = 0x20
ADDR_TIME = 0x24
ADDR_ANNOTATION = 0x28
ADDR_LOGGING = 0x29
ADDR_STATE = 0x2A
ADDR_UI_STATE = 0x2C
ADDR_DEVICE_NAME = 0x30
ADDR_DATA_MODE = 0x3C
ADDR_ESB_RADIO = 0x3D
ADDR_HUB_MODE = 0x3E
ADDR_ALGORITHM_SELECTION = 0x3F
ADDR_SET_QUATERNION = 0x40
ADDR_ERASE_FILE = 0x50
ADDR_PACKET_COUNT = 0x51
# Hub only
ADDR_SYNC_STATUS = 0x1E
ADDR_BUTTON_START_ENABLE = 0x29
ADDR_DATA_SIZE = 0x50
ADDR_STATUS = 0x54
ADDR_START_TIME = 0x58
ADDR_STOP_TIME = 0x5C
ADDR_WHITELIST = 0x60
ADDR_SAMPLING_COUNTER = 0x98

LOGGING_MIN_VERSION = (2 << 16) | (3 << 8) | 2  # v2.3.2


class MemMapCtrl:
    def __init__(self, buf: bytes):
        self.who_am_i = self.id = self.address = self.version = 0
        self.battery = 0
        self.motion_level = 0.0
        self.pin = self.ui_state = self.time = self.milliseconds = 0
        self.state = None
        self.name = ""
        self.data_mode = DataMode.MIXED
        self.esb_radio = self.hub_mode = self.annotation = 0
        self.algorithm_selection = 0
        self.logging = False
        self.packet_count = 0
        self.hub_sync_status = self.hub_button_start_enable = 0
        self.hub_data_size = self.hub_status = 0
        self.hub_start_time = self.hub_stop_time = 0
        self.hub_whitelist = []
        self.hub_sampling_counter = []

        n = len(buf)

        def u32(offset):
            return struct.unpack_from("<I", buf, offset)[0]

        def u64(offset):
            return struct.unpack_from("<Q", buf, offset)[0]

        if n >= 4:
            self.who_am_i = u32(ADDR_WHOAMI)
        if n >= 12:
            self.id = u64(ADDR_ID)
        if n >= 20:
            self.address = u64(ADDR_ADDRESS)
        if n >= 24:
            self.version = u32(ADDR_VERSION)
        is_sensor = self.who_am_i == WHOAMI

        if n >= 25:
            self.battery = buf[ADDR_BATTERY]
        if n >= 26:
            self.motion_level = buf[ADDR_MOTION_LEVEL] / 255.0
        if n >= 30:
            self.state = bytearray(6)
            self.state[0:4] = buf[ADDR_OFFSET_COMPENSATED:ADDR_OFFSET_COMPENSATED + 4]
        if not is_sensor and n >= 31:
            self.hub_sync_status = buf[ADDR_SYNC_STATUS]
        if n >= 32:
            self.milliseconds = buf[ADDR_100HZ_TICKS] * 10
        if n >= 36:
            self.pin = u32(ADDR_PIN)
        if n >= 40:
            self.time = u32(ADDR_TIME)
        if n >= 41:
            self.annotation = buf[ADDR_ANNOTATION]
        if n >= 42:
            if is_sensor:
                self.logging = buf[ADDR_LOGGING] == 0x01
            else:
                self.hub_button_start_enable = buf[ADDR_BUTTON_START_ENABLE]
        if n >= 44:
            self.state[4:6] = buf[ADDR_STATE:ADDR_STATE + 2]
        if n >= 48:
            self.ui_state = u32(ADDR_UI_STATE)
        if n >= 60:
            raw = buf[ADDR_DEVICE_NAME:ADDR_DEVICE_NAME + 12]
            self.name = "".join(chr(b) if b < 128 else "?" for b in raw)
            if not is_sensor:
                self.name = self.name.replace("\0", "")
        if n >= 61:
            self.data_mode = to_enum(DataMode, buf[ADDR_DATA_MODE])
        if n >= 62:
            self.esb_radio = buf[ADDR_ESB_RADIO]
        if n >= 63:
            self.hub_mode = buf[ADDR_HUB_MODE]
        if n >= 64:
            self.algorithm_selection = buf[ADDR_ALGORITHM_SELECTION]
        if n >= 85:
            self.packet_count = u32(ADDR_PACKET_COUNT)

        if is_sensor:
            if self.version < LOGGING_MIN_VERSION:
                self.packet_count = 0
            return

        if n == CTRL_SIZE_HUB:
            self.hub_data_size = u32(ADDR_DATA_SIZE)
            self.hub_status = u32(ADDR_STATUS)
            self.hub_start_time = u32(ADDR_START_TIME)
            self.hub_stop_time = u32(ADDR_STOP_TIME)
            count = min(9, struct.unpack_from("<H", buf, ADDR_WHITELIST + 54)[0])
            self.hub_whitelist = [
                int.from_bytes(buf[ADDR_WHITELIST + i * 6:ADDR_WHITELIST + i * 6 + 6], "little")
                for i in range(count)
            ]
            self.hub_sampling_counter = list(struct.unpack_from("<10I", buf, ADDR_SAMPLING_COUNTER))
        if not self.name:
            self.name = "QSMHub-" + format(self.id, "X")[:4]

    def to_bytes(self) -> bytes:
        """Hub configuration block. Same bytes as the C# ToByteArray (except time)."""
        out = bytearray(CTRL_SIZE_HUB)

        def put(offset, fmt, value):
            struct.pack_into(fmt, out, offset, value)

        put(ADDR_WHOAMI, "<I", self.who_am_i)
        put(ADDR_ID, "<Q", self.id)
        put(ADDR_ADDRESS, "<Q", self.address)
        put(ADDR_VERSION, "<I", self.version)
        out[ADDR_BATTERY] = self.battery & 0xFF
        out[ADDR_MOTION_LEVEL] = int(self.motion_level * 255) & 0xFF
        # Bytes 0x1A-0x1D stay zero, as in the original (see README).
        out[ADDR_SYNC_STATUS] = self.hub_sync_status
        put(ADDR_PIN, "<I", self.pin)
        put(ADDR_TIME, "<I", unix_timestamp_from_datetime(datetime.now()))
        out[ADDR_ANNOTATION] = self.annotation
        out[ADDR_BUTTON_START_ENABLE] = self.hub_button_start_enable
        out[ADDR_STATE:ADDR_STATE + 2] = self.state[4:6]
        put(ADDR_UI_STATE, "<I", self.ui_state)
        name = self.name.encode("ascii", "replace")[:12]
        out[ADDR_DEVICE_NAME:ADDR_DEVICE_NAME + len(name)] = name
        out[ADDR_DATA_MODE] = int(self.data_mode)
        out[ADDR_ESB_RADIO] = self.esb_radio
        out[ADDR_HUB_MODE] = self.hub_mode
        out[ADDR_ALGORITHM_SELECTION] = self.algorithm_selection
        put(ADDR_DATA_SIZE, "<I", self.hub_data_size)
        put(ADDR_STATUS, "<I", self.hub_status)
        put(ADDR_START_TIME, "<I", self.hub_start_time)
        put(ADDR_STOP_TIME, "<I", self.hub_stop_time)
        if len(self.hub_whitelist) > 9:
            raise ValueError("The hub whitelist holds at most 9 addresses")
        put(ADDR_WHITELIST + 54, "<H", len(self.hub_whitelist))
        for i, address in enumerate(self.hub_whitelist):
            start = ADDR_WHITELIST + i * 6
            out[start:start + 6] = address.to_bytes(8, "little")[:6]
        for i, counter in enumerate(self.hub_sampling_counter):
            put(ADDR_SAMPLING_COUNTER + 4 * i, "<I", counter)
        return bytes(out)
