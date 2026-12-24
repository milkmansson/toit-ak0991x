import expect show *
import math show Point3f
import serial

import ..src.ak0991x

/**
A simulated AK0991x.

The magnetic field changes with every measurement.
*/
class FakeSensor extends serial.Registers implements serial.Device:
  static ADDRESSES ::= #[
    0x00, 0x01, 0x02, 0x03, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18,
  ]

  values/ByteArray := ByteArray 0x33
  mode-writes/List := []
  // How often the status is read until the measurement is ready.
  busy/int := 0
  measurements/int := 0
  // Whether the chip is reset while it measures.
  loses-measurement/bool := false

  constructor hardware-id/int:
    values[0x00] = 0x48
    values[0x01] = hardware-id
    values[0x17] = 104  // 45 degrees.

  registers -> serial.Registers: return this

  measure_:
    measurements++
    values[0x11] = measurements
    values[0x10] |= 1
    if values[0x31] == 1: values[0x31] = 0

  read-bytes address/int count/int -> ByteArray:
    if address >= 0x30: return values[address..address + count]
    if busy > 0:
      busy--
      if busy == 0: measure_
    // The device skips the unused addresses.
    start := ADDRESSES.index-of address
    result := ByteArray count: values[ADDRESSES[start + it]]
    if start + count == ADDRESSES.size: values[0x10] = 0
    return result

  read-bytes address/int count/int [failure] -> ByteArray: return read-bytes address count

  write-bytes address data:
    values.replace address data
    if address == 0x31:
      mode-writes.add data[0]
      if data[0] == 1 and not loses-measurement: busy = 3

  // The functions of the $serial.Device.
  read size/int -> ByteArray: unreachable
  write bytes/ByteArray -> none: unreachable
  write-read_ bytes/ByteArray size/int -> ByteArray: unreachable
  read-address address/ByteArray size/int -> ByteArray: unreachable
  write-address address/ByteArray bytes/ByteArray -> none: unreachable

main:
  test-single
  test-lost-measurement
  test-explicit-single
  test-continuous
  test-sensitivity
  test-temperature

test-single:
  chip := FakeSensor Ak0991x.DEV-ID-AK09916
  sensor := Ak0991x chip
  // Every call must return the values of a new measurement.
  3.repeat:
    expect-equals (0.15 * (it + 1)) sensor.read-magnetic-field.x

test-lost-measurement:
  chip := FakeSensor Ak0991x.DEV-ID-AK09916
  sensor := Ak0991x chip
  chip.loses-measurement = true
  expect-throw DEADLINE-EXCEEDED-ERROR: sensor.read-magnetic-field
  // The next call must start a new measurement.
  chip.loses-measurement = false
  expect-equals 0.15 sensor.read-magnetic-field.x

test-explicit-single:
  chip := FakeSensor Ak0991x.DEV-ID-AK09916
  sensor := Ak0991x chip
  sensor.set-operating-mode Ak0991x.OPMODE-SINGLE-MODE0
  while not sensor.is-data-ready: sleep --ms=1
  expect-equals 0.15 sensor.read-magnetic-field.x
  expect-equals 1 chip.measurements

test-continuous:
  chip := FakeSensor Ak0991x.DEV-ID-AK09916
  // Still active, since only the ESP32 was reset.
  chip.values[0x31] = Ak0991x.OPMODE-CONT-MODE4-100HZ
  sensor := Ak0991x chip
  expect-equals 0 chip.values[0x31]
  sensor.set-operating-mode Ak0991x.OPMODE-CONT-MODE1-10HZ
  sensor.set-operating-mode Ak0991x.OPMODE-CONT-MODE2-20HZ
  sensor.read-magnetic-field
  expect-equals [0, 2, 0, 4] chip.mode-writes

test-sensitivity:
  { Ak0991x.DEV-ID-AK09911: 0.6,
    Ak0991x.DEV-ID-AK09912: 0.15,
    Ak0991x.DEV-ID-AK09916: 0.15,
    Ak0991x.DEV-ID-AK09918: 0.15,
  }.do: | id/int micro-tesla/float |
    chip := FakeSensor id
    sensor := Ak0991x chip
    expect-equals micro-tesla sensor.read-magnetic-field.x

test-temperature:
  sensor := Ak0991x (FakeSensor Ak0991x.DEV-ID-AK09912)
  expect-equals 45.0 sensor.read-temperature
