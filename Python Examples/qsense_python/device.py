from abc import ABC, abstractmethod
from dataclasses import dataclass
from enum import IntEnum

from . import memmap as mm
from .ble2m import Ble2M
from .enums import (ACC_SCALE_FACTORS, GYR_SCALE_FACTORS, Algorithm, Buffering, DataMode,
                    DeviceType, MagFieldMapQuality, SamplingRate, SensitivityAcc,
                    SensitivityGyr, to_enum)
from .events import Event
from .utilities import hex_to_bytes, local_now_seconds, log


class _State(IntEnum):
    DISCONNECTED = 0
    INITIALIZING = 1
    CONNECTED = 2
    OFFSET_COMPENSATION = 3
    FIELD_MAPPING = 4
    STREAMING = 5


@dataclass(frozen=True)
class StateReceivedEventArgs:
    is_offset_compensation_on: bool
    is_offset_compensated: bool
    is_mag_field_mapping_on: bool
    is_mag_field_mapped: bool
    mag_field_mapping_progress: int
    acc_sensitivity: int
    gyro_sensitivity: int
    is_auto_calibration_on: bool
    sampling_rate: int
    data_buffering: int
    connection_interval: float
    mag_field_map_quality: int = MagFieldMapQuality.BAD


class Device(ABC):
    _CTRL_SIZE = mm.CTRL_SIZE

    def __init__(self):
        self._state = _State.DISCONNECTED
        self._parser = None
        self._ble = Ble2M()
        self._ctrl = None
        self._streaming_data = False
        self._acc_scale = self._gyr_scale = 0.0
        self._prev_state = None
        self.is_peripheral = False
        self.address = 0
        self.id = 0

        self.battery_received = Event()
        self.device_name_changed = Event()
        self.mag_field_mapping_done = Event()
        self.motion_level_received = Event()
        self.state_received = Event()
        self.stream_packet_received = Event()
        self.initialization_done = Event()
        self.memory_access_was_disabled = Event()
        self.communication_error = Event()
        self._clear_info()

    def _clear_info(self):
        self.name = self.serial_number = self.version = ""
        self.battery = self.connection_interval = self.motion_level = 0.0
        self.acc_sensitivity = self.gyr_sensitivity = 0
        self.data_buffering = self.sampling_rate = 0
        self.mode = DataMode.MIXED
        self._clear_calibration()

    def _clear_calibration(self):
        self.mag_field_mapped = self.magnetic_field_mapping_on = False
        self.offset_compensated = self.offset_compensation_on = False
        self.auto_calibration_on = False
        self.mag_field_mapping_progress = 0

    # -- properties ------------------------------------------------------
    @property
    def type(self):
        if self._ctrl is None or self._ctrl.who_am_i == mm.WHOAMI:
            return DeviceType.SENSOR
        return DeviceType.HUB

    @property
    def is_connected(self):
        return self._state not in (_State.DISCONNECTED, _State.INITIALIZING)

    @property
    def is_initializing(self):
        return self._state == _State.INITIALIZING

    @property
    def is_streaming(self):
        return self._state == _State.STREAMING

    @property
    def is_logging(self):
        if self._ctrl is None:
            return False
        if self.type == DeviceType.SENSOR:
            return self._ctrl.logging
        return bool(self._ctrl.hub_status & 0x01)

    @property
    def max_packet_size(self):
        return self._ble.max_packet_size

    @max_packet_size.setter
    def max_packet_size(self, value):
        self._ble.max_packet_size = value

    @property
    def algorithm_selection(self):
        return to_enum(Algorithm, self._ctrl.algorithm_selection)

    @property
    def is_time_sync_enabled(self):
        return self._ctrl is not None and (self._ctrl.esb_radio & 0x7F) != 0

    @property
    def is_time_sync_master(self):
        return self.is_time_sync_enabled and (self._ctrl.esb_radio & 0x80) != 0

    # -- connection ------------------------------------------------------
    def _handlers(self):
        return [(self._ble.data, self._on_data), (self._ble.tx, self._on_tx),
                (self._ble.write_complete, self._on_write_complete)]

    def init(self, parser):
        for event, handler in self._handlers():
            event += handler
        if parser is not None:
            self._parser = parser
            parser.data_received += self._on_received
        # Enable memory writes on the device.
        self._ble.write_memory(mm.ADDR_PIN, mm.PIN.to_bytes(4, "little"))
        self._state = _State.INITIALIZING

    def disconnect(self):
        self._state = _State.DISCONNECTED
        if self._parser is not None:
            self._parser.data_received -= self._on_received
            self._parser = None
        for event, handler in self._handlers():
            event -= handler
        self._ble = Ble2M()
        self._streaming_data = False
        self.battery = 0.0
        auto = self.auto_calibration_on
        self._clear_calibration()
        self.auto_calibration_on = auto

    def reset(self):
        self.disconnect()
        self._ctrl = None
        self.id = self.address = 0
        self._clear_info()

    def read_memory(self):
        self._assert_connected()
        if _State.CONNECTED <= self._state <= _State.FIELD_MAPPING:
            self._ble.read_memory(mm.CTRL_ADDR, self._CTRL_SIZE)

    def _assert_connected(self):
        if self._state == _State.DISCONNECTED:
            raise RuntimeError("The QSense Motion Device is not connected. "
                               "Make sure that you call init() before calling this method.")

    # -- configuration ---------------------------------------------------
    def _config_bytes(self):
        return bytearray(self._ctrl.state[4:6])

    def _write(self, address, data):
        if self._ble.connected:
            self._ble.write_memory(address, bytes(data))

    def set_acc_sensitivity(self, value: SensitivityAcc):
        if self.is_peripheral:
            return
        data = self._config_bytes()
        data[0] = ((data[0] & 0xF3) | (value << 2)) & 0xFF
        self._write(mm.ADDR_STATE, data)
        self._acc_scale = ACC_SCALE_FACTORS[value]

    def set_gyr_sensitivity(self, value: SensitivityGyr):
        if self.is_peripheral:
            return
        data = self._config_bytes()
        data[0] = ((data[0] & 0x0F) | (value << 4)) & 0xFF
        self._write(mm.ADDR_STATE, data)
        self._gyr_scale = GYR_SCALE_FACTORS[value]

    def set_data_buffering(self, value: Buffering):
        if self.is_peripheral:
            return
        data = self._config_bytes()
        data[1] = ((value << 4) | (data[1] & 0x0F)) & 0xFF  # C# indexed data[5] and crashed
        self._write(mm.ADDR_STATE, data)
        self.data_buffering = value

    def set_sampling_rate(self, value: SamplingRate):
        if self.is_peripheral:
            return
        data = self._config_bytes()
        data[1] = (value & 0x0F) | (data[1] & 0xF0)
        self._write(mm.ADDR_STATE, data)
        self.sampling_rate = value

    def set_sensor_config(self, acc_sens, gyr_sens, sampling_rate, buffering, autocalibrate_on=False):
        if self.is_peripheral:
            return
        data = self._config_bytes()
        data[0] = ((data[0] & 0x03) | (acc_sens << 2) | (gyr_sens << 4)
                   | (0x80 if autocalibrate_on else 0)) & 0xFF
        data[1] = ((sampling_rate & 0x0F) | (buffering << 4)) & 0xFF
        if data != self._config_bytes():
            self._write(mm.ADDR_STATE, data)
        self._acc_scale = ACC_SCALE_FACTORS[acc_sens]
        self._gyr_scale = GYR_SCALE_FACTORS[gyr_sens]
        self.sampling_rate = sampling_rate
        self.data_buffering = buffering

    def set_data_mode(self, value: DataMode):
        if self.is_peripheral or not self._ble.connected:
            return
        self._write(mm.ADDR_DATA_MODE, [value])
        self.mode = value

    def set_device_name(self, name: str):
        if self.is_peripheral or not self._ble.connected:
            return
        self._write(mm.ADDR_DEVICE_NAME, name.encode("ascii", "replace")[:12].ljust(12, b"\0"))
        self.name = name
        self.device_name_changed.emit(self, name)

    def set_algorithm(self, value: Algorithm):
        if self.is_peripheral or not self._ble.connected:
            return
        self._write(mm.ADDR_ALGORITHM_SELECTION, [value])
        self._ctrl.algorithm_selection = int(value)

    def set_annotation(self, value: int):
        self._assert_connected()
        if not self.is_peripheral:
            self._write(mm.ADDR_ANNOTATION, [value])

    # -- calibration -------------------------------------------------------
    def _modify_config(self, set_bits=0, keep_mask=0xFF):
        data = self._config_bytes()
        data[0] = (data[0] & keep_mask) | set_bits
        self._write(mm.ADDR_STATE, data)
        return bytes(data)

    def _change_config(self, set_bits=0, keep_mask=0xFF):
        self._assert_connected()
        if self.is_peripheral:
            return
        try:
            self._modify_config(set_bits, keep_mask)
        except Exception:
            log.debug("Writing configuration failed", exc_info=True)

    def enable_autocalibration(self):
        self._change_config(set_bits=0x80)

    def disable_autocalibration(self):
        self._change_config(keep_mask=0x7F)

    def _calibrate(self, new_state, set_bits=0, keep_mask=0xFF, reset_progress=False):
        self._assert_connected()
        if self.is_peripheral:
            return
        self._state = new_state
        if reset_progress:
            self.state_received -= self._on_mapping_state
            if new_state == _State.FIELD_MAPPING:
                self.state_received += self._on_mapping_state
        try:
            if self._ble.connected:
                data = self._modify_config(set_bits, keep_mask)
                self._after_calibration_write(new_state, data)
                if reset_progress:
                    self.mag_field_mapping_progress = 0
            self._streaming_data = False
        except Exception:
            log.debug("Calibration command failed", exc_info=True)

    def _after_calibration_write(self, new_state, data):
        pass

    def start_mag_field_mapping(self):
        self._calibrate(_State.FIELD_MAPPING, set_bits=0x02, reset_progress=True)

    def stop_mag_field_mapping(self):
        self._calibrate(_State.CONNECTED, keep_mask=0xFD, reset_progress=True)

    def start_offset_compensation(self):
        self._calibrate(_State.OFFSET_COMPENSATION, set_bits=0x01)

    # -- synchronisation ---------------------------------------------------
    def start_sync(self, network_key: int, is_master: bool = False):
        self._assert_connected()
        if self.is_peripheral:
            return
        self._write(mm.ADDR_ESB_RADIO, [(network_key & 0x7F) | (0x80 if is_master else 0)])
        self._write(mm.ADDR_HUB_MODE, [2])

    def stop_sync(self):
        self._assert_connected()
        if self.is_peripheral:
            return
        self._write(mm.ADDR_ESB_RADIO, [0])
        self._write(mm.ADDR_HUB_MODE, [0])

    # -- streaming and logging ---------------------------------------------
    def start_streaming(self):
        self._assert_connected()
        if self.is_peripheral:
            return
        self._state = _State.STREAMING
        try:
            # Set before sending, so a fast reply from another thread is not dropped.
            self._streaming_data = True
            if self._ble.connected:
                address = mm.DATA_ADDR if self.type == DeviceType.HUB else mm.CONF_ADDR
                self._ble.stream_memory(address, mm.CONF_SIZE)
        except Exception:
            self._streaming_data = False
            log.debug("Start streaming failed", exc_info=True)

    def stop_streaming(self):
        self._assert_connected()
        if self.is_peripheral:
            return
        self._state = _State.CONNECTED
        try:
            if self._ble.connected:
                self._ble.abort()
            self._streaming_data = False
        except Exception:
            log.debug("Stop streaming failed", exc_info=True)

    @abstractmethod
    def start_logging(self): ...

    @abstractmethod
    def stop_logging(self): ...

    # -- incoming and outgoing data ------------------------------------------
    def _on_received(self, sender, text):
        try:
            self._ble.receive(hex_to_bytes(text))
        except Exception:
            log.debug("Receive failed", exc_info=True)
            self.communication_error.emit(self)

    def _on_tx(self, sender, packet):
        try:
            if self._parser is not None:
                self._parser.write(packet.hex().upper())
        except Exception:
            log.debug("Write failed", exc_info=True)
            self.communication_error.emit(self)

    def _on_write_complete(self, sender, e):
        if e.address == mm.ADDR_PIN:
            self._ble.read_memory(mm.CTRL_ADDR, self._CTRL_SIZE)
        elif e.address == mm.ADDR_TIME and len(e.data) == 4 and self._state == _State.INITIALIZING:
            self.initialization_done.emit(self, self.serial_number)
            self._state = _State.CONNECTED

    @abstractmethod
    def _on_data(self, sender, e): ...

    def _on_mapping_state(self, sender, e):
        self.mag_field_mapping_progress = e.mag_field_mapping_progress
        if self.mag_field_mapping_progress == 100:
            self.state_received -= self._on_mapping_state
            self._state = _State.CONNECTED
            self.mag_field_mapping_done.emit(self)

    def _extract_state(self, s):
        self.offset_compensated = s[0] == 1
        self.mag_field_mapped = s[1] == 1
        self.mag_field_mapping_progress = s[2] * 10
        self.connection_interval = s[3] * 1.25
        self.offset_compensation_on = (s[4] & 0x01) == 1
        self.magnetic_field_mapping_on = (s[4] & 0x02) == 1  # always False, as in C#
        self.acc_sensitivity = to_enum(SensitivityAcc, (s[4] & 0x0C) >> 2)
        self.gyr_sensitivity = to_enum(SensitivityGyr, (s[4] & 0x70) >> 4)
        self.auto_calibration_on = bool(s[4] & 0x80)
        self.sampling_rate = to_enum(SamplingRate, s[5] & 0x0F)
        self.data_buffering = to_enum(Buffering, s[5] >> 4)
        return StateReceivedEventArgs(
            self.offset_compensation_on, self.offset_compensated, self.magnetic_field_mapping_on,
            self.mag_field_mapped, self.mag_field_mapping_progress, self.acc_sensitivity,
            self.gyr_sensitivity, self.auto_calibration_on, self.sampling_rate,
            self.data_buffering, self.connection_interval)

    def _apply_ctrl(self, data):
        """Update public fields from a control block and raise change events."""
        ctrl = self._ctrl = mm.MemMapCtrl(data)
        self.id, self.address = ctrl.id, ctrl.address
        self.serial_number = f"{ctrl.address:x}-{format(ctrl.id, 'x')[:4]}".upper()
        v = ctrl.version
        self.version = f"v{(v >> 16) & 0xFF}.{(v >> 8) & 0xFF}.{v & 0xFF}"
        old_name, old_battery, old_motion = self.name, self.battery, self.motion_level
        self.name = ctrl.name.split("\0")[0]
        self.battery = float(ctrl.battery)
        self.motion_level = ctrl.motion_level
        self.mode = ctrl.data_mode

        new_state = self._extract_state(ctrl.state)
        if self._state == _State.OFFSET_COMPENSATION and new_state.is_offset_compensated:
            self._state = _State.CONNECTED
        # StateUpdate in C#
        new_state = self._extract_state(ctrl.state)
        self._acc_scale = ACC_SCALE_FACTORS[new_state.acc_sensitivity]
        self._gyr_scale = GYR_SCALE_FACTORS[new_state.gyro_sensitivity]
        if self._prev_state != bytes(ctrl.state):
            self._prev_state = bytes(ctrl.state)
            self.state_received.emit(self, new_state)

        if old_name != self.name:
            self.device_name_changed.emit(self, self.name)
        if old_battery != self.battery:
            self.battery_received.emit(self, self.battery)
        if old_motion != self.motion_level:
            self.motion_level_received.emit(self, self.motion_level)

    def _send_time(self):
        self._ble.write_memory(mm.ADDR_TIME, local_now_seconds().to_bytes(4, "little"))

    def _check_pin(self):
        if self._ctrl.pin not in (mm.PIN, mm.PIN_TEST):
            self.memory_access_was_disabled.emit(self, self.serial_number)
