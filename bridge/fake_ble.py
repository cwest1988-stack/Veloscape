#!/usr/bin/env python3
"""Pretend Bluetooth devices, for testing the bridge and the game without any hardware.

Stands in for the `bleak` library with made-up devices that behave like the owner's kit, so the
bridge's real scan / connect / control code runs against them:

* "KICKR ROLLR 1A2B": an FTMS roller trainer. Takes control, gradient (SIM) and target power (ERG)
  commands and refuses them until control has been requested. Sends its own rough power estimate
  (deliberately different from the power meter's) and a cadence of 0, like a roller with no cadence
  sensor.
* "Quarq AGP00001": a crank power meter (Cycling Power with crank revolutions). When the rider stops
  pedalling it repeats its last reading for a few seconds, as Quarqs can.
* "H9Z 00001": a heart-rate strap whose advert has no service in it (recognised by name).
* "SRAM 0000000001": not a fitness sensor; must never be listed.

    python fake_ble.py [--port 47800 --game-port 47801]
        --script "0:pedal,40:stop,52:pedal,70:drop_pm,85:wake_pm"
        --asleep quarq,strap         devices that can't be found until a wake_* event
        --from-ride-start            script times count from the first gradient / ERG command
        --stopped                    the rider isn't pedalling at the start (until a pedal event)
        --trace <file>               every command the trainer was sent, one JSON object per line
        --config <file>              where the bridge saves its devices (never the real one); its log
                                     (fake_bridge.log) and trainer traces (fake_trainer_traces/) go beside it
        --drag 24,1.4                the ROLLR has drag of its own (newtons: 24 + 1.4 x wheel speed in m/s) and real
                                     physics: a brake that can only add to it, lagging ~1.2 s, a rider who keeps a gear
                                     (changing it to stay near --pref-w watts) and so pedals harder when it is harder
        --trainer-kg 75              the mass the pretend ROLLR's own gradient model uses (with --drag)

Script events (seconds from start): click_plus / click_minus (a press of the pretend Zwift Click),
pedal, stop, drop_pm / wake_pm, drop_hr / wake_hr,
drop_trainer / wake_trainer. The rider's power follows the gradient the trainer was last sent
(190 W on the flat, more uphill) or the ERG target; with --drag it is whatever the trainer's resistance
takes at the rider's gear (see Rig._step_drag).
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import random
import struct
import sys
import tempfile
import time
import types

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import veloscape_bridge as vb  # noqa: E402

ROLLR = "F0:0D:00:00:00:01"
QUARQ = "F0:0D:00:00:00:02"
STRAP = "F0:0D:00:00:00:03"
OTHER = "F0:0D:00:00:00:04"
CLICK = "F0:0D:00:00:00:05"     # a pretend Zwift Click (two buttons, + and -)
POD_R = "F0:0D:00:00:00:06"     # a pretend Zwift Click v2: the right pod (+, A, B, Y, Z) ...
POD_L = "F0:0D:00:00:00:07"     # ... and the left pod (-, arrows); both advertise as "Zwift Click"
SHORT = {"rollr": ROLLR, "trainer": ROLLR, "quarq": QUARQ, "pm": QUARQ, "strap": STRAP, "hr": STRAP, "click": CLICK}

# address -> (name, rssi, advertised services, {service: [characteristics]})
DEVICES = {
    ROLLR: ("KICKR ROLLR 1A2B", -48, [vb.FTMS_SERVICE, vb.CPS_SERVICE],
            {vb.FTMS_SERVICE: [vb.FTMS_INDOOR_BIKE_DATA, vb.FTMS_CONTROL_POINT, vb.FTMS_STATUS],
             vb.CPS_SERVICE: [vb.CPS_MEASUREMENT]}),
    QUARQ: ("Quarq AGP00001", -61, [vb.CPS_SERVICE], {vb.CPS_SERVICE: [vb.CPS_MEASUREMENT]}),
    STRAP: ("H9Z 00001", -66, [], {vb.HRS_SERVICE: [vb.HRS_MEASUREMENT]}),
    OTHER: ("SRAM 0000000001", -70, [], {vb.uuid16(0x180F): [vb.uuid16(0x2A19)]}),
    CLICK: ("Zwift Click", -58, [vb.ZAP_SERVICES[0]],
            {vb.ZAP_SERVICES[0]: [vb.ZAP_ASYNC, vb.ZAP_SYNC_RX, vb.ZAP_SYNC_TX]}),
    POD_R: ("Zwift Click", -57, [vb.ZAP_SERVICES[1]],
            {vb.ZAP_SERVICES[1]: [vb.ZAP_ASYNC, vb.ZAP_SYNC_RX, vb.ZAP_SYNC_TX]}),
    POD_L: ("Zwift Click", -59, [vb.ZAP_SERVICES[1]],
            {vb.ZAP_SERVICES[1]: [vb.ZAP_ASYNC, vb.ZAP_SYNC_RX, vb.ZAP_SYNC_TX]}),
}
# what each device puts in its advertisement besides its name and services: {company id: payload}
MANUFACTURER = {CLICK: {vb.ZWIFT_COMPANY: bytes([0x09, 0x00, 0x05])},
                POD_R: {vb.ZWIFT_COMPANY: bytes([0x0A, 0x00, 0x06])},
                POD_L: {vb.ZWIFT_COMPANY: bytes([0x0B, 0x00, 0x07])}}
POD_BITS = {"plus": 0x1000, "y": 0x0040, "minus": 0x0100}     # (docs/zwift_controllers.md 7.3)

RIG: "Rig | None" = None


def parse_script(text: str):
    out = []
    for part in text.split(","):
        part = part.strip()
        if part:
            t, what = part.split(":")
            out.append((float(t), what.strip()))
    return sorted(out)


class Rig:
    """The pretend rider and what every device is doing."""

    def __init__(self, script: str = "", asleep: str = "", trace_path: str = "", quarq_hold: float = 6.0,
                 from_ride_start: bool = False, drag=None, trainer_kg: float = 75.0, pref_w: float = 230.0):
        self.t0 = time.monotonic()
        self.script_t0 = None if from_ride_start else self.t0   # None = the script hasn't started yet
        self.events = parse_script(script)
        self.asleep = {SHORT[a.strip()] for a in asleep.split(",") if a.strip()}
        self.clients: dict[str, FakeClient] = {}
        self.trace_path = trace_path
        self.trace: list[dict] = []
        self.quarq_hold = quarq_hold
        self.pedalling = True
        self.control = False
        self.grade = 0.0          # the gradient the trainer was last told (fraction)
        self.erg = None           # or the target power
        self.power = 0.0          # true power at the crank
        self.cadence = 0.0
        self.hr = 72.0
        self.last_pedal_power = 0.0
        self.stopped_at = None
        self.revs = 0
        self.rev_t = 0            # crank event time, 1/1024 s
        self._phase = 0.0
        self.click_ready = False  # the Click has been sent "RideOn"
        self.click_held: dict = {}   # button -> when it is let go (rig time)
        self.pod_ready: set = set()  # the Click v2 pods that have been sent "RideOn"
        self.pod_held: dict = {}     # button -> when it is let go
        self.left_locked = False     # the left pod wants Zwift's unlock: it sends FF 03 and its "-" is dead
        self.connecting = 0          # connections under way now, and the most there were at once
        self.connecting_max = 0
        # --drag: a trainer with drag of its own (see _step_drag)
        self.drag = tuple(drag) if drag else None    # (a, b): its resistance with the brake off = a + b v newtons
        self.trainer_kg = trainer_kg                  # the mass its own gradient model uses
        self.est_err = -0.04                          # its own power reads 4% under the crank's (what it controls by)
        self.lag = 1.2                                # s for its brake to follow a new command
        self.sim_cmd = (0.0, 0.004, 0.51)             # (grade, crr, cw) last sent
        self.pref_w = pref_w                          # the rider changes gear to stay near this
        self.v_gear = 8.0                             # m/s the wheel turns at in the rider's gear and cadence
        self.v = 0.0                                  # wheel speed now, m/s
        self.brake = 0.0                              # N the brake adds
        self.f_res = 0.0                              # N resistance at the wheel now
        self.shift_t = 0.0
        self.fixed_gear = False                       # tests: the rider never changes gear
        if trace_path:
            open(trace_path, "w").close()

    def now(self) -> float:
        return time.monotonic() - self.t0

    def note(self, **kw):
        row = {"t": round(self.now(), 2), **kw}
        self.trace.append(row)
        if self.trace_path:
            with open(self.trace_path, "a", encoding="utf-8") as f:
                f.write(json.dumps(row) + "\n")

    # -- script ---------------------------------------------------------------
    def _event(self, what: str):
        self.note(op="script", what=what)
        if what == "pedal":
            self.pedalling, self.stopped_at = True, None
        elif what == "stop":
            self.pedalling, self.stopped_at = False, self.now()
        elif what in ("pod_plus", "pod_minus", "pod_y"):
            self.pod_held[what[4:]] = self.now() + 0.4
        elif what in ("click_plus", "click_minus"):
            self.click_held[what[6:]] = self.now() + 0.4      # held for 0.4 s
        elif what.startswith("drop_") or what.startswith("wake_"):
            addr = SHORT[{"pm": "pm", "hr": "hr", "trainer": "trainer"}[what[5:]]]
            if what.startswith("drop_"):
                self.asleep.add(addr)
                c = self.clients.get(addr)
                if c is not None:
                    c.drop()
            else:
                self.asleep.discard(addr)

    # -- the rider ------------------------------------------------------------
    def _step_drag(self, dt: float):
        """The trainer as physics: resistance = its own drag (a + b v) + a brake that can only add to it, aiming at the
        force its own model gives for the command (trainer_kg g (crr + grade) + cw v^2, or ERG watts / v) in its own
        power estimate, ~lag s behind. The rider keeps his gear (so a steeper road takes more watts at the same speed),
        changing down when it takes over 125% of pref_w and up under 75%, every 10 s at most."""
        a0, b0 = self.drag
        m_eff = 20.0                                  # wheel, roller and flywheel as a mass at the tyre, kg
        f0 = a0 + b0 * self.v
        g, crr, cw = self.sim_cmd
        if self.erg is not None:
            aim = float(self.erg) / max(self.v, 1.0)
        else:
            aim = self.trainer_kg * 9.81 * (crr + g) + cw * self.v * self.v
        self.brake += (max(0.0, aim / (1.0 + self.est_err) - f0) - self.brake) * min(1.0, dt / self.lag)
        self.f_res = f0 + self.brake
        if self.pedalling:
            self.shift_t += dt
            if self.shift_t >= 10.0 and not self.fixed_gear:
                if self.power > 1.25 * self.pref_w:
                    self.v_gear, self.shift_t = max(4.0, self.v_gear * 0.9), 0.0
                elif self.power < 0.75 * self.pref_w:
                    self.v_gear, self.shift_t = min(12.0, self.v_gear * 1.1), 0.0
            acc = (self.v_gear - self.v) / 1.5
            self.v = max(0.0, self.v + acc * dt)
            self.power = max(0.0, (self.f_res + m_eff * acc) * self.v) * (1.0 + random.uniform(-0.02, 0.02))
            self.cadence = 86.0
            self.last_pedal_power = self.power
        else:
            self.v = max(0.0, self.v - self.f_res / m_eff * dt)
            self.power = 0.0
            self.cadence = 0.0

    def _step(self, dt: float):
        if self.drag is not None:
            self._step_drag(dt)
        elif self.pedalling:
            target = float(self.erg) if self.erg is not None else 190.0 + 2400.0 * self.grade
            target = max(90.0, min(420.0, target)) * (1.0 + random.uniform(-0.04, 0.04))
            self.power += (target - self.power) * min(1.0, dt / 2.0)
            self.cadence = max(60.0, 88.0 - 250.0 * max(0.0, self.grade))
            self.last_pedal_power = self.power
        else:
            self.power = 0.0
            self.cadence = 0.0
        self._phase += self.cadence / 60.0 * dt
        while self._phase >= 1.0:
            self._phase -= 1.0
            self.revs = (self.revs + 1) & 0xFFFF
            back = self._phase * 60.0 / max(self.cadence, 1.0)   # how long ago the crank passed the sensor
            self.rev_t = int((self.now() - back) * 1024) & 0xFFFF
        self.hr += ((68.0 + 0.42 * self.power) - self.hr) * min(1.0, dt / 25.0)

    def _quarq_packet(self) -> bytes:
        p = self.power
        if not self.pedalling and self.stopped_at is not None and self.now() - self.stopped_at < self.quarq_hold:
            p = self.last_pedal_power   # the quirk: repeats the last reading with the cranks still
        # flags: pedal power balance + crank revolution data
        return struct.pack("<HhBHH", 0x0021, int(round(p)), 100, self.revs, self.rev_t)

    def _rollr_power(self) -> float:
        if self.drag is not None:     # what its brake control goes by: its own estimate of the force it is giving
            return self.f_res * self.v * (1.0 + self.est_err) * (1.0 + random.uniform(-0.015, 0.015))
        return 0.8 * self.power + 15.0 if self.pedalling else 0.0   # its own estimate, not the meter's

    def _rollr_packet(self) -> bytes:
        rough = self._rollr_power()
        if self.drag is not None:
            speed = self.v * 3.6
        else:
            speed = 8.0 + 0.09 * self.power if self.pedalling else 0.0
        # flags: instantaneous cadence + power (speed is there because bit 0 is clear); cadence always 0
        return struct.pack("<HHHh", 0x0044, int(speed * 100), 0, int(round(rough)))

    def _strap_packet(self) -> bytes:
        return bytes([0x16, int(round(self.hr)) & 0xFF, 0x20, 0x03])   # contact + one RR interval

    async def run(self):
        last = self.now()
        tick = 0
        while True:
            await asyncio.sleep(0.25)
            t = self.now()
            while self.events and self.script_t0 is not None and self.events[0][0] <= time.monotonic() - self.script_t0:
                self._event(self.events.pop(0)[1])
            self._step(t - last)
            last = t
            tick += 1
            c = self.clients.get(ROLLR)
            if c is not None and tick % 2 == 0:
                c.push(vb.FTMS_INDOOR_BIKE_DATA, self._rollr_packet())
                c.push(vb.CPS_MEASUREMENT, struct.pack("<Hh", 0, int(round(
                    self._rollr_power() if self.drag is not None else 0.8 * self.power))))
            c = self.clients.get(CLICK)
            if c is not None and self.click_ready:
                # its state several times a second (0 = pressed), and an idle frame every second
                self.click_held = {b: t1 for b, t1 in self.click_held.items() if t1 > t}
                c.push(vb.ZAP_ASYNC, bytes([0x37, 0x08, 0 if "plus" in self.click_held else 1,
                                            0x10, 0 if "minus" in self.click_held else 1]))
                if tick % 4 == 0:
                    c.push(vb.ZAP_ASYNC, b"\x15")
                if tick % 40 == 1:
                    c.push(vb.ZAP_ASYNC, bytes([0x19, 0x10, 80]))    # battery 80 %
            # Click v2: a press on the right pod comes from both pods, one on the left pod from it alone
            self.pod_held = {b: t1 for b, t1 in self.pod_held.items() if t1 > t}
            for addr in (POD_R, POD_L):
                c = self.clients.get(addr)
                if c is None or addr not in self.pod_ready:
                    continue
                bits = 0xFFFFFFFF
                for b in self.pod_held:
                    if b != "minus" or (addr == POD_L and not self.left_locked):
                        bits &= ~POD_BITS[b]
                out = bytearray([0x23, 0x08])
                while True:
                    out.append((bits & 0x7F) | (0x80 if bits > 0x7F else 0))
                    bits >>= 7
                    if not bits:
                        break
                c.push(vb.ZAP_ASYNC, bytes(out))
            if tick % 4 == 0:
                c = self.clients.get(QUARQ)
                if c is not None:
                    c.push(vb.CPS_MEASUREMENT, self._quarq_packet())
                c = self.clients.get(STRAP)
                if c is not None:
                    c.push(vb.HRS_MEASUREMENT, self._strap_packet())

    # -- the trainer's control point ------------------------------------------
    def control_point(self, client: "FakeClient", data: bytes):
        op = data[0]
        result = 0x01   # success
        if op in (0x11, 0x05) and self.script_t0 is None:
            self.script_t0 = time.monotonic()
            self.note(op="ride_start")
        if op == 0x00:
            self.control = True
            self.note(op="request_control")
        elif op == 0x07:
            self.note(op="start")
        elif not self.control:
            result = 0x05   # control not permitted
            self.note(op="refused", code=op)
        elif op == 0x11:
            wind, grade, crr, cw = struct.unpack_from("<hhBB", data, 1)
            self.grade, self.erg = grade / 10000.0, None
            self.sim_cmd = (grade / 10000.0, crr / 10000.0, cw / 100.0)
            self.note(op="sim", grade=round(grade / 100.0, 2), crr=crr / 10000.0, cw=cw / 100.0, wind=wind / 1000.0)
        elif op == 0x05:
            self.erg = struct.unpack_from("<h", data, 1)[0]
            self.note(op="erg", watts=self.erg)
        else:
            result = 0x02   # not supported
            self.note(op="unsupported", code=op)
        client.push(vb.FTMS_CONTROL_POINT, bytes([0x80, op, result]))


class FakeClient:
    """The parts of bleak.BleakClient the bridge uses."""

    def __init__(self, address_or_ble_device, disconnected_callback=None, services=None, *, timeout=10.0, **_kw):
        self.address = address_or_ble_device if isinstance(address_or_ble_device, str) else address_or_ble_device.address
        self._on_disconnect = disconnected_callback
        self._notify: dict[str, object] = {}
        self.is_connected = False

    @property
    def services(self):
        table = DEVICES[self.address][3]
        return [types.SimpleNamespace(uuid=s, characteristics=[types.SimpleNamespace(uuid=c) for c in chars])
                for s, chars in table.items()]

    def _chars(self):
        return {c for chars in DEVICES[self.address][3].values() for c in chars}

    async def connect(self, **_kw):
        RIG.connecting += 1
        RIG.connecting_max = max(RIG.connecting_max, RIG.connecting)
        try:
            await asyncio.sleep(0.4)
        finally:
            RIG.connecting -= 1
        if self.address not in DEVICES or self.address in RIG.asleep:
            await asyncio.sleep(1.5)   # the real library scans for it first, then gives up
            raise RuntimeError(f"Device with address {self.address} was not found.")
        if self.address == CLICK:
            RIG.click_ready = False    # the handshake has to be done again on every connection
        RIG.pod_ready.discard(self.address)
        if self.address == ROLLR:
            RIG.control = False        # control has to be asked for again on every connection
        RIG.clients[self.address] = self
        self.is_connected = True
        RIG.note(op="connected", device=DEVICES[self.address][0])

    async def disconnect(self):
        if self.is_connected:
            self.is_connected = False
            if RIG.clients.get(self.address) is self:
                del RIG.clients[self.address]
            RIG.note(op="disconnected", device=DEVICES[self.address][0])

    def drop(self):
        """The device went away by itself (asleep, out of range, flat battery)."""
        self.is_connected = False
        RIG.clients.pop(self.address, None)
        RIG.note(op="dropped", device=DEVICES[self.address][0])
        if self._on_disconnect is not None:
            self._on_disconnect(self)

    async def start_notify(self, char_specifier, callback, **_kw):
        uuid = str(char_specifier).lower()
        if uuid not in self._chars():
            raise RuntimeError(f"Characteristic {uuid} was not found!")
        self._notify[uuid] = callback

    async def write_gatt_char(self, char_specifier, data, response=None):
        if not self.is_connected:
            raise RuntimeError("Not connected")
        if str(char_specifier).lower() == vb.FTMS_CONTROL_POINT and self.address == ROLLR:
            await asyncio.sleep(0.03)
            RIG.control_point(self, bytes(data))
        if str(char_specifier).lower() == vb.ZAP_SYNC_RX and self.address in (POD_R, POD_L):
            RIG.note(op="pod_write", device=self.address, data=bytes(data).hex())
            if bytes(data[:6]) == vb.RIDE_ON:
                RIG.pod_ready.add(self.address)
                if self.address == POD_L and RIG.left_locked:
                    self.push(vb.ZAP_ASYNC, bytes([0xFF, 0x03, 0x00, 0x0A, 0x02, 0x01, 0x02]))
                else:
                    self.push(vb.ZAP_SYNC_TX, vb.RIDE_ON + b"\x02\x03")
        if str(char_specifier).lower() == vb.ZAP_SYNC_RX and self.address == CLICK:
            RIG.note(op="zap_write", data=bytes(data).hex())
            if bytes(data[:6]) == vb.RIDE_ON:
                RIG.click_ready = True
                self.push(vb.ZAP_SYNC_TX, vb.RIDE_ON + b"\x01\x03")
                self.push(vb.ZAP_ASYNC, bytes([0x19, 0x10, 80]))     # its battery, once at the start

    def push(self, uuid: str, data: bytes):
        cb = self._notify.get(uuid)
        if cb is not None and self.is_connected:
            cb(None, bytearray(data))


class FakeScanner:
    @staticmethod
    async def discover(timeout=5.0, *, return_adv=False, **_kw):
        await asyncio.sleep(min(timeout, 1.0))
        out = {}
        for addr, (name, rssi, uuids, _table) in DEVICES.items():
            if addr in RIG.asleep or addr in RIG.clients:
                continue   # asleep, or connected (a connected device stops advertising)
            dev = types.SimpleNamespace(address=addr, name=name)
            adv = types.SimpleNamespace(local_name=name, service_uuids=list(uuids), rssi=rssi,
                                        manufacturer_data=dict(MANUFACTURER.get(addr, {})))
            out[addr] = (dev, adv)
        return out if return_adv else [d for d, _a in out.values()]


def install(rig: Rig):
    """Put the fake devices in place of the real Bluetooth library."""
    global RIG
    RIG = rig
    m = types.ModuleType("bleak")
    m.BleakClient = FakeClient
    m.BleakScanner = FakeScanner
    sys.modules["bleak"] = m


async def _main(args):
    drag = [float(x) for x in args.drag.split(",")] if args.drag else None
    rig = Rig(args.script, args.asleep, args.trace, args.quarq_hold, args.from_ride_start, drag, args.trainer_kg)
    rig.pedalling = not args.stopped
    install(rig)
    vb.CONFIG_PATH = args.config
    ns = argparse.Namespace(port=args.port, game_port=args.game_port, simulate=False)
    await asyncio.gather(vb.main_async(ns), rig.run())


def main():
    tmp = tempfile.gettempdir()
    ap = argparse.ArgumentParser(description="Veloscape bridge with pretend Bluetooth devices")
    ap.add_argument("--port", type=int, default=47800)
    ap.add_argument("--game-port", type=int, default=47801)
    ap.add_argument("--script", default="")
    ap.add_argument("--asleep", default="")
    ap.add_argument("--trace", default="")
    ap.add_argument("--quarq-hold", type=float, default=6.0)
    ap.add_argument("--from-ride-start", action="store_true")
    ap.add_argument("--stopped", action="store_true")
    ap.add_argument("--config", default=os.path.join(tmp, "veloscape_fake_bridge.json"))
    ap.add_argument("--drag", default="", help="the ROLLR's own drag 'a,b' (N = a + b x m/s): real trainer physics")
    ap.add_argument("--trainer-kg", type=float, default=75.0)
    args = ap.parse_args()
    base = os.path.dirname(os.path.abspath(args.config))   # its log and trainer traces beside it, never the owner's
    vb.LOG_PATH = os.path.join(base, "fake_bridge.log")
    vb.TRACE_DIR = os.path.join(base, "fake_trainer_traces")
    vb.log("FAKE DEVICES: no real Bluetooth is used")
    try:
        asyncio.run(_main(args))
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
