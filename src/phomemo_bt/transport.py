"""
Device discovery and data transport helpers for Phomemo Bluetooth printers.
"""

from __future__ import annotations

import sys
import time
from dataclasses import dataclass
from typing import Iterable, List, Sequence

import serial
from serial.tools import list_ports

DEFAULT_DEVICE = "/dev/cu.Mrin_M02"
DEFAULT_BAUDRATE = 115200
DEFAULT_TIMEOUT = 5.0


@dataclass
class DeviceInfo:
    path: str
    description: str
    hwid: str


def discover_devices(hints: Sequence[str] | None = None) -> List[DeviceInfo]:
    """
    Return candidate serial ports that could correspond to the printer.

    hints optionally contains substrings that must be present to accept a port.
    """
    ports = []
    substrings = tuple(hints or ("Mr", "Phomemo", "M02"))
    for port in list_ports.comports():
        if port.device is None:
            continue
        if substrings and not any(token.lower() in (port.description or "").lower() or token.lower() in port.device.lower() for token in substrings):
            continue
        ports.append(DeviceInfo(port.device, port.description or "", port.hwid or ""))
    return ports


class SerialTransport:
    """
    Thin wrapper over pyserial that writes the ESC/POS stream to the Bluetooth serial port.
    """

    def __init__(
        self,
        device: str = DEFAULT_DEVICE,
        baudrate: int = DEFAULT_BAUDRATE,
        timeout: float = DEFAULT_TIMEOUT,
        chunk_size: int = 512,
        exclusive: bool = False,
    ):
        self.device = device
        self.baudrate = baudrate
        self.timeout = timeout
        self.exclusive = exclusive
        self.chunk_size = chunk_size

    def send(self, payload: bytes) -> None:
        """Write the entire payload to the serial device."""
        try:
            deadline = time.monotonic() + self.timeout
            deadline = time.monotonic() + self.timeout
            with serial.Serial(
                self.device,
                self.baudrate,
                timeout=1.0,
                write_timeout=1.0,
                exclusive=self.exclusive,
            ) as port:
                # explicitly assert DTR to keep the session alive when using Bluetooth serial adapters
                port.dtr = True
                port.reset_output_buffer()
                total_written = 0
                offset = 0
                while offset < len(payload):
                    chunk = payload[offset : offset + self.chunk_size]
                    try:
                        written = port.write(chunk)
                    except serial.SerialTimeoutException as exc:
                        raise TimeoutError(f"Serial write timed out on {self.device}") from exc
                    if written == 0:
                        raise TimeoutError(f"No progress writing to {self.device}; chunk stalled.")
                    total_written += written
                    offset += written
                    # Small pacing delay so the Bluetooth link can keep up.
                    time.sleep(0.02)
                    if time.monotonic() > deadline:
                        raise TimeoutError(f"Timed out sending data to {self.device}.")
                if total_written != len(payload):
                    raise IOError(f"Short write: expected {len(payload)} bytes, wrote {total_written}")
                # Attempt to drain printer status without blocking indefinitely.
                try:
                    status = port.read(64)
                    if status:
                        print(f"Printer status: {status.hex(' ')}", file=sys.stderr)
                except serial.SerialException:
                    pass
        except serial.SerialException as exc:
            raise ConnectionError(f"Failed to send data to {self.device}: {exc}") from exc
