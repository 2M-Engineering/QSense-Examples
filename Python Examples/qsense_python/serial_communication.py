import threading

from .communication import Communication
from .events import Event
from .utilities import log

BAUD_RATE = 460800


class SerialCommunication(Communication):
    """Serial transport to the dongle (needs `pip install pyserial`)."""

    def __init__(self, port_name: str):
        import serial  # imported here so the rest of the package works without pyserial

        super().__init__()
        self.disconnected = Event()
        self._disconnect_raised = False
        self._serial = serial
        self._port = serial.Serial(port_name, BAUD_RATE, bytesize=8, parity=serial.PARITY_NONE,
                                   stopbits=serial.STOPBITS_ONE, timeout=0.1)
        self._port.dtr = True
        self._write_lock = threading.Lock()
        self._running = True
        self._thread = threading.Thread(target=self._read_loop, daemon=True)
        self._thread.start()

    @property
    def comport(self) -> str:
        return self._port.port

    def _read_loop(self):
        # Replaces SerialPort.DataReceived + ReadExisting().
        while self._running:
            try:
                data = self._port.read(max(1, self._port.in_waiting))
            except (self._serial.SerialException, OSError, TypeError):
                self._raise_disconnected()
                break  # port closed or unplugged
            if data:
                try:
                    self.data_received.emit(self, data.decode("ascii", "replace"))
                except Exception:
                    log.debug("Error while handling serial data", exc_info=True)

    def _raise_disconnected(self):
        if not self._disconnect_raised:
            self._disconnect_raised = True
            self.disconnected.emit(self)

    def write(self, data: str) -> None:
        with self._write_lock:
            if self._port.is_open:
                self._port.write(data.encode("ascii", "replace"))

    def close(self):
        self._running = False
        self._port.close()
        self._raise_disconnected()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
