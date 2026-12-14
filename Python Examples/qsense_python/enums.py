from enum import IntEnum


class DeviceType(IntEnum):
    SENSOR = 0
    HUB = 1


class DataMode(IntEnum):
    MIXED = 0
    RAW = 1
    QUAT = 2
    OPTIMIZED = 3
    QUAT_MAG = 4
    QUAT100_MAG50 = 5
    QUAT100_ACC50 = 6
    GYRO100_ACC100 = 7


class Algorithm(IntEnum):
    DOF9 = 0
    DOF6 = 1


class LEDAnimation(IntEnum):
    BLINKING = 0
    FIXED = 1


class MagFieldMapQuality(IntEnum):
    BAD = 0
    GOOD = 1


class MagInterference(IntEnum):
    NONE = 1
    SOFT_IRON = 2
    HARD_IRON = 3
    CHANGE_OF_ENVIRONMENT = 4


class SamplingRate(IntEnum):
    HZ50 = 7
    HZ100 = 8
    HZ200 = 9
    HZ400 = 10
    HZ800 = 11


class Buffering(IntEnum):
    B1 = 1
    B2 = 2
    B4 = 4
    B5 = 5
    B8 = 8
    B10 = 10
    B20 = 11
    B40 = 12


class SensitivityAcc(IntEnum):
    G2 = 0
    G4 = 2
    G8 = 3
    G16 = 1


class SensitivityGyr(IntEnum):
    DPS250 = 0
    DPS125 = 1
    DPS500 = 2
    DPS1000 = 4
    DPS2000 = 6


def to_enum(cls, value):
    """C# allows casting any integer to an enum; return the raw int if unknown."""
    try:
        return cls(value)
    except ValueError:
        return value


ACC_SCALE_FACTORS = (0.000061, 0.000488, 0.000122, 0.000244)
GYR_SCALE_FACTORS = (0.008750, 0.004375, 0.0175, 0.0, 0.035, 0.0, 0.07)
