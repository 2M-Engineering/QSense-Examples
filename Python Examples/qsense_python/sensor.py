from . import memmap as mm
from .device import Device, _State
from .enums import LEDAnimation
from .events import Event
from .stream_packet import PACKET_SIZE, StreamPacket
from .utilities import log

DOWNLOAD_CHUNK_SIZE = 237


class Sensor(Device):
    def __init__(self, address: int = None):
        """Pass an address only for a peripheral behind a hub."""
        super().__init__()
        self.hub_index = -1
        self._file_address = 0
        self.download_packet_received = Event()
        self.download_failed = Event()  # declared but never raised in the original
        self.download_done = Event()
        if address is not None:
            self.address = address
            self._state = _State.CONNECTED
            self.is_peripheral = True

    @property
    def packet_count(self):
        return 0 if self._ctrl is None else self._ctrl.packet_count

    def reset(self):
        super().reset()
        self.hub_index = -1

    def set_led_animation(self, red, green, blue, animation: LEDAnimation):
        if self.is_peripheral:
            return
        try:
            self._write(mm.ADDR_UI_STATE, [animation, blue, green, red])
        except OSError:
            pass

    def _set_logging(self, value):
        self._assert_connected()
        if self.is_peripheral:
            return
        try:
            if self._ctrl.version >= mm.LOGGING_MIN_VERSION:
                self._write(mm.ADDR_LOGGING, [value])
        except Exception:
            log.debug("Logging command failed", exc_info=True)

    def start_logging(self):
        self._set_logging(1)

    def stop_logging(self):
        self._set_logging(0)

    def erase_file(self):
        self._assert_connected()
        try:
            self._write(mm.ADDR_ERASE_FILE, [1])
        except Exception:
            log.debug("Erase failed", exc_info=True)

    def start_download(self):
        """Download the log. NOTE: the device file is erased when this completes."""
        self._assert_connected()
        try:
            if self._ctrl.version >= mm.LOGGING_MIN_VERSION:
                self._file_address = 0
                self._ble.read_memory(mm.FILE_ADDR, DOWNLOAD_CHUNK_SIZE)
        except Exception:
            log.debug("Start download failed", exc_info=True)

    def _on_data(self, sender, e):
        if e.address == mm.CTRL_ADDR and len(e.data) == mm.CTRL_SIZE:
            self._apply_ctrl(e.data)
            if self._state == _State.INITIALIZING:
                self._send_time()
            self._check_pin()
        elif e.address == mm.CONF_ADDR and self._streaming_data:
            if self._ctrl is not None:
                self.stream_packet_received.emit(self, StreamPacket(e.data))
        elif e.address >= mm.FILE_ADDR and len(e.data) == DOWNLOAD_CHUNK_SIZE:
            if self._ctrl is None:
                return
            if not any(e.data):
                self._file_address = 0
                self.erase_file()
                self.read_memory()
                self._ctrl.packet_count = 0
                self.download_done.emit(self)
            else:
                self.download_packet_received.emit(self, StreamPacket(e.data))
                self._file_address += PACKET_SIZE
                self._ble.read_memory(mm.FILE_ADDR + self._file_address, DOWNLOAD_CHUNK_SIZE)
