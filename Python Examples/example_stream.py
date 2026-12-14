"""Example: scan with the dongle, stream from the first sensor that connects for 30 s, then shut down.

Run from the folder that contains the `qsense_python` package:  python example_stream.py
"""
import time

from qsense_python.dongle import Dongle

COMPORT = "COM3"  # e.g. "COM3" on Windows, "/dev/ttyACM0" on Linux
STREAM_SECONDS = 30


def on_packet(sender, packet):
    # Called on the serial reader thread for every incoming packet.
    q = packet.quaternions[0] if packet.quaternions else None
    acc = packet.acc[0] if packet.acc else None
    gyr = packet.gyr[0] if packet.gyr else None
    print(f"{sender.serial_number} {packet.timestamp:%H:%M:%S.%f} quat={q} acc={acc} gyr={gyr}")


def main():
    # 1) Create the dongle.
    dongle = Dongle(COMPORT)

    # 3) When a sensor connects, start streaming.
    def on_sensor_connected(sender, channel):
        sensor = dongle.devices[channel]
        print(f"Sensor {sensor.serial_number} connected on channel {channel}")
        sensor.stream_packet_received += on_packet
        sensor.start_streaming()

    dongle.sensor_connected += on_sensor_connected

    # 2) Start scanning.
    dongle.start_scanning()

    # 4) Data is printed by on_packet while we wait.
    time.sleep(STREAM_SECONDS)

    # 5) Stop streaming, disconnect and close.
    for sensor in dongle.devices:
        if sensor.is_streaming:
            sensor.stop_streaming()
    dongle.disconnect()
    dongle.close()


if __name__ == "__main__":
    main()
