import threading

from .communication import Communication
from .events import Event
from .hub import Hub
from .sensor import Sensor
from .utilities import log

MAX_NODES = 13
DEVICE_NAME = "QSense\0"
PREFIX = "$"
POSTFIX = "\n"
OPCODE_RECEIVE = "R"
OPCODE_CONNECT = "C"
OPCODE_DISCONNECT = "D"
OPCODE_STOPSCAN = "I"
OPCODE_STATUS = "S"
OPCODE_CONNECT_WHITELIST = "W"
OPCODE_TRANSMIT = "T"

# Channel status values sent by the dongle
STATUS_IDLE = 0
STATUS_SCANNING = 1
STATUS_CONNECTED = 2

_HEX = frozenset("0123456789abcdefABCDEF")


class _Timer:
    """Re-armable timer: start() is a no-op while running, like System.Timers.Timer."""

    def __init__(self, interval, callback):
        self._interval, self._callback = interval, callback
        self._timer = None
        self._lock = threading.Lock()

    def start(self):
        with self._lock:
            if self._timer is None:
                timer = threading.Timer(self._interval, lambda: self._fire(timer))
                timer.daemon = True
                self._timer = timer
                timer.start()

    def stop(self):
        with self._lock:
            if self._timer is not None:
                self._timer.cancel()
                self._timer = None

    def _fire(self, timer):
        with self._lock:
            if timer is not self._timer:
                return  # stopped while waiting
            self._timer = None
        try:
            self._callback()
        except Exception:
            log.debug("Dongle timer callback failed", exc_info=True)


class DongleCommunication(Communication):
    """Per-channel transport that wraps data for the dongle's transmit command."""

    def __init__(self, parser: Communication, index: int):
        super().__init__()
        self._parser = parser
        self._index = index

    def write(self, data: str) -> None:
        self._parser.write(f"{PREFIX}{OPCODE_TRANSMIT}{self._index:02X}{data}{POSTFIX}")

    def invoke_data_event(self, data: str):
        self.data_received.emit(self, data)


class Dongle:
    def __init__(self, port: str):
        """port: serial port of the QSense wireless BLE USB dongle, e.g. 'COM3' or '/dev/ttyACM0'."""
        from .serial_communication import SerialCommunication

        self._parser = SerialCommunication(port)
        self._parser.data_received += self._on_port_data
        self._channels = [DongleCommunication(self._parser, i) for i in range(MAX_NODES)]
        self.devices = [Sensor() for _ in range(MAX_NODES)]  # sensors by default
        self._packet_index = 0
        self._opcode = ""
        self._hi_nibble = 0
        self._data_buffer = []
        self._max_data_size = 0
        self._notify_connection = [False] * MAX_NODES
        self._scan_started = False

        self.sensor_connected = Event()           # arg: channel index
        self.sensor_disconnected = Event()        # arg: channel index
        self.dongle_scan_stopped = Event()
        self.communication_error = Event()
        self.device_communication_error = Event()  # arg: channel index

        self._read_timer = _Timer(2.0, self._on_read_timer)
        self._get_status()
        self._read_timer.start()

    @property
    def comport(self) -> str:
        return "" if self._parser is None else self._parser.comport

    @property
    def is_scanning(self) -> bool:
        return self._scan_started

    # -- public commands -----------------------------------------------
    def disconnect(self):
        """Disconnect from all connected sensors."""
        self._read_timer.stop()
        self._scan_started = False
        for device in self.devices:
            device.disconnect()
        self._send(f"{PREFIX}{OPCODE_DISCONNECT}{POSTFIX}")
        self._read_timer.start()

    def start_scanning(self):
        self._read_timer.stop()
        self.devices = [Sensor() for _ in range(MAX_NODES)]
        name = "".join(f"{b:02X}" for b in DEVICE_NAME.encode("ascii"))
        self._send(f"{PREFIX}{OPCODE_CONNECT}{MAX_NODES:02X}{name}{POSTFIX}")
        self._read_timer.start()

    def connect_whitelist(self, serial_numbers, scanning_for_hubs: bool = False):
        """serial_numbers: strings like 'ADDRESS-XXXX'; only the address part is used."""
        self._read_timer.stop()
        device_class = Hub if scanning_for_hubs else Sensor
        self.devices = [device_class() for _ in range(MAX_NODES)]
        s = f"{PREFIX}{OPCODE_CONNECT_WHITELIST}{len(serial_numbers):02X}"
        for sn in serial_numbers:
            address = int(sn.split("-")[0], 16)
            s += address.to_bytes(8, "little")[:6].hex().upper()
        s += POSTFIX
        try:
            if len(s) <= 64:
                self._parser.write(s)
            else:
                for i in range(0, len(s), 63):  # the dongle takes at most 63 characters at a time
                    self._parser.write(s[i:i + 63])
        except Exception:
            self.communication_error.emit(self)
        self._read_timer.start()

    def stop_scanning(self):
        self._read_timer.stop()
        self._scan_started = False
        self._send(f"{PREFIX}{OPCODE_STOPSCAN}{POSTFIX}")
        self._read_timer.start()

    def close(self):
        self._read_timer.stop()  # the C# version left its timer running
        if self._parser is not None:
            self._parser.close()

    # -- internals -----------------------------------------------------
    def _send(self, text):
        try:
            self._parser.write(text)
        except Exception:
            self.communication_error.emit(self)

    def _get_status(self):
        self._send(f"{PREFIX}{OPCODE_STATUS}{POSTFIX}")

    def _on_read_timer(self):
        self._read_timer.stop()
        for device in self.devices:
            if device.is_connected and not device.is_streaming:
                device.read_memory()
        self._get_status()
        self._read_timer.start()

    def _on_port_data(self, sender, segment):
        self._parse_data(segment)

    def _parse_data(self, segment: str):
        for c in segment:
            if c == PREFIX:
                self._packet_index = 0
            else:
                self._packet_index += 1

            if self._packet_index == 1:
                self._opcode = c
                self._data_buffer = []

            if self._packet_index > 1:
                if c == POSTFIX:
                    if self._opcode == OPCODE_RECEIVE:
                        try:
                            index = self._data_buffer[0]
                            data = "".join(f"{b:02X}" for b in self._data_buffer[1:])
                            self._channels[index].invoke_data_event(data)
                        except Exception:
                            self.communication_error.emit(self)
                            continue  # packet index is deliberately not reset, as in C#
                    elif self._opcode == OPCODE_STATUS:
                        self._max_data_size = self._data_buffer[0]
                        self._on_status(self._max_data_size, list(self._data_buffer[1:]))
                    self._packet_index = 0
                elif c in _HEX:
                    if self._packet_index % 2 == 0:
                        self._hi_nibble = int(c, 16)
                    else:
                        self._data_buffer.append((self._hi_nibble << 4) | int(c, 16))
                else:
                    self._packet_index -= 1

    def _on_status(self, max_data_size, statuses):
        self._read_timer.stop()
        connected_events, disconnected_events = [], []
        for i in range(MAX_NODES):
            device = self.devices[i]
            if statuses[i] == STATUS_CONNECTED:
                if not device.is_initializing and not device.is_connected:
                    device.init(self._channels[i])
                    device.max_packet_size = max_data_size
                    device.initialization_done += self._on_device_initialized
                    device.communication_error -= self._on_device_communication_error
                    device.communication_error += self._on_device_communication_error
                    device.memory_access_was_disabled -= self._on_memory_access_disabled
                    device.memory_access_was_disabled += self._on_memory_access_disabled
                elif self._notify_connection[i]:
                    self._notify_connection[i] = False
                    connected_events.append(i)
            elif device.is_connected:
                disconnected_events.append(i)
                device.disconnect()

        scanning = STATUS_SCANNING in statuses
        if not self._scan_started and scanning:
            self._scan_started = True
        elif self._scan_started and not scanning:
            self._scan_started = False
            self.dongle_scan_stopped.emit(self)

        for handle in connected_events:
            self.sensor_connected.emit(self, handle)
        for handle in disconnected_events:
            self.sensor_disconnected.emit(self, handle)
        self._read_timer.start()

    def _on_memory_access_disabled(self, sender, serial_number):
        for i, device in enumerate(self.devices):
            if device.serial_number == serial_number:
                device.disconnect()
                self.sensor_disconnected.emit(self, i)
                return

    def _on_device_initialized(self, sender, serial_number):
        for i, device in enumerate(self.devices):
            if device.serial_number == serial_number:
                device.initialization_done -= self._on_device_initialized
                self._notify_connection[i] = True
                return

    def _on_device_communication_error(self, sender, e):
        for i, device in enumerate(self.devices):
            if device is sender:
                self.device_communication_error.emit(self, i)
                return

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
