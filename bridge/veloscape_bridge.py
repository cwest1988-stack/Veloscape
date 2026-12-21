#!/usr/bin/env python3
"""Veloscape Bluetooth bridge.

Connects to Bluetooth LE fitness devices with `bleak` and relays data to the
game over localhost UDP (JSON). Supports:

* Smart trainers using FTMS (Fitness Machine Service 0x1826): power, cadence,
  speed, and control - SIM mode (gradient) and ERG mode (target watts).
* Power meters / trainers exposing Cycling Power (0x1818).
* Heart-rate straps (0x180D).

    python veloscape_bridge.py              # normal
    python veloscape_bridge.py --simulate   # fake devices, for testing without hardware

Protocol (UDP, JSON one object per datagram)
  game -> bridge : {"cmd": "hello"|"scan"|"connect"|"disconnect"|"sim"|"erg"|"forget"|"ping", ...}
  bridge -> game : {"type": "data"|"status"|"scan"|"log", ...}
"""
from __future__ import annotations

import argparse
import asyncio
import json
import math
import os
import random
import socket
import struct
import sys
import threading
import time

VERSION = 1


def uuid16(x: int) -> str:
    return f"0000{x:04x}-0000-1000-8000-00805f9b34fb"


FTMS_SERVICE = uuid16(0x1826)
FTMS_INDOOR_BIKE_DATA = uuid16(0x2AD2)
FTMS_CONTROL_POINT = uuid16(0x2AD9)
FTMS_STATUS = uuid16(0x2ADA)
CPS_SERVICE = uuid16(0x1818)
CPS_MEASUREMENT = uuid16(0x2A63)
HRS_SERVICE = uuid16(0x180D)
HRS_MEASUREMENT = uuid16(0x2A37)

# Zwift's handlebar controllers (owner, 18 Nov 2026: "adding zwift clickr etc"): Click, Click v2, Play
# and Ride all speak one protocol ("ZAP") over three characteristics. Nothing here is Zwift's code: it
# follows the published reverse-engineering (makinolo.com's Play / Ride posts, ajchellew/zwiftplay,
# qdomyos-zwift, zwiftboard, click2keyboard); the facts and their sources are listed in
# docs/zwift_controllers.md. Not yet tried on a real controller.
ZWIFT_COMPANY = 0x094A                                   # Bluetooth company id in their advertisements
ZAP_SERVICES = ("00000001-19ca-4651-86e5-fa29dcdd09d1", uuid16(0xFC82))
ZAP_ASYNC = "00000002-19ca-4651-86e5-fa29dcdd09d1"       # notify: button frames, idle, battery
ZAP_SYNC_RX = "00000003-19ca-4651-86e5-fa29dcdd09d1"     # write: everything sent to the controller
ZAP_SYNC_TX = "00000004-19ca-4651-86e5-fa29dcdd09d1"     # indicate: its answers
RIDE_ON = b"RideOn"                                      # written to start a plain (unencrypted) session
# first byte of the advertisement's payload -> what it is. 0x01 is the Zwift Hub trainer and 0x07 the
# right half of a Ride (its buttons come through the left half): neither is connected as a controller.
ZWIFT_KINDS = {0x09: "Click", 0x0A: "Click v2, right pod", 0x0B: "Click v2, left pod", 0x02: "Play, right",
               0x03: "Play, left", 0x08: "Ride", 0x0E: "Play"}
ZWIFT_NAMES = ("zwift click", "zwift play", "zwift ride", "zwift sf2")
CONTROLLER_ROLES = ("controller", "controller2")         # two: a Click v2 or a Play is two devices

TRAINER_NAME_HINTS = ("kickr", "tacx", "neo", "flux", "elite", "direto", "suito", "saris", "h3", "wahoo", "zwift hub",
                      "jetblack", "magene", "thinkrider", "van rysel", "d100", "wattbike", "stages", "keiser")

# Some devices leave the service out of their advert, so they are also recognised by name.
POWER_NAME_HINTS = ("quarq", "assioma", "powrlink", "stages", "4iiii", "rally", "vector", "power2max", "p2m",
                    "rotor", "srm", "powertap", "infocrank", "xcadey", "sigeyi")
HR_NAME_HINTS = ("hrm", "tickr", "polar", "h9z", "h808", "hw9", "coospo", "heart", "trackr", "rhythm", "whoop",
                 "fitbit", "pixel watch")

CONFIG_PATH = os.path.join(os.path.expanduser("~"), ".veloscape", "bridge.json")


LOG_PATH = os.path.join(os.path.expanduser("~"), ".veloscape", "bridge.log")


def log(msg: str):
    """Print, and keep a copy in ~/.veloscape/bridge.log: the game starts the bridge without a
    console, so this file is the only place its story can be read afterwards."""
    line = f"{time.strftime('%H:%M:%S')} {msg}"
    print(line, flush=True)
    if "unittest" in sys.modules:
        return            # the tests' pretend devices don't belong in the owner's log
    try:
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write(line + "\n")
    except OSError:
        pass


TRACE_DIR = os.path.join(os.path.expanduser("~"), ".veloscape", "trainer_traces")
TRACE_KEEP = 20


class TrainerTrace:
    """One CSV per ride session, a row a second while a controllable trainer is connected (owner, 8 Dec 2026: first ride on
    the KICKR ROLLR, "the resistance didnt seem gradual ... nothing then really hard once at 5%"): what the game asked for,
    what was last written to the trainer, and what the trainer and power meter reported back. ~/.veloscape/trainer_traces/
    trainer_<date>_<time>.csv, newest TRACE_KEEP kept. Made only once there is something to write."""
    COLS = ["time", "mode", "road_grade_pct", "game_grade_pct", "sent_grade_pct", "crr", "cw", "erg_w", "trainer_speed_kmh",
            "trainer_power_w", "pm_power_w", "cadence_rpm", "control", "lift_pct", "floor_n", "fill"]

    def __init__(self):
        self.path = None

    def row(self, vals: list):
        if "unittest" in sys.modules:
            return
        try:
            if self.path is None:
                os.makedirs(TRACE_DIR, exist_ok=True)
                old = sorted(f for f in os.listdir(TRACE_DIR) if f.startswith("trainer_") and f.endswith(".csv"))
                for f in old[:max(0, len(old) - (TRACE_KEEP - 1))]:
                    os.remove(os.path.join(TRACE_DIR, f))
                self.path = os.path.join(TRACE_DIR, time.strftime("trainer_%Y-%m-%d_%H-%M-%S.csv"))
                with open(self.path, "w", encoding="utf-8") as f:
                    f.write(",".join(self.COLS) + "\n")
                log(f"trainer trace: {self.path}")
            with open(self.path, "a", encoding="utf-8") as f:
                f.write(",".join(str(v) for v in vals) + "\n")
        except OSError:
            pass


def _start_log():
    try:
        os.makedirs(os.path.dirname(LOG_PATH), exist_ok=True)
        if os.path.exists(LOG_PATH) and os.path.getsize(LOG_PATH) > 1_000_000:
            os.replace(LOG_PATH, LOG_PATH + ".old")
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write(f"\n===== bridge started {time.strftime('%Y-%m-%d %H:%M:%S')} =====\n")
    except OSError:
        pass


# ---------------------------------------------------------------------------
# Parsers (pure functions, unit-testable)
# ---------------------------------------------------------------------------
def parse_indoor_bike_data(data: bytes) -> dict:
    """FTMS Indoor Bike Data (0x2AD2)."""
    flags = struct.unpack_from("<H", data, 0)[0]
    o = 2
    out = {}
    if not flags & 0x0001:  # 'More Data' bit clear => instantaneous speed present
        out["speed"] = struct.unpack_from("<H", data, o)[0] / 100.0  # km/h
        o += 2
    if flags & 0x0002:
        o += 2  # average speed
    if flags & 0x0004:
        out["cadence"] = struct.unpack_from("<H", data, o)[0] / 2.0
        o += 2
    if flags & 0x0008:
        o += 2  # average cadence
    if flags & 0x0010:
        o += 3  # total distance
    if flags & 0x0020:
        o += 2  # resistance level
    if flags & 0x0040:
        out["power"] = struct.unpack_from("<h", data, o)[0]
        o += 2
    if flags & 0x0080:
        o += 2  # average power
    if flags & 0x0100:
        o += 5  # expended energy
    if flags & 0x0200:
        out["hr"] = data[o]
        o += 1
    return out


class CrankCadence:
    """Cadence from cumulative crank revolutions + event time (1/1024 s)."""

    def __init__(self):
        self.last = None
        self.cadence = 0.0
        self.last_change = 0.0
        self.moved = False

    def stalled(self, after: float = 4.0) -> bool:
        """True when the crank has turned before and hasn't for `after` seconds."""
        return self.moved and time.monotonic() - self.last_change > after

    def update(self, revs: int, t1024: int) -> float:
        now = time.monotonic()
        if self.last is not None:
            dr = (revs - self.last[0]) & 0xFFFF
            dt = ((t1024 - self.last[1]) & 0xFFFF) / 1024.0
            if dr > 0 and dt > 0:
                c = 60.0 * dr / dt
                if c < 250:
                    self.cadence = c
                    self.last_change = now
                    self.moved = True
            elif now - self.last_change > 2.5:
                self.cadence = 0.0
        self.last = (revs, t1024)
        return self.cadence


def parse_cycling_power(data: bytes, crank: CrankCadence) -> dict:
    """Cycling Power Measurement (0x2A63)."""
    flags, power = struct.unpack_from("<Hh", data, 0)
    o = 4
    out = {"power": power}
    if flags & 0x0001:
        o += 1  # pedal power balance
    if flags & 0x0004:
        o += 2  # accumulated torque
    if flags & 0x0010:
        o += 6  # wheel revolution data
    if flags & 0x0020:
        revs, t = struct.unpack_from("<HH", data, o)
        out["cadence"] = crank.update(revs, t)
        # A crank meter can't make power with the cranks still. Some (Quarq among them) can repeat
        # the last reading after you stop pedalling, which would keep the rider rolling.
        if crank.stalled():
            out["power"] = 0
    return out


def parse_heart_rate(data: bytes) -> dict:
    flags = data[0]
    hr = struct.unpack_from("<H", data, 1)[0] if flags & 0x01 else data[1]
    return {"hr": hr}


def _varint(b: bytes, i: int):
    v, shift = 0, 0
    while i < len(b):
        c = b[i]
        i += 1
        v |= (c & 0x7F) << shift
        if not c & 0x80:
            return v, i
        shift += 7
        if shift > 63:
            break
    return None, i


def zap_fields(payload: bytes) -> dict:
    """The number fields of a ZAP message (protobuf wire format): {field: value}. Nested messages and
    anything else are stepped over."""
    out, i = {}, 0
    while i < len(payload):
        key, i = _varint(payload, i)
        if key is None:
            break
        field, wire = key >> 3, key & 7
        if wire == 0:
            v, i = _varint(payload, i)
            if v is None:
                break
            out[field] = v
        elif wire == 2:
            n, i = _varint(payload, i)
            if n is None:
                break
            i += n
        elif wire == 5:
            i += 4
        elif wire == 1:
            i += 8
        else:
            break
    return out


# Ride / Click v2 / Play (firmware 2) button bitmap. The shifters on the left make it easier
# ("minus"), those on the right harder ("plus"); on a Click v2 they are its "-" and "+".
ZAP_BITS = ((0x0001, "left"), (0x0002, "up"), (0x0004, "right"), (0x0008, "down"), (0x0010, "a"), (0x0020, "b"),
            (0x0040, "y"), (0x0080, "z"), (0x0100, "minus"), (0x0200, "minus"), (0x0400, "power_up"),
            (0x1000, "plus"), (0x2000, "plus"), (0x4000, "power_up"))


def parse_zap_buttons(frame: bytes):
    """The buttons held down, from one notification of a Zwift controller: a set of names (plus,
    minus, up, down, left, right, a, b, y, z, power_up), or None if the frame is not a button report
    (idle, battery, log ...). Everywhere 0 / a cleared bit means pressed; a field that is missing is
    read as released."""
    if not frame:
        return None
    kind, f = frame[0], zap_fields(frame[1:])
    if kind == 0x37:                         # Click: its two buttons
        return {name for field, name in ((1, "plus"), (2, "minus")) if f.get(field, 1) == 0}
    if kind == 0x07:                         # Play (firmware 1): one frame per pad, field 1 says which
        left = f.get(1, 0) == 1
        names = ("up", "left", "right", "down") if left else ("y", "z", "a", "b")
        held = {names[k] for k in range(4) if f.get(k + 2, 1) == 0}
        raw = f.get(8, 0)
        paddle = (raw >> 1) ^ -(raw & 1)     # zigzag: -100 .. 100, 0 = at rest
        if f.get(6, 1) == 0 or abs(paddle) >= 80:
            held.add("minus" if left else "plus")
        return held
    if kind == 0x23:                         # Ride, Click v2, Play (firmware 2): a bitmap
        bits = f.get(1, 0xFFFFFFFF)
        return {name for mask, name in ZAP_BITS if not bits & mask}
    return None


def zap_battery(frame: bytes):
    """Battery percent from a ZAP battery frame (type 0x19, field 2), else None."""
    if frame and frame[0] == 0x19:
        v = zap_fields(frame[1:]).get(2)
        if v is not None and 0 <= v <= 100:
            return int(v)
    return None


def ftms_sim_command(grade: float, crr: float = 0.004, cw: float = 0.51, wind: float = 0.0) -> bytes:
    """Set Indoor Bike Simulation Parameters (op 0x11)."""
    g = int(round(max(-0.4, min(0.4, grade)) * 10000))  # 0.01 %
    return struct.pack("<BhhBB", 0x11, int(round(wind * 1000)), g, int(round(crr * 10000)) & 0xFF,
                       int(round(cw * 100)) & 0xFF)


def ftms_erg_command(watts: int) -> bytes:
    return struct.pack("<Bh", 0x05, int(max(0, min(2000, watts))))


# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# Small hills on a trainer with a lot of drag of its own (owner, 9 Dec 2026, KICKR ROLLR + Quarq: "Gradient below 5%
# still does nothing"; 8 Dec: "seems like nothing then really hard once at 5%"). A trainer can only ADD braking to its
# own drag (on a roller: the tyre pressed on the drum, bearings, flywheel). Where the gradient sent asks for less force
# than that drag - gentle slopes, at the wheel speeds a roller is ridden at - the brake is already off and nothing
# changes; once the force asked for passes the drag the brake bites, and the hill seems to start all at once.
# HillFill learns the drag (the trainer's "floor") while riding and lifts the gradient sent by the grade whose force
# matches it: flat road sits on the floor and every % of hill adds to it. The lift fades out towards FILL_TOP (10%, the
# ROLLR's steepest), so steep climbs stay as steep as before and never hit the trainer's limit early: 0..10% wanted is
# sent as lift..10%. Only while the game asks ("fill": true).
# Readings: whenever the trainer's own force (its power / its wheel speed) is clearly MORE than the gradient sent asks
# for, its brake must be off, so that force is its floor: flat road before the lift is learnt, and every descent. A
# short probe (-10%, no rolling or air resistance: brake surely off) checks the floor only when no reading has come for
# a while (a tyre warms up and its drag falls) and the road is flat.
# ---------------------------------------------------------------------------
GRAV = 9.81
FILL_SETTLE = 3.0            # s what the trainer was told must have held before a reading counts (its brake lags 1-2 s)
FILL_GOOD = 5                # good seconds that make one reading of the floor (their median)
FILL_MARGIN_N = 2.5          # "clearly more": the trainer's force beats what was asked by this many newtons...
FILL_MARGIN_K = 0.08         # ... plus this share of what was asked
FILL_PROBE_GRADE = -0.10     # a probe: the lowest gradient a ROLLR takes, with crr and cw 0 - its brake is surely off
FILL_PROBE_LEN = 9.0         # s a probe lasts (its first FILL_SETTLE unmeasured)
FILL_FIRST_CHECK = 60.0      # s into a session with only last time's floor before a probe checks it
FILL_STALE = 600.0           # s without a reading before a probe checks the floor again
FILL_GENTLE = 0.004          # probes start only while the wanted gradient is under this (the rider barely feels one)
FILL_STEADY = 8.0            # s of steady pedalling before a probe may start
FILL_MAX = 0.06              # never lift by more than 6%
FILL_TOP = 0.10              # the lift fades to nothing at this wanted gradient (a KICKR ROLLR simulates at most 10%)
FILL_SAFE = 0.9              # lift by 90% of the measured gap: rather a sliver of dead zone than a heavier flat
FILL_HALF_LIFE = 300.0       # s: a reading counts half as much 5 min later
FILL_MIN_V = 1.5             # m/s: slower than this nothing is measured
FILL_SAVE_EVERY = 60.0       # s: the learnt floor is written to bridge.json at most this often


class TrainerFloor:
    """The trainer's resistance with its brake off, from readings: force (N) = power / wheel speed, fitted as a + b * v
    (v in m/s; b >= 0). A flat line (b = 0) until the readings span SPAN m/s of wheel speed."""
    SPAN = 2.0

    def __init__(self, saved: dict | None = None):
        self.samples: list = []      # [t, v, force, weight]
        self.a = None
        self.b = 0.0
        self.vlo = self.vhi = None
        self.saved = False           # the fit is a past session's (bridge.json), no reading yet this time
        if saved and saved.get("a") is not None:
            try:
                self.a, self.b = float(saved["a"]), max(0.0, float(saved.get("b", 0.0)))
                self.vlo, self.vhi = float(saved.get("vlo", 6.0)), float(saved.get("vhi", 8.0))
                self.saved = True
            except (TypeError, ValueError):
                self.a = None

    @property
    def ready(self) -> bool:
        return self.a is not None

    def force(self, v: float) -> float:
        return self.a + self.b * max(0.0, v) if self.a is not None else 0.0

    def add(self, t: float, v: float, f: float, weight: float = 1.0):
        if self.saved:               # last session's fit stays as two light readings until this session's outweigh it
            for vv in sorted({self.vlo, self.vhi}):
                self.samples.append([t - FILL_HALF_LIFE, vv, self.force(vv), 0.5])
            self.saved = False
        self.samples = (self.samples + [[t, v, f, weight]])[-40:]
        rows = [(sv, sf, w * 0.5 ** max(0.0, (t - st) / FILL_HALF_LIFE)) for st, sv, sf, w in self.samples]
        sw = sum(w for _v, _f, w in rows)
        mv = sum(sv * w for sv, _f, w in rows) / sw
        mf = sum(sf * w for _v, sf, w in rows) / sw
        vs = [sv for sv, _f, w in rows if w > 0.1] or [mv]
        self.vlo, self.vhi = min(vs), max(vs)
        self.a, self.b = mf, 0.0
        if self.vhi - self.vlo >= self.SPAN:
            sxx = sum(w * (sv - mv) ** 2 for sv, _f, w in rows)
            sxy = sum(w * (sv - mv) * (sf - mf) for sv, sf, w in rows)
            b = sxy / sxx if sxx > 1e-9 else 0.0
            if b > 0.0:
                self.a, self.b = max(0.0, mf - b * mv), b

    def to_json(self) -> dict:
        if self.a is None:
            return {}
        return {"a": round(self.a, 2), "b": round(self.b, 3), "vlo": round(self.vlo, 2), "vhi": round(self.vhi, 2),
                "date": time.strftime("%Y-%m-%d")}


class HillFill:
    """Lifts the gradient sent to the trainer onto its own drag (see the comment above). The bridge feeds it every
    gradient message from the game (game) and, once a second, the trainer's speed and power (tick); command() is what
    to write to the trainer now. Pure: every call takes the time, so the tests drive it with a made-up clock."""

    def __init__(self, saved: dict | None = None):
        self.floor = TrainerFloor(saved)
        self.on = False              # the game's setting ("fill" in its gradient messages)
        self.mass = 83.5             # rider + bike, kg (the game's "mass")
        self.want = 0.0              # the gradient the game wants (difficulty, easing and trim already in)
        self.crr, self.cw = 0.004, 0.51
        self.want_t = -1e9           # when the game last sent one
        self.v = 0.0                 # wheel speed, m/s: mean of the last 3 s
        self._vs: list = []
        self.steady_since = None
        self.started = None          # when this session first had the fill on
        self.probe_until = 0.0       # a probe runs until then
        self.last_probe = -1e9
        self.probes = 0
        self.readings = 0            # floor readings this session
        self.last_reading = None
        self.buf: list = []          # (v, force) of the probe under way
        self.pbuf: list = []         # (t, v, force) of good seconds on the floor outside probes
        self.ref = None              # (v, floor force, lift) at the last reading: the game's report
        self.mt: list = []           # the mass the trainer itself simulates, from steady climbing (log only)
        self._anchor = None          # what the trainer was told, and since when (within 0.2%)
        self._anchor_t = 0.0
        self.dirty = False           # a new reading since the floor was last saved

    def use_floor(self, saved: dict | None):
        """A (re)connected trainer: its floor from bridge.json, if any."""
        self.floor = TrainerFloor(saved)
        self.readings, self.last_reading, self.ref, self.started = 0, None, None, None
        self.buf, self.pbuf, self.probe_until = [], [], 0.0

    # -- inputs ---------------------------------------------------------------
    def game(self, msg: dict, now: float):
        self.on = bool(msg.get("fill", False))
        try:
            self.mass = min(200.0, max(30.0, float(msg.get("mass", 83.5))))
        except (TypeError, ValueError):
            self.mass = 83.5
        self.want = float(msg.get("grade", 0.0))
        self.crr, self.cw = float(msg.get("crr", 0.004)), float(msg.get("cw", 0.51))
        self.want_t = now
        if self.on and self.started is None:
            self.started = now

    def erg(self):
        self.probe_until, self.buf, self.pbuf, self.want_t = 0.0, [], [], -1e9

    def active(self, now: float) -> bool:
        return self.on and now - self.want_t < 3.0

    def probing(self, now: float) -> bool:
        return self.active(now) and now < self.probe_until

    def lift(self, v: float | None = None) -> float:
        """The gradient whose force matches the trainer's floor above what flat road asks for, at wheel speed v."""
        if not self.floor.ready:
            return 0.0
        v = self.v if v is None else v
        mg = self.mass * GRAV
        gap = self.floor.force(v) - (mg * self.crr + self.cw * v * v)
        return min(FILL_MAX, max(0.0, FILL_SAFE * gap / mg))

    def command(self, now: float) -> tuple:
        """(grade, crr, cw) to write to the trainer now."""
        if not self.active(now):
            return self.want, self.crr, self.cw
        if self.probing(now):
            return FILL_PROBE_GRADE, 0.0, 0.0
        w, lift = self.want, self.lift()
        if w > 0.0:
            lift *= max(0.0, FILL_TOP - w) / FILL_TOP
        return w + lift, self.crr, self.cw

    def tick(self, now: float, v_kmh: float, power: float, pedalling: bool, sent):
        """Once a second. v_kmh: the trainer's wheel speed; power: the trainer's own power when it reports one (what its
        brake control goes by), else the power meter's; sent: the (grade, crr, cw) last written to the trainer."""
        v = max(0.0, float(v_kmh or 0.0)) / 3.6
        self._vs = (self._vs + [v])[-3:]
        self.v = sum(self._vs) / len(self._vs)
        steady = (pedalling and power > 20 and v >= FILL_MIN_V and len(self._vs) == 3
                  and max(self._vs) - min(self._vs) <= 0.5)
        if not steady:
            self.steady_since = None
        elif self.steady_since is None:
            self.steady_since = now
        a = self._anchor
        if (sent is None or a is None or abs(sent[0] - a[0]) > 0.002 or abs(sent[1] - a[1]) > 1e-4
                or abs(sent[2] - a[2]) > 0.005):
            self._anchor, self._anchor_t = sent, now
        if not self.active(now):
            self.probe_until, self.buf, self.pbuf = 0.0, [], []
            return
        settled = sent is not None and now - self._anchor_t >= FILL_SETTLE
        f = power / v if v > 0.0 else 0.0
        if now < self.probe_until:                       # a probe under way
            if self.want > FILL_GENTLE + 0.01:
                self.probe_until = now                   # a climb has started: stop it
            elif steady and settled and sent[0] <= FILL_PROBE_GRADE + 1e-6 and sent[2] == 0.0:
                self.buf.append((v, f))
            return
        if self.buf:                                     # a probe has just ended
            buf, self.buf = self.buf, []
            self._reading(now, buf, 3.0, "probe")
        if not (steady and settled):
            return
        mg = self.mass * GRAV
        ask = mg * (sent[1] + sent[0]) + sent[2] * v * v
        if f > ask + FILL_MARGIN_N + FILL_MARGIN_K * max(0.0, ask):
            self.pbuf = [p for p in self.pbuf if now - p[0] <= 20.0] + [(now, v, f)]
            if len(self.pbuf) >= FILL_GOOD:
                pb, self.pbuf = self.pbuf, []
                self._reading(now, [(pv, pf) for _t, pv, pf in pb], 1.0, "drag")
            return
        if (self.floor.ready and sent[0] + sent[1] > 0.01 and
                ask > self.floor.force(v) + 2 * (FILL_MARGIN_N + FILL_MARGIN_K * ask)):
            m = (f - sent[2] * v * v) / (GRAV * (sent[1] + sent[0]))     # brake surely on: the trainer's own mass
            if 30.0 < m < 250.0:
                self.mt = (self.mt + [m])[-60:]
        first = self.readings == 0 and self.floor.ready and now - (self.started or now) >= FILL_FIRST_CHECK
        stale = self.last_reading is not None and now - self.last_reading >= FILL_STALE
        if ((first or stale) and now - self.last_probe >= FILL_STALE and self.lift() > 0.003
                and now - self.steady_since >= FILL_STEADY and self.want < FILL_GENTLE):
            self.probe_until = now + FILL_PROBE_LEN
            self.last_probe = now
            self.probes += 1
            self.buf = []

    def _reading(self, now: float, buf: list, weight: float, kind: str):
        if len(buf) < 4:
            return
        fs = sorted(f for _v, f in buf)
        vs = sorted(v for v, _f in buf)
        n = len(fs)
        f, v = fs[n // 2], vs[n // 2]
        if f <= 0.0 or fs[(3 * n) // 4] - fs[n // 4] > 0.3 * f:
            return                                       # too unsteady to trust
        self.floor.add(now, v, f, weight)
        self.readings += 1
        self.last_reading = now
        self.dirty = True
        lift = self.lift(v)
        self.ref = (v, self.floor.force(v), lift)
        log(f"trainer: {kind} reading, its own drag {f:.1f} N ({f * v:.0f} W) at {v * 3.6:.1f} km/h -> hills lifted "
            f"{lift * 100:.1f}% (floor {self.floor.a:.1f} + {self.floor.b:.2f} v N)")

    def trainer_kg(self):
        if len(self.mt) < 5:
            return None
        s = sorted(self.mt)
        return s[len(s) // 2]

    def status(self, now: float) -> dict:
        out = {"on": self.on, "ready": self.floor.ready, "probing": self.probing(now), "probes": self.probes,
               "readings": self.readings, "lift": round(self.lift(), 4), "kmh": round(self.v * 3.6, 1)}
        if self.floor.ready and self.v > 0.5:
            out["floor_w"] = round(self.floor.force(self.v) * self.v)
        if self.ref is not None:
            v, f, lift = self.ref
            out["ref"] = {"kmh": round(v * 3.6, 1), "w": round(f * v), "lift": round(lift, 4)}
        kg = self.trainer_kg()
        if kg is not None:
            out["trainer_kg"] = round(kg)
        return out


class Device:
    def __init__(self, bridge: "Bridge", role: str, address: str, name: str):
        self.bridge = bridge
        self.role = role
        self.address = address
        self.name = name or address
        self.client = None
        self.state = "disconnected"
        self.control = False
        self.want = True
        self.crank = CrankCadence()
        self.cp_lock = asyncio.Lock()
        self.task: asyncio.Task | None = None
        self.last_sim = None
        self.last_sim_time = 0.0
        self.data_count = 0          # readings since this connection was made
        self.last_data = 0.0
        self.subs: list = []         # (characteristic, callback) subscribed in _setup
        self.pending_sim = None
        self.kind = None             # a Zwift controller's type byte (ZWIFT_KINDS), when known
        self.held: set = set()       # its buttons held down
        self.battery = None
        self.v2 = False              # a Click v2 pod (its own handshake; the left one can be locked)
        self.locked = False          # a Click v2 pod that asked for Zwift's daily unlock (an FF 03 frame)

    def info(self):
        out = {"name": self.name, "address": self.address, "state": self.state, "control": self.control}
        if self.battery is not None:
            out["battery"] = self.battery
        if self.role in CONTROLLER_ROLES:
            if self.kind is not None and self.kind >= 0:
                out["kind"] = self.kind
            if self.locked:
                out["locked"] = True
        return out

    def start(self):
        self.task = asyncio.create_task(self._run())

    async def stop(self):
        self.want = False
        if self.client is not None:
            try:
                await self.client.disconnect()
            except Exception:  # noqa: BLE001
                pass
        if self.task:
            self.task.cancel()

    async def _run(self):
        from bleak import BleakClient

        backoff = 2
        while self.want:
            self.state = "connecting"
            self.bridge.send_status()
            disconnected = asyncio.Event()
            try:
                self.client = BleakClient(self.address, disconnected_callback=lambda _c: disconnected.set(), timeout=20)
                if self.role in CONTROLLER_ROLES:
                    # The two pods of a Click v2 (or pads of a Play) one after the other: Windows drops one of two
                    # connections started together (owner, 20 Dec 2026: "only one connected at a time").
                    async with self.bridge.pad_lock:
                        await self.client.connect()
                else:
                    await self.client.connect()
                self.data_count = 0
                svcs = sorted(s.uuid[4:8] if s.uuid.endswith("-0000-1000-8000-00805f9b34fb") else s.uuid
                              for s in self.client.services)
                log(f"{self.role}: {self.name} offers services {', '.join(svcs)}")
                await self._setup()
                self.state = "connected"
                backoff = 2
                log(f"{self.role}: connected to {self.name}")
                self.bridge.send_status()
                watch = asyncio.create_task(self._watch_data())
                await disconnected.wait()
                watch.cancel()
                log(f"{self.role}: disconnected")
                self.bridge.controller_gone(self)
            except asyncio.CancelledError:
                return
            except Exception as e:  # noqa: BLE001
                log(f"{self.role}: connection failed: {e}")
                self.bridge.send_log(f"{self.role}: {e}")
                # Watches (Fitbit, Pixel, Garmin) change their Bluetooth address every so often for
                # privacy; Windows only follows that for devices paired in its own settings. Look for
                # the device by name and carry on at its new address.
                # Not a controller: its address never changes ("not found" = asleep), and both pods of a Click v2
                # share one name, so a search by name would move this pod's job onto the other pod.
                if self.role not in CONTROLLER_ROLES and (
                        "not found" in str(e).lower() or type(e).__name__ == "BleakDeviceNotFoundError"):
                    try:
                        if await self._relocate():
                            await self._close_client()
                            continue
                    except asyncio.CancelledError:
                        return
                    except Exception as e2:  # noqa: BLE001
                        log(f"{self.role}: looking for {self.name} by name failed: {e2}")
            await self._close_client()
            self.control = False
            self.state = "disconnected"
            self.bridge.controller_gone(self)
            self.bridge.send_status()
            if not self.want:
                return
            await asyncio.sleep(backoff)
            backoff = min(8, backoff * 2)

    async def _close_client(self):
        if self.client is not None:
            try:
                await self.client.disconnect()
            except Exception:  # noqa: BLE001
                pass

    async def _relocate(self) -> bool:
        """Scan for a device with this device's name at another address; adopt and save it."""
        if not self.name or self.name == self.address:
            return False
        from bleak import BleakScanner

        found = await BleakScanner.discover(timeout=8.0, return_adv=True)
        taken = {d.address for d in self.bridge.devices.values() if d is not self}
        for addr, (dev, adv) in found.items():
            nm = adv.local_name or dev.name or ""
            if nm and nm.strip().lower() == self.name.strip().lower() and addr != self.address and addr not in taken:
                log(f"{self.role}: {self.name} is now at {addr} (was {self.address})")
                self.address = addr
                self.bridge.config.setdefault("devices", {})[self.role] = {"address": addr, "name": self.name}
                self.bridge._save_config()
                return True
        return False

    async def _notify(self, char, cb):
        await self.client.start_notify(char, cb)
        self.subs.append((char, cb))

    async def _watch_data(self):
        """Connected but silent (owner, 15 Nov 2026: "connect to bluetooth but not showing any
        data"): after 12 s with no reading, pair with the device (some only send to a paired
        computer) and subscribe again; still nothing after another 12 s, tell the game why."""
        try:
            await asyncio.sleep(12)
            if self.data_count or self.client is None or not self.client.is_connected:
                return
            if self.role in CONTROLLER_ROLES:
                # A controller needs no pairing; one that stays silent after "RideOn" has firmware
                # from before the plain mode (early 2024).
                msg = (f"{self.name} is connected but silent. Press one of its buttons to wake it; if it "
                       "stays silent, update its firmware in the Zwift Companion app.")
                log(f"{self.role}: {msg}")
                self.bridge.send_log(msg)
                return
            log(f"{self.role}: connected to {self.name} but no data after 12 s - pairing and subscribing again")
            ok = False
            for kw in ({"protection_level": 2}, {}):          # encrypted link first, then the default
                try:
                    ok = bool(await self.client.pair(**kw))
                    log(f"{self.role}: pairing {kw or 'default'}: {'done' if ok else 'refused'}")
                    if ok:
                        break
                except Exception as e:  # noqa: BLE001
                    log(f"{self.role}: pairing {kw or 'default'} not possible: {e}")
            if not ok:
                self.bridge.send_log(f"{self.name} won't pair from Veloscape: pair it in Windows Settings > "
                                     "Bluetooth & devices first (with heart-rate sharing on), then connect it here")
            for char, cb in list(self.subs):
                try:
                    await self.client.stop_notify(char)
                except Exception:  # noqa: BLE001
                    pass
                try:
                    await self.client.start_notify(char, cb)
                except Exception as e:  # noqa: BLE001
                    log(f"{self.role}: subscribe again failed: {e}")
            await asyncio.sleep(12)
            if self.data_count == 0 and self.client is not None and self.client.is_connected:
                what = {"hr": "heart rate", "power": "power", "trainer": "power or speed"}.get(self.role, "data")
                hint = (" Watches (Fitbit, Garmin, Apple, Pixel) only send heart rate in their"
                        " 'broadcast / share heart rate' mode; a strap needs skin contact (wet the pads)."
                        if self.role == "hr" else " Pedal to wake it up.")
                msg = f"{self.name} is connected but isn't sending {what}.{hint}"
                log(f"{self.role}: {msg}")
                self.bridge.send_log(msg)
        except asyncio.CancelledError:
            pass

    async def _setup(self):
        c = self.client
        svcs = {s.uuid.lower() for s in c.services}
        chars = {ch.uuid.lower() for s in c.services for ch in s.characteristics}
        self.crank = CrankCadence()
        self.last_sim = None
        self.pending_sim = None
        self.subs = []
        if self.role in CONTROLLER_ROLES:
            if ZAP_ASYNC not in chars or ZAP_SYNC_RX not in chars:
                raise RuntimeError(f"{self.name} is not a Zwift controller (Click, Play or Ride)")
            self.held = set()
            self.locked = False
            await self._notify(ZAP_ASYNC, lambda _s, d: self.bridge.on_controller(self, bytes(d)))
            if ZAP_SYNC_TX in chars:
                await self._notify(ZAP_SYNC_TX, self._zap_reply)
            # "RideOn" starts a plain session. A Click v2 wants two more bytes and two requests after it.
            # A scan that missed the pod's type byte (kind None / -1): a "Click" with the newer service is a v2.
            v2 = self.kind in (0x0A, 0x0B) or (self.kind in (None, -1) and uuid16(0xFC82) in svcs
                                              and "click" in self.name.lower())
            self.v2 = v2
            await c.write_gatt_char(ZAP_SYNC_RX, RIDE_ON + (b"\x02\x03" if v2 else b""), response=False)
            if v2:
                for req in (b"\x00\x08\x00", b"\x00\x08\x10"):
                    await asyncio.sleep(0.1)
                    await c.write_gatt_char(ZAP_SYNC_RX, req, response=False)
            return
        if self.role == "hr":
            if HRS_MEASUREMENT not in chars:
                # A watch offers heart rate only while its sharing / broadcast mode is on (the Fitbit
                # Air dropped the service after a minute); keep retrying rather than giving up.
                raise RuntimeError(f"{self.name} isn't offering heart rate right now - if it's a watch, "
                                   "turn on its heart-rate sharing / broadcast")
            await self._notify(HRS_MEASUREMENT, lambda _s, d: self.bridge.on_data("hr", parse_heart_rate(bytes(d))))
            return
        if self.role == "power" and CPS_MEASUREMENT not in chars:
            raise RuntimeError(f"{self.name} does not send power")
        if self.role == "trainer" and FTMS_INDOOR_BIKE_DATA not in chars and CPS_MEASUREMENT not in chars:
            raise RuntimeError(f"{self.name} is not a trainer")
        if self.role == "trainer" and FTMS_INDOOR_BIKE_DATA in chars:
            await self._notify(FTMS_INDOOR_BIKE_DATA,
                               lambda _s, d: self.bridge.on_data("trainer", parse_indoor_bike_data(bytes(d))))
        elif CPS_MEASUREMENT in chars:
            await self._notify(CPS_MEASUREMENT,
                               lambda _s, d: self.bridge.on_data(self.role, parse_cycling_power(bytes(d), self.crank)))
        if self.role == "trainer" and FTMS_CONTROL_POINT in chars:
            await c.start_notify(FTMS_CONTROL_POINT, self._cp_response)
            await self._cp_write(bytes([0x00]))  # request control
            await asyncio.sleep(0.3)
            await self._cp_write(bytes([0x07]))  # start / resume
            self.control = True
            log(f"trainer: FTMS control acquired ({'FTMS' if FTMS_SERVICE in svcs else '?'})")
        elif self.role == "trainer":
            log("trainer: no FTMS control point - power/cadence only (resistance will not change)")
            self.bridge.send_log(f"{self.name} has no trainer control (FTMS): the gradient will not change its resistance")

    def _zap_reply(self, _sender, data: bytearray):
        if bytes(data[:6]) == RIDE_ON:
            log(f"{self.role}: {self.name} answered the handshake ({bytes(data[6:]).hex()})")

    def _cp_response(self, _sender, data: bytearray):
        if len(data) >= 3 and data[0] == 0x80 and data[2] != 0x01:
            log(f"trainer: control point op 0x{data[1]:02x} result {data[2]}")
            if data[1] == 0x00:
                self.control = False
                self.bridge.send_status()

    async def _cp_write(self, payload: bytes):
        async with self.cp_lock:
            await self.client.write_gatt_char(FTMS_CONTROL_POINT, payload, response=True)

    async def set_sim(self, grade, crr, cw, wind):
        if not (self.control and self.state == "connected") or self.client is None:
            return
        now = time.monotonic()
        key = round(grade, 3)
        if self.last_sim is not None and abs(key - self.last_sim) < 0.001 and now - self.last_sim_time < 5:
            return
        if now - self.last_sim_time < 0.9:
            self.pending_sim = (grade, crr, cw, wind)
            return
        self.pending_sim = None
        self.last_sim, self.last_sim_time = key, now
        self.last_sim_full = (grade, crr, cw)
        try:
            await self._cp_write(ftms_sim_command(grade, crr, cw, wind))
        except Exception as e:  # noqa: BLE001
            log(f"trainer: sim write failed: {e}")

    async def flush_sim(self):
        """Send the newest gradient that had to wait (called by the bridge's ticker)."""
        if self.pending_sim is not None and time.monotonic() - self.last_sim_time >= 0.9:
            p, self.pending_sim = self.pending_sim, None
            await self.set_sim(*p)

    async def set_erg(self, watts):
        if not (self.control and self.state == "connected") or self.client is None:
            return
        self.pending_sim = None
        try:
            await self._cp_write(ftms_erg_command(watts))
            self.last_sim = None
        except Exception as e:  # noqa: BLE001
            log(f"trainer: erg write failed: {e}")


# ---------------------------------------------------------------------------
class Bridge:
    def __init__(self, game_port: int, simulate: bool):
        self.game_addr = ("127.0.0.1", game_port)
        self.simulate = simulate
        self.sock = None
        self.loop = None
        self.devices: dict[str, Device] = {}
        self.values = {"power": 0, "cadence": 0.0, "speed": 0.0, "hr": 0}
        self.updated = {"power": 0.0, "cadence": 0.0, "speed": 0.0, "hr": 0.0}
        self.source = {}
        self.pm_cadence_time = 0.0   # when the power meter last sent a cadence
        self._tasks = set()
        self.bt_status = "unknown"
        self.zwift_kinds: dict = {}  # address -> a Zwift controller's type byte, from the last scan
        self.sim_state = {"erg": None, "grade": 0.0, "hr": 70.0, "power": 150.0}
        self.raw: dict = {}          # role -> that device's own latest readings (before merging), for the trace
        self.trace = TrainerTrace()
        self._trace_t = 0.0
        self.config = self._load_config()
        self.fill = HillFill()       # small hills on top of the trainer's own drag
        self._fill_saved_t = 0.0
        self.pad_lock = asyncio.Lock()   # controllers connect one at a time
        self.pad_held: set = set()   # the buttons held on all controllers together, as last told to the game
        self._pad_alt = False        # Y stands in for "-" (see _pads)

    # -- config ---------------------------------------------------------------
    def _load_config(self):
        try:
            with open(CONFIG_PATH, "r", encoding="utf-8") as f:
                return json.load(f)
        except Exception:  # noqa: BLE001
            return {"devices": {}}

    def _save_config(self):
        if self.simulate:
            return
        os.makedirs(os.path.dirname(CONFIG_PATH), exist_ok=True)
        with open(CONFIG_PATH, "w", encoding="utf-8") as f:
            json.dump(self.config, f, indent=2)

    # -- UDP ---------------------------------------------------------------------
    def open(self, port: int, loop):
        """Listen for the game on localhost UDP.

        A plain socket read on its own thread, not asyncio's datagram transport: on Windows that
        transport stops receiving for good the first time a message is sent while the game isn't
        listening (the "port unreachable" reply surfaces as an error on the next read). The bridge
        then looked alive, its readings still arriving, but heard no scan, connect or gradient
        command. Here that error is simply skipped.
        """
        self.loop = loop
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", port))
        threading.Thread(target=self._reader, daemon=True).start()

    def _reader(self):
        while True:
            try:
                data, addr = self.sock.recvfrom(65536)
            except ConnectionResetError:
                continue   # the game wasn't listening when something was last sent to it
            except OSError:
                return     # socket closed
            try:
                self.loop.call_soon_threadsafe(self.datagram_received, data, addr)
            except RuntimeError:
                return     # the loop has stopped

    def datagram_received(self, data, addr):
        self.game_addr = addr
        try:
            msg = json.loads(data.decode("utf-8"))
        except Exception:  # noqa: BLE001
            return
        task = asyncio.create_task(self.handle(msg))
        self._tasks.add(task)   # keep it alive until it has finished
        task.add_done_callback(self._handled)

    def _handled(self, task):
        self._tasks.discard(task)
        if not task.cancelled() and task.exception() is not None:
            log(f"command failed: {task.exception()!r}")

    def send(self, obj):
        if self.sock:
            try:
                self.sock.sendto(json.dumps(obj).encode("utf-8"), self.game_addr)
            except Exception:  # noqa: BLE001
                pass

    def send_status(self):
        msg = {"type": "status", "version": VERSION, "simulate": self.simulate, "bluetooth": self.bt_status,
               "devices": {r: d.info() for r, d in self.devices.items()}}
        if "trainer" in self.devices:
            msg["fill"] = self.fill.status(time.monotonic())
        self.send(msg)

    def send_log(self, msg):
        self.send({"type": "log", "msg": msg})

    # -- commands -------------------------------------------------------------
    async def handle(self, msg):
        cmd = msg.get("cmd")
        if cmd in ("hello", "ping"):
            self.send_status()
        elif cmd == "scan":
            await self.scan(float(msg.get("seconds", 6)))
        elif cmd == "connect":
            await self.connect(msg["role"], msg["address"], msg.get("name", ""))
        elif cmd == "disconnect":
            d = self.devices.pop(msg.get("role"), None)
            if d:
                await d.stop()
            self.config["devices"].pop(msg.get("role"), None)
            self._save_config()
            self.send_status()
        elif cmd == "forget":
            for d in list(self.devices.values()):
                await d.stop()
            self.devices.clear()
            self.config["devices"] = {}
            self._save_config()
            self.send_status()
        elif cmd == "sim":
            grade = float(msg.get("grade", 0))
            self.sim_state.update(erg=None, grade=grade, road=msg.get("road"))
            crr, cw = float(msg.get("crr", 0.004)), float(msg.get("cw", 0.51))
            now = time.monotonic()
            try:
                self.fill.game(msg, now)
                grade, crr, cw = self.fill.command(now)   # the game's gradient, lifted onto the trainer's drag if asked
            except Exception as e:  # noqa: BLE001
                log(f"trainer: hill fill failed: {e!r}")
            d = self.devices.get("trainer")
            if d:
                await d.set_sim(grade, crr, cw, float(msg.get("wind", 0)))
        elif cmd == "erg":
            watts = int(msg.get("watts", 0))
            self.sim_state["erg"] = watts
            self.fill.erg()
            d = self.devices.get("trainer")
            if d:
                await d.set_erg(watts)

    async def scan(self, seconds):
        if self.simulate:
            self.send({"type": "scan", "devices": [
                {"address": "SIM:TRAINER", "name": "Simulated Trainer", "rssi": -40, "roles": ["trainer", "power"]},
                {"address": "SIM:HR", "name": "Simulated HR", "rssi": -50, "roles": ["hr"]}]})
            return
        from bleak import BleakScanner

        self.send_log(f"Scanning for {seconds:.0f}s...")
        try:
            found = await BleakScanner.discover(timeout=seconds, return_adv=True)
            self.bt_status = "ok"
        except Exception as e:  # noqa: BLE001
            self.bt_status = "unavailable"
            self.send_log(f"Bluetooth unavailable: {e}")
            self.send({"type": "scan", "devices": [], "error": str(e)})
            return
        out = []
        for addr, (dev, adv) in found.items():
            uuids = {u.lower() for u in (adv.service_uuids or [])}
            name = adv.local_name or dev.name or ""
            roles = []
            if FTMS_SERVICE in uuids or any(h in name.lower() for h in TRAINER_NAME_HINTS):
                roles.append("trainer")
            low = name.lower()
            if CPS_SERVICE in uuids or any(h in low for h in POWER_NAME_HINTS):
                roles.append("power")
            if HRS_SERVICE in uuids or any(h in low for h in HR_NAME_HINTS):
                roles.append("hr")
            # Zwift's controllers: by their company id in the advertisement, else by name.
            zw = (getattr(adv, "manufacturer_data", None) or {}).get(ZWIFT_COMPANY)
            kind = zw[0] if zw else (-1 if low.startswith(ZWIFT_NAMES) or uuids & set(ZAP_SERVICES) else None)
            if kind == -1 and self.zwift_kinds.get(addr, -1) >= 0:
                kind = self.zwift_kinds[addr]        # this advert came without the type byte: an earlier one had it
            if kind is not None and kind not in (0x01, 0x07):
                roles = [r for r in roles if r == "controller"] + ["controller"]
                self.zwift_kinds[addr] = kind
                label = ZWIFT_KINDS.get(kind)
                if label and "," in label:           # tell the two pods / pads apart in the list
                    name = f"{name or 'Zwift'} ({label.split(', ')[1]})"
            if roles:
                out.append({"address": addr, "name": name or addr, "rssi": adv.rssi, "roles": roles})
        out.sort(key=lambda d: -(d["rssi"] or -100))
        self.send({"type": "scan", "devices": out})
        log(f"scan: {len(out)} fitness devices")

    async def connect(self, role, address, name="", kind=None):
        old = self.devices.pop(role, None)
        if old:
            await old.stop()
        if kind is None:
            kind = self.zwift_kinds.get(address)
        self.config.setdefault("devices", {})[role] = {"address": address, "name": name,
                                                       **({"kind": kind} if kind is not None else {})}
        self._save_config()
        if role == "trainer":
            self.fill.use_floor(self.config.get("trainer_drag", {}).get(address))
        if self.simulate:
            self.devices[role] = Device(self, role, address, name)
            self.devices[role].state = "connected"
            self.devices[role].control = role == "trainer"
            self.send_status()
            return
        d = Device(self, role, address, name)
        d.kind = kind
        self.devices[role] = d
        d.start()

    # -- controllers -----------------------------------------------------------
    def on_controller(self, dev: Device, frame: bytes):
        """One notification from a Zwift controller: tell the game which buttons went down or up
        ({"type": "button", "id": name, "down": bool, "src": role}). The controllers repeat their state
        several times a second, so only changes are passed on; and a press on the right pod of a Click v2
        comes from both pods, so the pods' states are merged first (one press, one message)."""
        if dev.data_count == 0:
            log(f"{dev.role}: first frame from {dev.name}: {frame.hex()}")
        dev.data_count += 1
        dev.last_data = time.monotonic()
        pct = zap_battery(frame)
        if pct is not None and pct != dev.battery:
            dev.battery = pct
            log(f"{dev.role}: {dev.name} battery {pct}%")
        if frame[:2] == b"\xff\x03" and not dev.locked:
            # The pod asks for the unlock only Zwift's servers give (docs/zwift_controllers.md 9.2): on the left
            # pod of a Click v2 the arrows and "-" go dead about a minute after connecting.
            dev.locked = True
            log(f"{dev.role}: {dev.name} is locked (asks for Zwift's unlock)")
            self.send_log(f"{dev.name} is locked: its - and arrows stop after about a minute. Until Zwift's own app "
                          "has unlocked it (open Zwift, connect the Click, press a button, quit), Y on the right "
                          "pod shifts down.")
            self.send_status()
            self._pads(dev.role)
        held = parse_zap_buttons(frame)
        if held is None:
            return
        dev.held = held
        self._pads(dev.role)

    def controller_gone(self, dev: Device):
        """A controller's link went: its buttons are no longer held."""
        if dev.role in CONTROLLER_ROLES:
            dev.held = set()
            self._pads(dev.role)

    def _pads(self, src: str):
        """Tell the game what changed in the buttons held on all controllers together. A Click v2 without a
        working left pod (not connected, or locked) has no "-": then Y on its right pod is "-" (owner, 20 Dec
        2026: "couldnt shift up and down")."""
        pads = [d for d in self.devices.values() if d.role in CONTROLLER_ROLES and d.state == "connected"]
        v2 = [d for d in pads if d.v2]
        left_ok = any(d.kind == 0x0B and not d.locked for d in v2) or (len(v2) >= 2 and not any(d.locked for d in v2))
        alt = bool(v2) and not left_ok
        if alt != self._pad_alt:
            self._pad_alt = alt
            log("controllers: Y on the right pod is '-' (no working left pod)" if alt
                else "controllers: both pods working, Y is Y again")
        held = set().union(*(d.held for d in pads)) if pads else set()
        if alt and "y" in held:
            held = (held - {"y"}) | {"minus"}
        for name in sorted(held - self.pad_held):
            self.send({"type": "button", "id": name, "down": True, "src": src})
        for name in sorted(self.pad_held - held):
            self.send({"type": "button", "id": name, "down": False, "src": src})
        self.pad_held = held

    # -- data -----------------------------------------------------------------
    def on_data(self, role, vals: dict):
        now = time.monotonic()
        dev = self.devices.get(role)
        if dev is not None:
            if dev.data_count == 0:
                log(f"{role}: first reading from {dev.name}: {vals}")
            dev.data_count += 1
            dev.last_data = now
        self.raw.setdefault(role, {}).update(vals)
        prefer_pm = "power" in self.devices and self.devices["power"].state == "connected"
        for k, v in vals.items():
            if k == "power" and role == "trainer" and prefer_pm:
                continue  # dedicated power meter wins
            if k == "cadence" and role == "power":
                self.pm_cadence_time = now
            if k == "cadence" and role == "trainer" and prefer_pm and now - self.pm_cadence_time < 5:
                continue  # ...and so does its cadence (a roller trainer has none of its own)
            if k == "hr" and role != "hr" and "hr" in self.devices and self.devices["hr"].state == "connected":
                continue
            self.values[k] = v
            self.updated[k] = now
            self.source[k] = role

    async def ticker(self):
        while True:
            now = time.monotonic()
            if self.simulate:
                self._simulate_step()
            for k in ("power", "cadence", "speed"):
                if now - self.updated[k] > 3:
                    self.values[k] = 0
            if now - self.updated["hr"] > 5:
                self.values["hr"] = 0
            d = self.devices.get("trainer")
            if d is not None and d.pending_sim is not None:
                await d.flush_sim()
            self.send({"type": "data", "t": time.time(), **self.values, "src": self.source})
            if d is not None and d.state == "connected" and now - self._trace_t >= 1.0 and not self.simulate:
                self._trace_t = now
                try:
                    await self._fill_tick(d, now)
                    self._trace_row(d)
                except Exception as e:  # noqa: BLE001  (never let it stop the readings reaching the game)
                    log(f"trainer: hill fill / trace failed: {e!r}")
            await asyncio.sleep(0.25)

    async def _fill_tick(self, d, now):
        """Once a second with the trainer connected: feed HillFill its speed and power, send the lifted gradient again
        when the lift has moved (wheel speed) or a probe starts / ends, and save the learnt floor now and then."""
        tr = self.raw.get("trainer", {})
        fresh = now - d.last_data < 3.0
        v_kmh = float(tr.get("speed", 0) or 0) if fresh else 0.0
        tp = float(tr.get("power", 0) or 0) if fresh else 0.0
        pmd = self.devices.get("power")
        pm = 0.0
        if pmd is not None and pmd.state == "connected" and now - pmd.last_data < 3.0:
            pm = float(self.raw.get("power", {}).get("power", 0) or 0)
        sim = self.sim_state["erg"] is None
        last = getattr(d, "last_sim_full", None)
        self.fill.tick(now, v_kmh, tp if tp > 0 else pm, float(self.values.get("power", 0) or 0) > 20,
                       last if sim else None)
        if sim and self.fill.active(now) and d.control:
            g, crr, cw = self.fill.command(now)
            if last is None or abs(g - last[0]) >= 0.002 or abs(crr - last[1]) > 1e-6 or abs(cw - last[2]) > 1e-6:
                await d.set_sim(g, crr, cw, 0.0)
        if self.fill.dirty and now - self._fill_saved_t >= FILL_SAVE_EVERY:
            self._fill_saved_t = now
            self.fill.dirty = False
            self.config.setdefault("trainer_drag", {})[d.address] = self.fill.floor.to_json()
            try:
                self._save_config()
            except OSError as e:
                log(f"trainer: could not save its drag: {e}")

    def _trace_row(self, d):
        s = self.sim_state
        tr = self.raw.get("trainer", {})
        pm = self.raw.get("power", {}) if "power" in self.devices else {}
        last = getattr(d, "last_sim_full", None)
        self.trace.row([time.strftime("%H:%M:%S"), "erg" if s["erg"] is not None else "sim",
                        round(float(s["road"]) * 100, 2) if s.get("road") is not None else "",
                        round(s["grade"] * 100, 2), round(last[0] * 100, 2) if last else "",
                        round(last[1], 5) if last else "", round(last[2], 3) if last else "",
                        s["erg"] if s["erg"] is not None else "", round(float(tr.get("speed", 0)), 1),
                        tr.get("power", ""), pm.get("power", ""), round(float(self.values.get("cadence", 0)), 1), int(bool(d.control)),
                        round(self.fill.lift() * 100, 2) if self.fill.active(time.monotonic()) else "",
                        round(self.fill.floor.force(self.fill.v), 1) if self.fill.floor.ready else "",
                        ("probe" if self.fill.probing(time.monotonic()) else "on") if self.fill.active(time.monotonic()) else "off"])

    async def status_ticker(self):
        while True:
            self.send_status()
            await asyncio.sleep(2)

    def _simulate_step(self):
        s = self.sim_state
        target = s["erg"] if s["erg"] is not None else 160 + 900 * max(0.0, s["grade"]) * 2.5
        s["power"] += (target - s["power"]) * 0.15 + random.gauss(0, 6)
        p = max(0.0, s["power"])
        s["hr"] += ((60 + p * 0.45) - s["hr"]) * 0.02
        self.on_data("trainer", {"power": int(p), "cadence": 86 + random.gauss(0, 2) + 4 * math.sin(time.time() / 7)})
        self.on_data("hr", {"hr": int(s["hr"])})

    async def autoconnect(self):
        if self.simulate:
            return
        for role, d in self.config.get("devices", {}).items():
            log(f"auto-connecting {role}: {d.get('name') or d['address']}")
            await self.connect(role, d["address"], d.get("name", ""), d.get("kind"))


async def main_async(args):
    loop = asyncio.get_running_loop()
    bridge = Bridge(args.game_port, args.simulate)
    bridge.open(args.port, loop)
    log(f"Veloscape bridge listening on udp://127.0.0.1:{args.port}{' (SIMULATION)' if args.simulate else ''}")
    await bridge.autoconnect()
    await asyncio.gather(bridge.ticker(), bridge.status_ticker())


def main():
    ap = argparse.ArgumentParser(description="Veloscape Bluetooth bridge")
    ap.add_argument("--port", type=int, default=47800)
    ap.add_argument("--game-port", type=int, default=47801)
    ap.add_argument("--simulate", action="store_true", help="fake trainer + HR for testing")
    args = ap.parse_args()
    _start_log()
    try:
        asyncio.run(main_async(args))
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
