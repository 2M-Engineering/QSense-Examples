# QSense Motion – Python examples

`qsense_python` is a pure-Python implementation of the
[QSense Motion Sensor Interface](https://qsense-motion.com/support/documentation/sensor-interface/)
and the [QSense USB BLE Dongle interface](https://qsense-motion.com/support/documentation/dongle-interface/),
ported from the QSenseDotNet libraries in this repository. Use it as a starting point for
your own integration, or as an executable reference next to the PDF documentation.

## Requirements

- Python 3.8 or newer
- [pyserial](https://pypi.org/project/pyserial/) — the only third-party dependency, and
  only needed for the serial transport

```bash
pip install -r requirements.txt
```

## Running the example

`example_stream.py` scans with the dongle, starts streaming from the first sensor that
connects, prints a line per packet for 30 seconds, then stops streaming and closes the
port. Set `COMPORT` to the dongle's serial port first — `COM3` on Windows,
`/dev/ttyACM0` on Linux, `/dev/cu.usbmodem*` on macOS.

```bash
cd "Python Examples"
python example_stream.py
```

```
7C2E4B1A9F30-A1B2 14:22:07.512500 quat=Quaternion(w=0.71, x=0.0, y=0.0, z=0.70) acc=[0.01, 0.02, 1.00] gyr=[0.1, -0.2, 0.0]
```

## Module layout

| Module | Contents |
| --- | --- |
| `dongle.py` | `Dongle` — the USB dongle: scanning, connecting, whitelists, status polling, and the `$`-framed ASCII-hex serial protocol. `DongleCommunication` wraps each of the 13 channels as a transport. |
| `device.py` | `Device` — behaviour shared by sensors and HUBs: configuration, calibration, time synchronization, streaming and the control-block decoding that drives the change events. |
| `sensor.py` | `Sensor` — a single sensor, plus on-sensor logging, log download and the LED. |
| `hub.py` | `Hub` — the FieldSync HUB: relayed reads and writes to peripherals, peripheral tracking, recording configuration and reading back `data.txt`. |
| `uart.py` | `Uart` — a sensor or HUB connected directly over USB instead of through the dongle. |
| `ble2m.py` | `Ble2M` — the Core Interface request/response state machine, with a request queue and a 5-second timeout. |
| `packet.py` | The Core Interface packet header and its opcodes. |
| `memmap.py` | Memory-map addresses and `MemMapCtrl`, the control-block (de)serialiser. |
| `stream_packet.py` | `StreamPacket`, `Quaternion`, `Raw9Dof` — decoding of every stream data format. |
| `enums.py` | Sampling rates, buffering, sensitivities, data modes, algorithms, and the accelerometer and gyroscope scale factors. |
| `communication.py` | `Communication` — the abstract transport to implement for your own BLE or serial stack. |
| `serial_communication.py` | `SerialCommunication` — pyserial transport at 460800 baud with a reader thread. |
| `events.py` | `Event` — a small stand-in for C# events, used throughout. |
| `utilities.py` | Timestamp conversion, hex parsing and the package logger. |

## Event model

Events mirror the C# API. Subscribe with `+=` and unsubscribe with `-=`; every handler is
called as `handler(sender, arg)`.

```python
sensor.stream_packet_received += on_packet
sensor.state_received += on_state
sensor.battery_received += on_battery
```

Handlers run on the serial reader thread, so hand data over to your own queue rather than
doing heavy work inside them.

## Decoded packet data

`StreamPacket` exposes the decoded contents of one packet, whatever the data mode:

- `quaternions` — a list of `Quaternion(w, x, y, z)`, already normalised for the 16-bit modes
- `acc`, `gyr`, `mag` — lists of `[x, y, z]`, scaled to g, dps and gauss, empty when the
  mode does not carry that channel
- `free_acceleration` — gravity-compensated acceleration, in Mixed mode
- `timestamp`, `seconds`, `milliseconds`, `sync_ok`, `annotation`, `battery`,
  `interference`, `buffering`, `data_mode`

`split(count)` divides a HUB packet into one packet per device, with the HUB itself first.

## Custom transports

To use your own BLE stack instead of the dongle, subclass `Communication`, send the
uppercase hex string passed to `write()` to the device, and call
`self.data_received.emit(self, hex_string)` for incoming data. Pass the instance to
`Device.init()`.

## Writing to device memory

`Device.init()` writes the access PIN before anything else; configuration writes are
rejected by the sensor until it has been accepted. If the PIN in a later control block is
no longer valid, `memory_access_was_disabled` is raised and the dongle drops the device.

## Known limitations

- `UartSerialCommunication` in `uart.py` is a placeholder. The original UART
  `SerialCommunication.cs` was not part of the ported source, so it reuses the dongle's
  baud rate and `enable_bootloader()` and `reboot()` are not implemented.
- `Sensor.download_failed` and `Uart.sensor_disconnected` are declared for API parity but
  are never raised, as in the original.
- `Sensor.start_download()` erases the on-sensor file once the download completes, and
  `Hub.start_download()` truncates `data.txt` to its header. Keep the packets you receive.
- `Hub.start_download()` reports only packets newer than `min_timestamp`; the rest are
  lost when the file is truncated.
- Enabling the package logger shows the swallowed protocol errors:
  `logging.getLogger("qsense").setLevel(logging.DEBUG)`.
