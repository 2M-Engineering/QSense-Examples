from abc import ABC, abstractmethod

from .events import Event


class Communication(ABC):
    """Transport you implement (ICommunication in C#).

    write() receives an uppercase hex string to send to the device. For incoming
    data call self.data_received.emit(self, hex_string).
    """

    def __init__(self):
        self.data_received = Event()

    @abstractmethod
    def write(self, data: str) -> None: ...
