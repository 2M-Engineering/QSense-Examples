# QSense Motion – MATLAB examples

The `+qsense` package is a MATLAB implementation of the
[QSense Motion Sensor Interface](https://qsense-motion.com/support/documentation/sensor-interface/)
and the [QSense USB BLE Dongle interface](https://qsense-motion.com/support/documentation/dongle-interface/).
It carries the same classes as the Python package in this repository, so measurements can
be configured, streamed and analysed without leaving MATLAB.

## Requirements

MATLAB R2019b or newer, for `serialport`. No toolboxes are required.

Add the folder that *contains* `+qsense` to the path — not the `+qsense` folder itself:

```matlab
addpath('MATLAB Examples')
```

## Running the example

`example_stream.m` scans with the dongle, starts streaming from the first sensor that
connects, prints a line per packet for 30 seconds, then stops streaming and closes the
port. Set `comport` first — `COM3` on Windows, `/dev/ttyACM0` on Linux,
`/dev/cu.usbmodem*` on macOS.

```matlab
example_stream
```

## Two things to know first

**Indexes are 1-based.** Channel numbers in `sensorConnected`, indexes into
`dongle.devices`, peripheral indexes and relay handles all start at 1 and are converted to
the 0-based wire values internally.

**Callbacks only run while MATLAB is idle.** Serial and timer callbacks are serviced at the
prompt and inside `pause`, `drawnow` and `waitfor`. A script therefore has to `pause`
rather than spin in a busy loop, and commands that expect a reply need a short `pause`
after them:

```matlab
sensor.stopStreaming();
pause(0.5);            % let the abort command go out
dongle.disconnect();
```

## Classes

| Class | Contents |
| --- | --- |
| `qsense.Dongle` | The USB dongle: scanning, connecting, whitelists, status polling, and the `$`-framed ASCII-hex serial protocol. `devices` is a 1x13 cell array. |
| `qsense.Device` | Abstract base of `Sensor` and `Hub`: configuration, calibration, time synchronization, streaming, control-block decoding. |
| `qsense.Sensor` | A single sensor, plus on-sensor logging, log download and the LED. |
| `qsense.Hub` | The FieldSync HUB: relayed reads and writes to peripherals, peripheral tracking, recording configuration and reading back `data.txt`. |
| `qsense.Uart` | A sensor or HUB connected directly over USB instead of through the dongle. |
| `qsense.Ble2M` | The Core Interface request/response state machine, with a request queue and timeout. |
| `qsense.StreamPacket` | One decoded packet, in every data format. |
| `qsense.MemMapCtrl`, `qsense.MemMap` | Control-block (de)serialisation and memory-map addresses. |
| `qsense.Communication`, `qsense.SerialCommunication`, `qsense.DongleCommunication` | Transports. Subclass `Communication` to plug in your own BLE stack. |
| `qsense.Event` | A small stand-in for C# events. |
| `qsense.RearmTimer` | A re-armable one-shot timer built on `timer`. |

Enumerations are constant classes: `qsense.DataMode.RAW`, `qsense.SamplingRate.HZ100`,
`qsense.Buffering.B20`, `qsense.SensitivityAcc.G8`, `qsense.SensitivityGyr.DPS2000`,
`qsense.Algorithm.DOF9`, `qsense.LEDAnimation.BLINKING`.

## Events

Subscribe with `add`, unsubscribe with `remove`. Handlers are called as
`handler(sender, arg)`. Keep the function handle you passed to `add` if you intend to
remove it later — `remove` matches on the handle itself.

```matlab
h = @onPacket;
sensor.streamPacketReceived.add(h);
...
sensor.streamPacketReceived.remove(h);
```

## Decoded packet data

`qsense.StreamPacket` returns MATLAB-native shapes rather than the Python lists:

| Property | Shape |
| --- | --- |
| `quaternions` | Nx4 double, columns `[w x y z]` |
| `acc`, `gyr`, `mag` | Nx3 double, or `[]` when the mode does not carry that channel |
| `raw` | 1xN struct array with fields `acc`, `gyr`, `mag` |
| `freeAcceleration` | 1x3 double, in Mixed mode |
| `timestamp` | `datetime` |

Also available: `seconds`, `milliseconds`, `syncOk`, `annotation`, `battery`,
`interference`, `buffering`, `dataMode`. `split(count)` divides a HUB packet into a
1xcount cell array of packets, with the HUB itself first.

## Debug logging

Protocol errors are swallowed by default, as in the C# original. To see them:

```matlab
qsense.debugLog(true);     % qsense.debugLog(false) to turn it off again
```

## Cleaning up

`close()` stops the dongle's timer, disconnects every device and releases the serial port.
Deleting the object does the same. A dongle object left in the workspace keeps the port
open, so call `clear dongle` or `delete(dongle)` after `close()` if you want to reopen it.

## Known limitations

- `qsense.UartSerialCommunication` is a placeholder. The original UART
  `SerialCommunication.cs` was not part of the ported source, so it reuses the dongle's
  baud rate and `enableBootloader` and `reboot` raise an error.
- `downloadFailed` on `Sensor` and `sensorDisconnected` on `Uart` are declared for API
  parity but are never raised, as in the original.
- `Sensor.startDownload` erases the on-sensor file once the download completes, and
  `Hub.startDownload` truncates `data.txt` to its header. Keep the packets you receive.
- On releases without `ErrorOccurredFcn`, unplugging the dongle is only noticed when a
  write fails.
