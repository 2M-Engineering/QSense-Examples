"""Request/response protocol with a request queue and timeout."""
import functools
import threading
from collections import deque
from enum import IntEnum
from typing import NamedTuple

from . import memmap as mm
from .events import Event
from .packet import Opcode, Packet
from .utilities import log


class _State(IntEnum):
    IDLE = 0
    READING = 1
    WRITING = 2
    STREAMING = 3
    RELAY_READING = 4


class DataEventArgs(NamedTuple):
    address: int
    data: bytes


class RelayDataEventArgs(NamedTuple):
    handle: int
    address: int
    data: bytes


def _locked(method):
    # The timeout fires on another thread, so protocol state is guarded.
    @functools.wraps(method)
    def wrapper(self, *args, **kwargs):
        with self._lock:
            return method(self, *args, **kwargs)
    return wrapper


def _copy_into(target: bytearray, offset: int, source: bytes, length: int):
    # Slice assignment would silently grow the buffer; Array.Copy raises instead.
    if offset < 0 or offset + length > len(target) or length > len(source):
        raise ValueError("Corrupt packet received")
    target[offset:offset + length] = source[:length]


class Ble2M:
    TIMEOUT = 5.0

    def __init__(self):
        self._lock = threading.RLock()
        self._state = _State.IDLE
        self._buffer = bytearray()
        self._address = 0
        self._tmp_address = 0
        self._queue = deque()
        self._timer = None
        self.connected = True
        self.max_packet_size = mm.CTRL_SIZE + 7
        self.tx = Event()
        self.data = Event()
        self.relay_data = Event()
        self.write_complete = Event()

    @property
    def is_busy(self):
        return self._state != _State.IDLE

    # -- timer ---------------------------------------------------------
    def _start_timer(self):
        if self._timer is None:  # starting a running timer does not restart it
            timer = threading.Timer(self.TIMEOUT, lambda: self._on_timeout(timer))
            timer.daemon = True
            self._timer = timer
            timer.start()

    def _stop_timer(self):
        if self._timer is not None:
            self._timer.cancel()
            self._timer = None

    @_locked
    def _on_timeout(self, timer):
        if timer is not self._timer:
            return  # cancelled while waiting for the lock
        self._timer = None
        self._state = _State.IDLE
        self._dequeue()

    # -- requests ------------------------------------------------------
    def _send(self, opcode, address, length, data=b"\0"):
        self.tx.emit(self, Packet(opcode, address, length, bytes(data)).to_bytes())

    def _enqueue(self, method, *args, timeout=True):
        self._queue.append((method, args))
        if timeout:
            self._start_timer()

    def _dequeue(self):
        if self._state == _State.IDLE and self._queue:
            method, args = self._queue.popleft()
            method(*args)

    @_locked
    def read_memory(self, address, length):
        if self._state == _State.STREAMING:
            return
        if self._state != _State.IDLE:
            self._enqueue(self.read_memory, address, length)
            return
        self._state = _State.READING
        self._address = address
        self._buffer = bytearray(length)
        self._send(Opcode.READ, address, length)

    @_locked
    def stream_memory(self, address, length):
        if self._state != _State.IDLE:
            self._enqueue(self.stream_memory, address, length)
            return
        self._state = _State.STREAMING
        self._queue.clear()
        self._address = address
        self._buffer = bytearray(length)
        self._send(Opcode.STREAM, address, length)

    @_locked
    def abort(self):
        if self._state not in (_State.STREAMING, _State.IDLE):
            self._enqueue(self.abort)
            return
        self._state = _State.IDLE
        self._address = 0
        self._buffer = bytearray()
        self._send(Opcode.ABORT, 0, 0)

    @_locked
    def hibernate(self):
        self._address = 0
        self._buffer = bytearray()
        self._send(Opcode.HIBERNATE, 0, 0)

    @_locked
    def write_memory(self, address, data):
        if self._state == _State.STREAMING:
            return
        if self._state != _State.IDLE:
            self._enqueue(self.write_memory, address, bytes(data))
            return
        self._state = _State.WRITING
        self._address = address
        self._buffer = bytearray(data)
        chunk = self._buffer[:self.max_packet_size - 7]
        self._send(Opcode.DATA, address, len(chunk), chunk)

    @_locked
    def write_memory_without_response(self, address, data):
        chunk = data[:self.max_packet_size - 7]
        self._send(Opcode.DATA_WITHOUT_RESPONSE, address, len(chunk), chunk)

    @_locked
    def relay_write_memory(self, handle, address, data, queue=False):
        if self._state != _State.IDLE or queue:
            self._enqueue(self.relay_write_memory, handle, address, bytes(data), timeout=False)
            return
        payload = bytes([handle]) + bytes(data)
        self._send(Opcode.RELAY_WRITE, address, len(payload), payload)

    @_locked
    def relay_read_memory(self, handle, address, length, queue=False):
        if self._state != _State.IDLE or queue:
            self._enqueue(self.relay_read_memory, handle, address, length, timeout=False)
            return
        self._tmp_address = address if handle == 255 else 0
        self._start_timer()
        self._state = _State.RELAY_READING
        self._address = address
        self._buffer = bytearray(length + 1)
        self._send(Opcode.RELAY_READ, address, length + 1, bytes([handle]))

    # -- responses -----------------------------------------------------
    @_locked
    def receive(self, raw: bytes):
        rx = Packet.from_bytes(raw)
        if len(rx.data) < rx.length:
            return
        extra = 1 if rx.type in (Opcode.RELAY_READ, Opcode.RELAY_WRITE) else 0
        is_stream = rx.address in (mm.CONF_ADDR, mm.DATA_ADDR)
        if is_stream and rx.address > self._address:
            return  # unexpected stream packet
        if rx.address < self._address or rx.address + rx.length > self._address + len(self._buffer) + extra:
            raise ValueError("Corrupt packet received")

        self._stop_timer()
        broadcast = False
        saved_state, saved_address = self._state, self._address
        if rx.type == Opcode.RELAY_WRITE and self._state != _State.RELAY_READING:
            broadcast = True
            self._state = _State.RELAY_READING
            self._address = self._tmp_address

        end = rx.address + rx.length
        state = self._state
        if state in (_State.READING, _State.RELAY_READING):
            _copy_into(self._buffer, rx.address - self._address, rx.data, rx.length)
            if end == self._address + len(self._buffer):
                if state == _State.READING:
                    self.data.emit(self, DataEventArgs(self._address, bytes(self._buffer)))
                else:
                    self.relay_data.emit(self, RelayDataEventArgs(
                        self._buffer[0], self._address, bytes(self._buffer[1:])))
                # Set after the callbacks, so requests made inside them are queued.
                self._state = _State.IDLE
        elif state == _State.WRITING:
            if end == self._address + len(self._buffer):
                self.write_complete.emit(self, DataEventArgs(self._address, bytes(self._buffer)))
                self._state = _State.IDLE
            else:
                index = end - self._address
                chunk = self._buffer[index:index + self.max_packet_size - 7]
                self._send(Opcode.DATA, self._address + index, len(chunk), chunk)
        elif state == _State.STREAMING:
            if is_stream:
                _copy_into(self._buffer, rx.address - self._address, rx.data, rx.length)
                if end == self._address + len(self._buffer):
                    self.data.emit(self, DataEventArgs(self._address, bytes(self._buffer)))
            else:
                log.debug("Corrupt BLE Packet")

        if broadcast:
            self._state, self._address = saved_state, saved_address

        self._dequeue()
        if self._state not in (_State.IDLE, _State.STREAMING):
            self._start_timer()
