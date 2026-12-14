import math
import struct
from datetime import timedelta
from typing import NamedTuple

from .enums import ACC_SCALE_FACTORS, GYR_SCALE_FACTORS, Buffering, DataMode, to_enum
from .utilities import EPOCH

PACKET_SIZE = 237
MAG_SCALE = 0.0015
_BUFFERING_COUNT = {1: 1, 2: 2, 4: 4, 5: 5, 8: 8, 10: 10, Buffering.B20: 20, Buffering.B40: 40}


class Quaternion(NamedTuple):
    w: float
    x: float
    y: float
    z: float

    def normalized(self) -> "Quaternion":
        norm = math.sqrt(sum(c * c for c in self))
        if norm == 0:
            return Quaternion(*([math.nan] * 4))  # same as System.Numerics
        return Quaternion(*(c / norm for c in self))


def read_packed(data_bits: int, index: int, buf: bytes) -> int:
    """Read the index-th signed data_bits-wide value from a bit-packed buffer."""
    byte_index, bit_index = divmod(index * data_bits, 8)
    value = (struct.unpack_from("<I", buf, byte_index)[0] >> bit_index) & ((1 << data_bits) - 1)
    if value & (1 << (data_bits - 1)):
        value -= 1 << data_bits
    return value


class Raw9Dof:
    def __init__(self, acc=(), gyr=(), mag=()):
        self.acc, self.gyr, self.mag = list(acc), list(gyr), list(mag)

    @classmethod
    def parse(cls, buf, pos, acc_scale, gyr_scale, acc=True, gyr=True, mag=True):
        values = []
        for included, scale in ((acc, acc_scale), (gyr, gyr_scale), (mag, MAG_SCALE)):
            if included:
                values.append([v * scale for v in struct.unpack_from("<3h", buf, pos)])
                pos += 6
            else:
                values.append([])
        return cls(*values)


class StreamPacket:
    def __init__(self, buf: bytes = None):
        self.data_mode = DataMode.MIXED
        self.interference = self.buffering = self.battery = self.annotation = 0
        self.seconds = 0
        self.milliseconds = 0.0
        self.sync_ok = False
        self.raw = []
        self.quaternions = []
        self.free_acceleration = []
        if buf is not None:
            if len(buf) != PACKET_SIZE:
                raise ValueError("Wrong PacketSize")
            self._parse(buf)

    @property
    def timestamp(self):
        return EPOCH + timedelta(seconds=self.seconds, milliseconds=self.milliseconds)

    def _channel(self, name):
        if not self.raw or not getattr(self.raw[0], name):
            return []
        return [list(getattr(r, name)) for r in self.raw]

    @property
    def acc(self):
        return self._channel("acc")

    @property
    def gyr(self):
        return self._channel("gyr")

    @property
    def mag(self):
        return self._channel("mag")

    def split(self, count: int):
        """Split a hub packet into one packet per device (hub first)."""
        packets = []
        for i in range(count):
            p = StreamPacket()
            for attr in ("data_mode", "buffering", "seconds", "milliseconds",
                         "interference", "battery", "annotation", "sync_ok"):
                setattr(p, attr, getattr(self, attr))
            if self.data_mode == DataMode.RAW:
                p.raw = [self.raw[i]]
            elif self.data_mode == DataMode.GYRO100_ACC100:
                p.raw = [self.raw[i], self.raw[i + count]]
            elif self.data_mode in (DataMode.QUAT100_ACC50, DataMode.QUAT100_MAG50):
                p.raw = [self.raw[i]]
                p.quaternions = [self.quaternions[i], self.quaternions[i + count]]
            else:
                raise ValueError("Wrong data mode")
            packets.append(p)
        return packets

    def _parse(self, buf):
        mode = buf[0] & 0x0F
        self.data_mode = to_enum(DataMode, mode)
        self.buffering = buf[0] >> 4
        self.seconds = struct.unpack_from("<I", buf, 1)[0]
        self.milliseconds = struct.unpack_from("<H", buf, 5)[0] * 1.25
        if mode == 0 and self.buffering == 0 and self.seconds == 0:
            return  # empty packet
        self.interference = buf[7] & 0x07
        self.battery = buf[7] >> 3
        self.annotation = buf[8]
        self.sync_ok = (buf[9] & 0x01) == 1
        acc_scale = ACC_SCALE_FACTORS[(buf[9] & 0x30) >> 4]
        gyr_scale = GYR_SCALE_FACTORS[(buf[9] & 0x0E) >> 1]
        n = self.buffering

        if mode == DataMode.MIXED:
            self.quaternions = [Quaternion(*struct.unpack_from("<4f", buf, 10))]
            self.free_acceleration = list(struct.unpack_from("<3f", buf, 26))
            self.raw = [Raw9Dof.parse(buf, 38 + 18 * j, acc_scale, gyr_scale) for j in range(n)]
        elif mode == DataMode.RAW:
            self.raw = [Raw9Dof.parse(buf, 10 + 18 * j, acc_scale, gyr_scale) for j in range(n)]
        elif mode == DataMode.QUAT:
            self.quaternions = [Quaternion(*struct.unpack_from("<4f", buf, 10 + 16 * j)) for j in range(n)]
        elif mode == DataMode.OPTIMIZED:
            self.quaternions = self._int16_quats(buf, n)
            self.raw = [Raw9Dof.parse(buf, 90 + 12 * j, acc_scale, gyr_scale, mag=False)
                        for j in range(n)]
        elif mode == DataMode.QUAT_MAG:
            self.quaternions = self._int16_quats(buf, n)
            self.raw = [Raw9Dof.parse(buf, 90 + 6 * j, 0, 0, acc=False, gyr=False) for j in range(n)]
        elif mode in (DataMode.QUAT100_ACC50, DataMode.QUAT100_MAG50):
            count = _BUFFERING_COUNT[n]
            is_acc = mode == DataMode.QUAT100_ACC50
            self.quaternions = self._int16_quats(buf, count)
            self.raw = [Raw9Dof.parse(buf, 170 + 6 * j, acc_scale, gyr_scale,
                                      acc=is_acc, gyr=False, mag=not is_acc)
                        for j in range(count // 2)]
        elif mode == DataMode.GYRO100_ACC100:
            # The format always carries 20 samples; the C# code fails for other values.
            if _BUFFERING_COUNT[n] != 20:
                raise ValueError("Gyro100Acc100 requires buffering of 20")
            packed = bytes(buf[10:235]) + b"\0\0"
            for i in range(20):
                v = [read_packed(15, i * 6 + k, packed) for k in range(6)]
                self.raw.append(Raw9Dof([x * acc_scale * 2 for x in v[:3]],
                                        [x * gyr_scale * 2 for x in v[3:]]))

    @staticmethod
    def _int16_quats(buf, count):
        return [Quaternion(*(v / 32767.0 for v in struct.unpack_from("<4h", buf, 10 + 8 * j))).normalized()
                for j in range(count)]
