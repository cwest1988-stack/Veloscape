"""Unit tests for the BLE packet parsers and FTMS commands (no hardware needed)."""
import struct
import unittest

from veloscape_bridge import (CrankCadence, ftms_erg_command, ftms_sim_command, parse_cycling_power,
                              parse_heart_rate, parse_indoor_bike_data, parse_zap_buttons, zap_battery)


class Parsers(unittest.TestCase):
    def test_indoor_bike_data_speed_cadence_power_hr(self):
        flags = 0x0004 | 0x0040 | 0x0200  # cadence, power, hr; bit0 clear => speed present
        data = struct.pack("<HHHhB", flags, 3215, 180, 245, 142)
        self.assertEqual(parse_indoor_bike_data(data), {"speed": 32.15, "cadence": 90.0, "power": 245, "hr": 142})

    def test_indoor_bike_data_skips_optional_fields(self):
        flags = 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0020 | 0x0040  # no inst speed
        data = struct.pack("<H", flags) + struct.pack("<H", 3000) + struct.pack("<H", 170) + b"\x10\x27\x00" + \
            struct.pack("<h", 12) + struct.pack("<h", 301)
        self.assertEqual(parse_indoor_bike_data(data), {"cadence": 85.0, "power": 301})

    def test_cycling_power_with_crank(self):
        c = CrankCadence()
        parse_cycling_power(struct.pack("<HhHH", 0x20, 200, 100, 0), c)
        out = parse_cycling_power(struct.pack("<HhHH", 0x20, 210, 101, 683), c)  # 1 rev in 0.667 s
        self.assertEqual(out["power"], 210)
        self.assertAlmostEqual(out["cadence"], 90.0, delta=0.2)

    def test_crank_wraparound(self):
        c = CrankCadence()
        c.update(65535, 65000)
        self.assertAlmostEqual(c.update(0, (65000 + 683) & 0xFFFF), 90.0, delta=0.2)

    def test_heart_rate(self):
        self.assertEqual(parse_heart_rate(bytes([0x00, 128])), {"hr": 128})
        self.assertEqual(parse_heart_rate(bytes([0x01, 0x2C, 0x01])), {"hr": 300})

    def test_ftms_commands(self):
        self.assertEqual(ftms_sim_command(0.055), struct.pack("<BhhBB", 0x11, 0, 550, 40, 51))
        self.assertEqual(ftms_sim_command(-0.08)[3:5], struct.pack("<h", -800))
        self.assertEqual(ftms_erg_command(250), struct.pack("<Bh", 0x05, 250))

    # Zwift controllers. The frames are the published captures (docs/zwift_controllers.md).
    def test_zwift_click(self):
        self.assertEqual(parse_zap_buttons(bytes.fromhex("3708011001")), set())
        self.assertEqual(parse_zap_buttons(bytes.fromhex("3708001001")), {"plus"})
        self.assertEqual(parse_zap_buttons(bytes.fromhex("3708011000")), {"minus"})

    def test_zwift_ride_and_click_v2_bitmap(self):
        self.assertEqual(parse_zap_buttons(bytes.fromhex("2308ffffffff0f")), set())
        self.assertEqual(parse_zap_buttons(bytes.fromhex("2308ffdfffff0f")), {"plus"})
        self.assertEqual(parse_zap_buttons(bytes.fromhex("2308fffdffff0f")), {"minus"})
        self.assertEqual(parse_zap_buttons(bytes.fromhex("2308feffffff0f")), {"left"})
        self.assertEqual(parse_zap_buttons(bytes.fromhex("2308f7ffffff0f")), {"down"})
        # a Ride frame with its four analogue entries after the bitmap (nested messages are stepped over)
        ride = "2308feffffff0f12180a04080010000a04080110000a04080210000a0408031000"
        self.assertEqual(parse_zap_buttons(bytes.fromhex(ride)), {"left"})

    def test_zwift_play(self):
        self.assertEqual(parse_zap_buttons(bytes.fromhex("07080010011801200028013001380140004800")), {"a"})
        # paddle at +95 of 100 counts as its shifter; at -54 it does not
        self.assertEqual(parse_zap_buttons(bytes.fromhex("0708001001180120012801300138014 0be014800".replace(" ", ""))), {"plus"})
        self.assertEqual(parse_zap_buttons(bytes.fromhex("070800100118012001280130013801406b4800")), set())
        # the left pad: field 1 = 1, its side button pressed
        self.assertEqual(parse_zap_buttons(bytes.fromhex("07080110011801200128013000380140004800")), {"minus"})

    def test_zwift_frames_that_are_not_buttons(self):
        self.assertIsNone(parse_zap_buttons(b"\x15"))                 # idle
        self.assertIsNone(parse_zap_buttons(bytes.fromhex("191050")))  # battery
        self.assertEqual(zap_battery(bytes.fromhex("191050")), 80)
        self.assertIsNone(zap_battery(bytes.fromhex("3708011001")))
        self.assertIsNone(parse_zap_buttons(b""))


if __name__ == "__main__":
    unittest.main()
