import random
import struct
from pathlib import Path

from . import memmap as mm
from .device import Device, _State
from .enums import DeviceType, LEDAnimation
from .events import Event
from .sensor import Sensor
from .stream_packet import PACKET_SIZE, StreamPacket
from .utilities import local_now_seconds, log

DATA_FILE_NAME = "data.txt"


class Hub(Device):
    _CTRL_SIZE = mm.CTRL_SIZE_HUB

    def __init__(self):
        super().__init__()
        self.peripherals = []
        self.peripheral_connected = Event()
        self.peripheral_disconnected = Event()
        self.download_hub_packet_received = Event()  # arg: (address_hex, StreamPacket)
        self.download_failed = Event()
        self.download_done = Event()

    @property
    def data_size(self):
        return 0 if self._ctrl is None else (self._ctrl.hub_data_size - mm.CTRL_SIZE_HUB) & 0xFFFFFFFF

    @property
    def status(self):
        return 0 if self._ctrl is None else self._ctrl.hub_status

    @property
    def whitelist(self):
        return [] if self._ctrl is None else self._ctrl.hub_whitelist

    def _handlers(self):
        return super()._handlers() + [(self._ble.relay_data, self._on_relay_data)]

    def disconnect(self):
        super().disconnect()
        for peripheral in self.peripherals:
            if peripheral is not None:
                peripheral.disconnect()

    def reset(self):
        super().reset()
        self.peripherals = []

    def relay_set_led_animation(self, handle, red, green, blue, animation: LEDAnimation):
        try:
            if self._ble.connected:
                self._ble.relay_write_memory(handle, mm.ADDR_UI_STATE, bytes([animation, blue, green, red]))
        except OSError:
            pass

    def _after_calibration_write(self, new_state, data):
        if self.type != DeviceType.HUB:
            return
        self._ble.relay_write_memory(255, mm.ADDR_STATE, data, queue=True)  # broadcast
        if new_state == _State.FIELD_MAPPING:
            for peripheral in self.peripherals:
                peripheral.mag_field_mapping_progress = 0

    def start_logging(self):
        self._assert_connected()
        if self.is_peripheral:
            return
        try:
            self._write(mm.ADDR_START_TIME, local_now_seconds().to_bytes(4, "little"))
        except Exception:
            log.debug("Start logging failed", exc_info=True)

    def stop_logging(self):
        self._assert_connected()
        if self.is_peripheral:
            return
        try:
            self._ble.write_memory(mm.ADDR_STOP_TIME, local_now_seconds().to_bytes(4, "little"))
        except Exception:
            log.debug("Stop logging failed", exc_info=True)

    def start_download(self, drive: str, min_timestamp: int = 0):
        """Read data.txt from the hub's drive, then truncate it to its header.

        Only packets with seconds > min_timestamp are reported; the others are
        lost when the file is truncated. See the README.
        """
        self._assert_connected()
        if not drive or not Path(drive).is_dir():
            raise FileNotFoundError("Drive does not exist.")
        path = Path(drive) / DATA_FILE_NAME
        names = [format(self.address, "X")]
        try:
            with path.open("rb") as f:
                header = f.read(mm.CTRL_SIZE_HUB)
                if len(header) < mm.CTRL_SIZE_HUB:
                    self.download_failed.emit(self, ValueError("Empty file"))
                    return
                self._ctrl = mm.MemMapCtrl(header)
                names += [format(a, "X") for a in self._ctrl.hub_whitelist]
                block = PACKET_SIZE * len(names)
                while len(chunk := f.read(block)) == block:
                    packets = [StreamPacket(chunk[i:i + PACKET_SIZE]) for i in range(0, block, PACKET_SIZE)]
                    for name, packet in zip(names, packets):
                        if packet.seconds > min_timestamp:
                            self.download_hub_packet_received.emit(self, (name, packet))
            self._ctrl.hub_data_size = mm.CTRL_SIZE_HUB
            path.write_bytes(self._ctrl.to_bytes())
            self.download_done.emit(self)
        except Exception as ex:
            self.download_failed.emit(self, ex)

    def setup_hub_config(self, drive, whitelist, mode, sampling_rate, buffering,
                         acc_range, gyro_range, algorithm, autocalibrate_on):
        if self.type != DeviceType.HUB:
            raise RuntimeError("The QSense Motion Device is not a hub. "
                               "This method can only be called on hub devices.")
        if not drive or not Path(drive).is_dir():
            raise FileNotFoundError("Drive does not exist.")
        ctrl = self._ctrl
        ctrl.hub_start_time = ctrl.hub_stop_time = 0
        ctrl.hub_button_start_enable = 0
        ctrl.hub_whitelist = list(whitelist)
        ctrl.data_mode = mode
        ctrl.state[4] = ((ctrl.state[4] & 0x03) | (acc_range << 2) | (gyro_range << 4)
                         | (0x80 if autocalibrate_on else 0)) & 0xFF
        ctrl.state[5] = ((sampling_rate & 0x0F) | (buffering << 4)) & 0xFF
        ctrl.algorithm_selection = int(algorithm)

        self.mode = mode
        self.sampling_rate = sampling_rate
        self.acc_sensitivity = acc_range
        self.gyr_sensitivity = gyro_range
        self.auto_calibration_on = autocalibrate_on

        ctrl.esb_radio = random.randrange(1, 127)
        ctrl.hub_mode = 1
        (Path(drive) / DATA_FILE_NAME).write_bytes(ctrl.to_bytes())

    def _on_data(self, sender, e):
        if e.address == mm.CTRL_ADDR and len(e.data) == mm.CTRL_SIZE_HUB:
            self._apply_ctrl(e.data)
            if self._state == _State.INITIALIZING:
                self.peripherals = [None] * len(self.whitelist)
                self._send_time()
            if _State.CONNECTED <= self._state <= _State.FIELD_MAPPING and self.type == DeviceType.HUB:
                self._update_peripherals()
            self._check_pin()
        elif e.address == mm.DATA_ADDR and self._streaming_data:
            if self._ctrl is None or struct.unpack_from("<Q", e.data)[0] == 0:
                return
            packets = StreamPacket(e.data).split(len(self.whitelist) + 1)
            self.stream_packet_received.emit(self, packets[0])
            for i in range(len(self.whitelist)):
                p = self.peripherals[i]
                if p is not None and p.is_connected:
                    p.stream_packet_received.emit(p, packets[i + 1])

    def _update_peripherals(self):
        def is_connected(i):
            return bool((self.status >> 16) & (1 << i))

        for i, p in enumerate(self.peripherals):
            if (p is None or not p.is_connected) and is_connected(i):
                self.peripherals[i] = Sensor(self.whitelist[i])
                self.peripheral_connected.emit(self, i)
            elif p is not None and p.is_connected and not is_connected(i):
                self.peripheral_disconnected.emit(self, i)
                p.disconnect()
        for i in range(len(self.peripherals)):
            if is_connected(i):
                self._ble.relay_read_memory(i, mm.CTRL_ADDR, mm.CTRL_SIZE, queue=i != 0)

    def _on_relay_data(self, sender, e):
        p = self.peripherals[e.handle]
        if p is not None and p.is_connected:
            p._on_data(sender, e)
