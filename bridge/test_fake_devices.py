"""The bridge's real scan / connect / control code against pretend devices (fake_ble.py): a roller
trainer, a crank power meter and a heart-rate strap together. No hardware needed; takes ~1 minute.

    python -m unittest test_fake_devices
"""
import asyncio
import json
import os
import socket
import tempfile
import unittest

import fake_ble
import veloscape_bridge as vb


class Base(unittest.IsolatedAsyncioTestCase):
    asleep = ""
    drag = None              # the pretend ROLLR's own drag (a, b): real trainer physics (fake_ble.Rig._step_drag)

    async def asyncSetUp(self):
        self.rig = fake_ble.Rig(asleep=self.asleep, quarq_hold=30.0, drag=self.drag, trainer_kg=83.5)
        fake_ble.install(self.rig)
        vb.CONFIG_PATH = os.path.join(tempfile.mkdtemp(), "bridge.json")
        self.bridge = vb.Bridge(47801, False)
        self.sent = []
        self.bridge.send = self.sent.append
        self.tasks = [asyncio.create_task(self.rig.run()), asyncio.create_task(self.bridge.ticker())]

    async def asyncTearDown(self):
        for d in list(self.bridge.devices.values()):
            await d.stop()
        for t in self.tasks:
            t.cancel()
        if self.bridge.sock is not None:
            self.bridge.sock.close()
        await asyncio.sleep(0.05)

    async def connect_all(self):
        await self.bridge.connect("trainer", fake_ble.ROLLR, "KICKR ROLLR 1A2B")
        await self.bridge.connect("power", fake_ble.QUARQ, "Quarq AGP00001")
        await self.bridge.connect("hr", fake_ble.STRAP, "H9Z 00001")
        await self.until(lambda: all(self.state(r) == "connected" for r in ("trainer", "power", "hr")), 6)
        await asyncio.sleep(3.0)   # a few readings from each

    def state(self, role):
        d = self.bridge.devices.get(role)
        return d.state if d else "none"

    async def until(self, cond, seconds, what=""):
        for _ in range(int(seconds / 0.1)):
            if cond():
                return
            await asyncio.sleep(0.1)
        self.fail("timed out waiting for " + (what or "condition"))

    def ops(self, kind):
        return [r for r in self.rig.trace if r.get("op") == kind]


class Kit(Base):
    async def test_scan_lists_the_right_devices(self):
        await self.bridge.scan(2)
        found = {d["name"]: d["roles"] for m in self.sent if m.get("type") == "scan" for d in m["devices"]}
        self.assertEqual(found.get("KICKR ROLLR 1A2B"), ["trainer", "power"])
        self.assertEqual(found.get("Quarq AGP00001"), ["power"])
        self.assertEqual(found.get("H9Z 00001"), ["hr"])          # by name: its advert has no service in it
        self.assertNotIn("SRAM 0000000001", found)

    async def test_ride_with_trainer_power_meter_and_strap(self):
        await self.connect_all()
        self.assertTrue(self.bridge.devices["trainer"].control)
        self.assertEqual([r["op"] for r in self.rig.trace if r["op"] in ("request_control", "start", "refused")],
                         ["request_control", "start"])
        v = self.bridge.values
        # Power and cadence are the power meter's (the trainer sends 0.8 P + 15 and cadence 0).
        self.assertEqual(self.bridge.source["power"], "power")
        self.assertAlmostEqual(v["power"], self.rig.power, delta=25)
        self.assertGreater(v["cadence"], 60)
        self.assertGreater(v["hr"], 50)
        cadences = []
        for _ in range(20):                      # never flickers to the trainer's 0
            cadences.append(self.bridge.values["cadence"])
            await asyncio.sleep(0.1)
        self.assertGreater(min(cadences), 60)
        # Gradient: the second command comes too soon after the first and must still arrive.
        await self.bridge.handle({"cmd": "sim", "grade": 0.05, "crr": 0.004, "cw": 0.2})
        await asyncio.sleep(0.3)
        await self.bridge.handle({"cmd": "sim", "grade": 0.062, "crr": 0.0088, "cw": 0.19})
        await self.until(lambda: abs(self.rig.grade - 0.062) < 1e-6, 2.5, "the newer gradient")
        last = self.ops("sim")[-1]
        self.assertEqual((last["grade"], last["crr"], last["cw"]), (6.2, 0.0088, 0.19))
        await self.bridge.handle({"cmd": "sim", "grade": -0.03})
        await self.until(lambda: abs(self.rig.grade + 0.03) < 1e-6, 2.5, "a downhill gradient")
        # ERG, then back to the road.
        await self.bridge.handle({"cmd": "erg", "watts": 250})
        await self.until(lambda: self.rig.erg == 250, 2, "ERG target")
        await self.bridge.handle({"cmd": "sim", "grade": 0.01})
        await self.until(lambda: self.rig.erg is None and abs(self.rig.grade - 0.01) < 1e-6, 2.5, "back to SIM")
        self.assertEqual(self.ops("refused"), [])

    async def test_power_goes_to_zero_when_you_stop_pedalling(self):
        await self.connect_all()
        self.assertGreater(self.bridge.values["power"], 100)
        self.rig._event("stop")                  # this meter keeps repeating its last reading (30 s)
        await self.until(lambda: self.bridge.values["power"] == 0 and self.bridge.values["cadence"] == 0, 7,
                         "zero power with the cranks still")
        self.rig._event("pedal")
        await self.until(lambda: self.bridge.values["power"] > 100 and self.bridge.values["cadence"] > 60, 4,
                         "power back when pedalling again")

    async def test_power_meter_drops_out_and_comes_back(self):
        await self.connect_all()
        self.rig._event("drop_pm")
        await self.until(lambda: self.state("power") != "connected", 1)
        await self.until(lambda: self.bridge.source.get("power") == "trainer", 3, "falling back to the trainer's power")
        await asyncio.sleep(1.0)
        self.assertGreater(self.bridge.values["power"], 80)
        self.rig._event("wake_pm")
        await self.until(lambda: self.state("power") == "connected", 14, "the power meter reconnecting")
        await self.until(lambda: self.bridge.source.get("power") == "power", 4)
        await asyncio.sleep(2.5)
        self.assertGreater(self.bridge.values["cadence"], 60)

    async def test_trainer_drops_out_and_takes_control_again(self):
        await self.connect_all()
        self.rig._event("drop_trainer")
        await self.until(lambda: self.state("trainer") != "connected", 1)
        self.assertFalse(self.bridge.devices["trainer"].control)
        self.rig._event("wake_trainer")
        await self.until(lambda: self.state("trainer") == "connected" and self.bridge.devices["trainer"].control, 14,
                         "the trainer reconnecting")
        self.assertEqual(len(self.ops("request_control")), 2)
        await self.bridge.handle({"cmd": "sim", "grade": 0.04})
        await self.until(lambda: abs(self.rig.grade - 0.04) < 1e-6, 2.5, "gradient after reconnecting")
        self.assertEqual(self.ops("refused"), [])
        self.assertGreater(self.bridge.values["power"], 80)   # the ride carried on from the power meter

    async def test_a_device_given_the_wrong_job_says_so(self):
        await self.bridge.connect("hr", fake_ble.QUARQ, "Quarq AGP00001")
        await self.until(lambda: any("isn't offering heart rate" in m.get("msg", "") for m in self.sent), 4)
        self.assertNotEqual(self.state("hr"), "connected")


class Deaf(Base):
    async def test_still_hears_the_game_after_talking_to_nobody(self):
        # On Windows the bridge used to stop receiving for good once it had sent a message while the
        # game wasn't listening: readings kept arriving, but scans and gradient commands were lost.
        del self.bridge.send                               # the real socket for this one
        self.bridge.game_addr = ("127.0.0.1", 47893)       # nobody is listening there
        self.bridge.open(47892, asyncio.get_running_loop())
        for _ in range(4):
            self.bridge.send_status()
            await asyncio.sleep(0.25)
        game = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        game.bind(("127.0.0.1", 47894))
        try:
            game.sendto(json.dumps({"cmd": "hello"}).encode(), ("127.0.0.1", 47892))
            await self.until(lambda: self.bridge.game_addr == ("127.0.0.1", 47894), 3, "the bridge to hear the game")
        finally:
            game.close()


class AsleepAtStart(Base):
    asleep = "quarq"

    async def test_power_meter_asleep_at_first_then_woken(self):
        await self.bridge.connect("trainer", fake_ble.ROLLR, "KICKR ROLLR 1A2B")
        await self.bridge.connect("power", fake_ble.QUARQ, "Quarq AGP00001")
        await self.until(lambda: self.state("trainer") == "connected", 4)
        await asyncio.sleep(3.0)
        self.assertNotEqual(self.state("power"), "connected")
        self.assertEqual(self.bridge.source.get("power"), "trainer")   # the trainer's estimate meanwhile
        self.rig._event("wake_pm")                                     # first pedal strokes wake it
        await self.until(lambda: self.state("power") == "connected", 14, "the power meter connecting")
        await self.until(lambda: self.bridge.source.get("power") == "power", 4)


if __name__ == "__main__":
    unittest.main()


class Controller(Base):
    """A Zwift Click beside the usual kit: found in the scan, started with "RideOn", its presses passed on."""

    async def test_scan_offers_the_click_as_a_controller(self):
        await self.bridge.scan(2)
        found = {d["name"]: d["roles"] for m in self.sent if m.get("type") == "scan" for d in m["devices"]}
        self.assertEqual(found.get("Zwift Click"), ["controller"])
        self.assertEqual(self.bridge.zwift_kinds.get(fake_ble.CLICK), 0x09)

    async def test_click_presses_reach_the_game_once_each(self):
        await self.bridge.scan(2)
        await self.bridge.connect("controller", fake_ble.CLICK, "Zwift Click")
        await self.until(lambda: self.state("controller") == "connected", 6)
        await self.until(lambda: self.rig.click_ready, 3, "the RideOn handshake")
        self.assertEqual(self.ops("zap_write")[0]["data"], b"RideOn".hex())
        await asyncio.sleep(0.6)
        self.rig._event("click_plus")
        await asyncio.sleep(1.2)
        self.rig._event("click_minus")
        await asyncio.sleep(1.2)
        buttons = [(m["id"], m["down"]) for m in self.sent if m.get("type") == "button"]
        self.assertEqual(buttons, [("plus", True), ("plus", False), ("minus", True), ("minus", False)])
        self.assertEqual(self.bridge.devices["controller"].battery, 80)
        self.assertEqual(self.bridge.config["devices"]["controller"].get("kind"), 0x09)

    async def test_click_reconnects_and_shakes_hands_again(self):
        await self.bridge.connect("controller", fake_ble.CLICK, "Zwift Click")
        await self.until(lambda: self.rig.click_ready, 6, "the first handshake")
        self.rig.clients[fake_ble.CLICK].drop()
        await self.until(lambda: self.state("controller") != "connected", 3)
        await self.until(lambda: self.state("controller") == "connected" and self.rig.click_ready, 8, "the second handshake")
        self.assertEqual(len(self.ops("zap_write")), 2)

    async def test_a_strap_cannot_be_the_controller(self):
        await self.bridge.connect("controller", fake_ble.STRAP, "H9Z 00001")
        await self.until(lambda: any("not a Zwift controller" in str(m.get("msg", "")) for m in self.sent), 6)


class Drag(Base):
    """Gentle hills on a trainer with a lot of drag of its own (owner, 9 Dec 2026: "Gradient below 5% still does
    nothing"): the pretend ROLLR resists 24 + 1.4 v newtons with its brake off. The bridge learns that from its readings
    and lifts the gradient it sends onto it (veloscape_bridge.HillFill)."""
    drag = (24.0, 1.4)

    async def asyncSetUp(self):
        await super().asyncSetUp()
        self.rig.fixed_gear = True
        self.saved_every, vb.FILL_SAVE_EVERY = vb.FILL_SAVE_EVERY, 0.0

    async def asyncTearDown(self):
        vb.FILL_SAVE_EVERY = self.saved_every
        await super().asyncTearDown()

    async def ride(self, seconds, grade, fill=True):
        """The game's gradient message once a second, as devices.gd send_grade does."""
        for _ in range(int(seconds)):
            await self.bridge.handle({"cmd": "sim", "grade": grade, "crr": 0.0045, "cw": 0.20, "fill": fill,
                                      "mass": 83.5, "road": grade * 2})
            await asyncio.sleep(1.0)

    async def test_the_drag_is_learnt_and_small_hills_lifted_onto_it(self):
        await self.connect_all()
        await self.ride(22, 0.0)
        fill = self.bridge.fill
        self.assertGreaterEqual(fill.readings, 1)
        floor = (24.0 + 1.4 * self.rig.v) * (1.0 + self.rig.est_err)     # in the trainer's own power terms
        self.assertAlmostEqual(fill.floor.force(self.rig.v), floor, delta=2.0)
        sims = self.ops("sim")
        self.assertGreater(sims[-1]["grade"], 1.5)          # flat road (%) sent lifted onto the drag
        self.assertEqual(sims[-1]["crr"], 0.0045)
        flat = self.rig.f_res
        await self.ride(10, 0.01)
        self.assertGreater(self.rig.f_res - flat, 4.0)      # 1% is felt (without the lift: nothing, test below)
        self.bridge.send_status()                            # (the 2 s status timer isn't running in these tests)
        st = [m for m in self.sent if m.get("type") == "status" and "fill" in m]
        self.assertTrue(st and st[-1]["fill"]["ready"] and st[-1]["fill"]["lift"] > 0.015)
        with open(vb.CONFIG_PATH, encoding="utf-8") as f:
            saved = json.load(f)
        self.assertGreater(saved["trainer_drag"][fake_ble.ROLLR]["a"], 20.0)

    async def test_without_the_lift_gentle_hills_do_nothing(self):
        await self.connect_all()
        await self.ride(10, 0.0, fill=False)
        flat = self.rig.f_res
        await self.ride(8, 0.01, fill=False)
        self.assertLess(self.rig.f_res - flat, 1.0)
        self.assertEqual(self.bridge.fill.readings, 0)
        self.assertEqual(self.ops("sim")[-1]["grade"], 1.0)



class ClickV2(Base):
    """A Zwift Click v2: two pods with one name (owner, 20 Dec 2026: "only one connected at a time, so couldnt shift up
    and down")."""

    def buttons(self):
        return [(m["id"], m["down"]) for m in self.sent if m.get("type") == "button"]

    async def both(self):
        await self.bridge.scan(2)
        found = {d["address"]: d["name"] for m in self.sent if m.get("type") == "scan" for d in m["devices"]}
        self.assertEqual(found[fake_ble.POD_R], "Zwift Click (right pod)")
        self.assertEqual(found[fake_ble.POD_L], "Zwift Click (left pod)")
        await self.bridge.connect("controller", fake_ble.POD_R, found[fake_ble.POD_R])
        await self.bridge.connect("controller2", fake_ble.POD_L, found[fake_ble.POD_L])
        await self.until(lambda: self.state("controller") == "connected" and self.state("controller2") == "connected",
                         8, "both pods")
        await self.until(lambda: len(self.rig.pod_ready) == 2, 3, "both handshakes")
        await asyncio.sleep(0.6)

    async def test_both_pods_connect_one_after_the_other_and_stay(self):
        await self.both()
        self.assertEqual(self.rig.connecting_max, 1)
        for addr in (fake_ble.POD_R, fake_ble.POD_L):
            first = [r["data"] for r in self.ops("pod_write") if r["device"] == addr][:3]
            self.assertEqual(first, [(b"RideOn" + bytes([2, 3])).hex(), "000800", "000810"])
        await asyncio.sleep(2.0)
        self.assertEqual((self.state("controller"), self.state("controller2")), ("connected", "connected"))

    async def test_a_press_that_both_pods_report_is_one_press(self):
        await self.both()
        self.rig._event("pod_plus")
        await asyncio.sleep(1.2)
        self.rig._event("pod_minus")
        await asyncio.sleep(1.2)
        self.rig._event("pod_y")
        await asyncio.sleep(1.2)
        self.assertEqual(self.buttons(), [("plus", True), ("plus", False), ("minus", True), ("minus", False),
                                          ("y", True), ("y", False)])

    async def test_a_sleeping_pod_never_takes_the_other_pods_place(self):
        self.rig.asleep.add(fake_ble.POD_L)
        await self.bridge.connect("controller", fake_ble.POD_R, "Zwift Click")
        await self.bridge.connect("controller2", fake_ble.POD_L, "Zwift Click")
        await self.until(lambda: self.state("controller") == "connected", 8)
        await asyncio.sleep(6.0)
        self.assertEqual(self.bridge.devices["controller2"].address, fake_ble.POD_L)
        self.assertEqual(self.state("controller"), "connected")
        self.rig.asleep.discard(fake_ble.POD_L)
        await self.until(lambda: self.state("controller2") == "connected", 12, "the left pod once it wakes")

    async def test_locked_left_pod_y_shifts_down(self):
        self.rig.left_locked = True
        await self.both()
        self.assertTrue(self.bridge.devices["controller2"].locked)
        self.assertTrue(any("locked" in str(m.get("msg", "")) for m in self.sent if m.get("type") == "log"))
        self.assertTrue(self.bridge.devices["controller2"].info().get("locked"))
        self.rig._event("pod_plus")
        await asyncio.sleep(1.2)
        self.rig._event("pod_y")
        await asyncio.sleep(1.2)
        self.assertEqual(self.buttons(), [("plus", True), ("plus", False), ("minus", True), ("minus", False)])

    async def test_right_pod_alone_y_shifts_down_and_a_lost_pod_lets_go(self):
        await self.bridge.scan(2)
        await self.bridge.connect("controller", fake_ble.POD_R, "Zwift Click (right pod)")
        await self.until(lambda: self.state("controller") == "connected" and self.rig.pod_ready, 8)
        await asyncio.sleep(0.6)
        self.rig.pod_held["y"] = self.rig.now() + 30.0
        await self.until(lambda: self.buttons() == [("minus", True)], 3, "Y as minus")
        self.rig.clients[fake_ble.POD_R].drop()
        await self.until(lambda: self.buttons() == [("minus", True), ("minus", False)], 3, "the button let go")

    async def test_a_scan_without_the_type_byte_still_shakes_hands_as_a_v2(self):
        saved = fake_ble.MANUFACTURER.pop(fake_ble.POD_R)
        try:
            await self.bridge.scan(2)
            self.assertEqual(self.bridge.zwift_kinds.get(fake_ble.POD_R), -1)
            await self.bridge.connect("controller", fake_ble.POD_R, "Zwift Click")
            await self.until(lambda: fake_ble.POD_R in self.rig.pod_ready, 8)
            await asyncio.sleep(0.5)
            self.assertEqual([r["data"] for r in self.ops("pod_write")][:3],
                             [(b"RideOn" + bytes([2, 3])).hex(), "000800", "000810"])
        finally:
            fake_ble.MANUFACTURER[fake_ble.POD_R] = saved


if __name__ == "__main__":
    unittest.main()
