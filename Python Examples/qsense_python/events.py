"""Minimal stand-in for C# events. Handlers are called as handler(sender, arg)."""


class Event:
    def __init__(self):
        self._handlers = []

    def __iadd__(self, handler):
        self._handlers.append(handler)
        return self

    def __isub__(self, handler):
        # Like C#: remove the last matching subscription, ignore if absent.
        for i in range(len(self._handlers) - 1, -1, -1):
            if self._handlers[i] == handler:
                del self._handlers[i]
                break
        return self

    def emit(self, sender, arg=None):
        for handler in list(self._handlers):
            handler(sender, arg)
