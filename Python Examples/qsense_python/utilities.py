import logging
from datetime import datetime, timedelta

log = logging.getLogger("qsense")
EPOCH = datetime(1970, 1, 1)
_HEX = frozenset("0123456789abcdefABCDEF")


def unix_timestamp_from_datetime(t: datetime) -> int:
    """Seconds between 1970-01-01 and t's wall-clock value (no timezone conversion)."""
    return int((t.replace(tzinfo=None) - EPOCH).total_seconds()) & 0xFFFFFFFF


def unix_timestamp_to_datetime(ts: int) -> datetime:
    return EPOCH + timedelta(seconds=ts)


def local_now_seconds() -> int:
    """The original sends LOCAL time as the 'unix' time; this is deliberate."""
    return unix_timestamp_from_datetime(datetime.now())


def hex_to_bytes(text: str) -> bytes:
    if not _HEX.issuperset(text):
        log.debug("Corrupt packet")
        return b""
    return bytes.fromhex(text[: len(text) // 2 * 2])
