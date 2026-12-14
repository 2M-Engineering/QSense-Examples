from enum import IntEnum

from .events import Event
from .hub import Hub
from .sensor import Sensor
from .serial_communication import SerialCommunication

QSENSE_DESCRIPTION = "QSense"
HUB_DESCRIPTION = "QSenseHub"


class UartSerialCommunication(SerialCommunication):
    """Serial transport for a device connected directly over UART/USB.

    PLACEHOLDER: the original UART SerialCommunication.cs was not provided, so the
    baud rate is the dongle's and the bootloader/reboot commands are not implemented.
    """

class Status(IntEnum):
    IDLE = 0
    SCANNING = 1
    CONNECTED = 2
    USB = 3


class UartStatusReceivedEventArgs:
    def __init__(self, status: Status, max_data_size: int):
        self.status = status
        self.max_data_size = max_data_size


class Uart:
    def __init__(self, name: str):
        """name: 'QSense' for a sensor or 'QSenseHub' for a hub."""
        if name == QSENSE_DESCRIPTION:
            self._device = Sensor()
        elif name == HUB_DESCRIPTION:
            self._device = Hub()
        else:
            raise ValueError(f"Unknown device name {name!r}")  # C# failed later with a null reference
        self._parser = None
        self.sensor_connected = Event()     # arg: serial number
        self.sensor_disconnected = Event()  # declared but never raised in the original
        self._device.initialization_done += lambda s, serial: self.sensor_connected.emit(self, serial)

    @property
    def device(self):
        return self._device

    @property
    def comport(self) -> str:
        return "" if self._parser is None else self._parser.comport

    def connect(self, port: str):
        if port == "":
            return
        self._parser = UartSerialCommunication(port)
        self._parser.disconnected += self._on_parser_disconnected
        self._device.init(self._parser)

    def _on_parser_disconnected(self, sender, e):
        if self._parser is not None:
            self._parser.disconnected -= self._on_parser_disconnected
        self._parser = None

    def disconnect(self):
        if self._parser is not None:
            self._parser.close()

    def enable_bootloader(self):
        if self._parser is not None:
            self._parser.enable_bootloader()

    def reboot(self):
        if self._parser is not None:
            self._parser.reboot()
