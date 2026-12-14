import struct
from dataclasses import dataclass
from enum import IntEnum

from .enums import to_enum

_HEADER = struct.Struct("<BIH")


class Opcode(IntEnum):
    NOT_USED = 0
    READ = 1
    DATA = 2
    ABORT = 3
    STREAM = 4
    DATA_WITHOUT_RESPONSE = 5
    RELAY_READ = 6
    RELAY_WRITE = 7
    HIBERNATE = 0xFF


@dataclass
class Packet:
    type: int
    address: int
    length: int
    data: bytes

    @classmethod
    def from_bytes(cls, raw: bytes) -> "Packet":
        opcode, address, length = _HEADER.unpack_from(raw)
        return cls(to_enum(Opcode, opcode), address, length, bytes(raw[_HEADER.size:]))

    def to_bytes(self) -> bytes:
        return _HEADER.pack(self.type, self.address, self.length) + bytes(self.data)
