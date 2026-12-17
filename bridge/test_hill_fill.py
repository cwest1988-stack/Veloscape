"""HillFill (veloscape_bridge.py): small hills on top of a trainer's own drag. A made-up clock and a simulated trainer
(drag of its own a + b v newtons, a brake that can only add to it and lags ~1.2 s, a rider who keeps his gear), so
these run in well under a second.

    python -m unittest test_hill_fill
"""
import unittest

import veloscape_bridge as vb

G = 9.81


class Trainer:
    """The trainer, the rider and the bridge's two calls into HillFill once a second (the game's gradient message,
    then the ticker), as veloscape_bridge.Bridge makes them."""

    def __init__(self, a0=24.0, b0=1.4, trainer_kg=83.5, est_err=0.0, v_gear=8.0, saved=None, on=True,
                 mass=83.5, crr=0.0045, cw=0.20):
        self.fill = vb.HillFill(saved)
        self.a0, self.b0, self.kg, self.e = a0, b0, trainer_kg, est_err
        self.v_gear = self.v = v_gear
        self.on, self.mass, self.crr, self.cw = on, mass, crr, cw
        self.t = 0.0
        self.brake = 0.0
        self.f_res = 0.0
        self.sent = None                 # (grade, crr, cw) last written to the trainer
        self.log: list = []              # (t, want, sent grade, resistance N)

    def _write(self, cmd):
        last = self.sent
        if last is None or abs(cmd[0] - last[0]) >= 0.001 or cmd[1:] != last[1:]:
            self.sent = cmd

    def _physics(self, dt):
        f0 = self.a0 + self.b0 * self.v
        g, crr, cw = self.sent or (0.0, 0.004, 0.51)
        aim = self.kg * G * (crr + g) + cw * self.v * self.v
        self.brake += (max(0.0, aim / (1.0 + self.e) - f0) - self.brake) * min(1.0, dt / 1.2)
        self.f_res = f0 + self.brake
        self.v += (self.v_gear - self.v) / 1.5 * dt

    def ride(self, seconds, want, v_gear=None):
        """Ride `seconds` with the game wanting gradient `want`; the mean resistance over the last 5 s."""
        if v_gear is not None:
            self.v_gear = v_gear
        last = []
        for _ in range(int(round(seconds * 4))):
            self.t += 0.25
            self._physics(0.25)
            if abs(self.t - round(self.t)) < 1e-6:          # once a second
                self.fill.game({"grade": want, "crr": self.crr, "cw": self.cw, "fill": self.on,
                                "mass": self.mass}, self.t)
                self._write(self.fill.command(self.t))
                power = self.f_res * self.v * (1.0 + self.e)  # the trainer's own power
                self.fill.tick(self.t, self.v * 3.6, power, True, self.sent)
                self._write(self.fill.command(self.t))
                self.log.append((self.t, want, self.sent[0], self.f_res))
                last = (last + [self.f_res])[-5:]
        return sum(last) / len(last)

    def floor(self, v):
        return (self.a0 + self.b0 * v) * (1.0 + self.e)

    def gap_lift(self, v):
        """The lift HillFill should settle on at wheel speed v."""
        mg = self.mass * G
        return vb.FILL_SAFE * (self.floor(v) - mg * self.crr - self.cw * v * v) / mg


class DeadZone(unittest.TestCase):
    def test_without_the_fill_gentle_hills_do_nothing(self):
        # The owner's ride (8-9 Dec 2026): nothing below ~5% of road at 50% difficulty, then the brake bites.
        tr = Trainer(on=False)
        flat = tr.ride(20, 0.0)
        self.assertAlmostEqual(flat, tr.floor(8.0), delta=0.5)
        self.assertLess(tr.ride(20, 0.01) - flat, 0.5)       # 1% sent (2% of road): nothing
        self.assertLess(tr.ride(20, 0.02) - flat, 0.5)       # 2% sent (4% of road): still nothing
        self.assertGreater(tr.ride(20, 0.03) - flat, 4.0)    # 3%: suddenly there
        self.assertEqual(tr.fill.readings, 0)

    def test_the_fill_learns_the_drag_on_flat_road(self):
        tr = Trainer()
        tr.ride(30, 0.0)
        self.assertGreaterEqual(tr.fill.readings, 1)
        self.assertAlmostEqual(tr.fill.floor.force(8.0), tr.floor(8.0), delta=1.0)
        self.assertAlmostEqual(tr.fill.lift(), tr.gap_lift(8.0), delta=0.002)
        self.assertGreater(tr.sent[0], 0.015)                # flat road is sent lifted onto the drag

    def test_with_the_fill_every_bit_of_hill_is_felt(self):
        tr = Trainer()
        tr.ride(30, 0.0)
        flat = tr.ride(20, 0.0)
        self.assertAlmostEqual(flat, tr.floor(8.0), delta=0.5)   # flat road still sits on the trainer's drag
        half = tr.ride(20, 0.005)
        one = tr.ride(20, 0.01)
        two = tr.ride(20, 0.02)
        mg = tr.mass * G
        slope = 1.0 - tr.fill.lift() / vb.FILL_TOP          # the lift fades out by 10%
        self.assertGreater(half - flat, 1.0)
        self.assertGreater(one - flat, 0.5 * mg * 0.01)      # most of what 1% should add (a sliver kept back)
        self.assertAlmostEqual(two - one, mg * 0.01 * slope, delta=1.0)   # and each further 1% nearly all of it
        self.assertLess(tr.fill.probes, 1)                   # no probe needed: the flat road gave the reading

    def test_steep_climbs_stay_as_they_were(self):
        on, off = Trainer(), Trainer(on=False)
        on.ride(30, 0.0)
        off.ride(30, 0.0)
        self.assertAlmostEqual(on.ride(20, 0.10), off.ride(20, 0.10), delta=0.5)   # 10%: the lift has faded out
        self.assertAlmostEqual(on.sent[0], 0.10, delta=1e-6)
        self.assertGreater(on.ride(20, 0.05), off.ride(20, 0.05) + 3.0)          # 5%: half of it left


class Readings(unittest.TestCase):
    def test_descents_give_readings_and_the_speed_slope(self):
        tr = Trainer()
        tr.ride(30, 0.0, v_gear=8.0)
        n = tr.fill.readings
        tr.ride(40, -0.03, v_gear=11.0)
        self.assertGreater(tr.fill.readings, n)              # the brake is off down a hill: readings
        self.assertAlmostEqual(tr.fill.floor.b, 1.4, delta=0.5)
        for v in (6.0, 8.0, 11.0):
            self.assertAlmostEqual(tr.fill.floor.force(v), tr.floor(v), delta=1.5)

    def test_a_trainer_with_little_drag_is_left_alone(self):
        tr = Trainer(a0=3.0, b0=0.2)
        flat = tr.ride(30, 0.0)
        one = tr.ride(20, 0.01)
        self.assertEqual(tr.fill.readings, 0)
        self.assertEqual(tr.fill.lift(), 0.0)
        self.assertTrue(all(abs(sent - want) < 1e-9 for _t, want, sent, _f in tr.log))
        self.assertAlmostEqual(one - flat, tr.mass * G * 0.01, delta=1.0)

    def test_the_trainers_own_power_scale_is_what_counts(self):
        # Its own power reads 6% low: the floor is learnt in its own terms, which is what its brake goes by.
        tr = Trainer(est_err=-0.06)
        tr.ride(30, 0.0)
        flat = tr.ride(20, 0.0)
        one = tr.ride(20, 0.01)
        self.assertAlmostEqual(tr.fill.floor.force(8.0), tr.floor(8.0), delta=1.0)
        self.assertGreater(one - flat, 0.6 * tr.mass * G * 0.01)

    def test_a_different_trainer_mass_is_estimated(self):
        tr = Trainer(trainer_kg=75.0)
        tr.ride(30, 0.0)
        tr.ride(40, 0.06)
        self.assertIsNotNone(tr.fill.trainer_kg())
        self.assertAlmostEqual(tr.fill.trainer_kg(), 75.0, delta=4.0)


class Probes(unittest.TestCase):
    SAVED = {"a": 24.0, "b": 1.4, "vlo": 6.0, "vhi": 10.0}

    def test_last_sessions_drag_is_used_at_once_then_checked(self):
        tr = Trainer(a0=18.0, saved=self.SAVED)             # the tyre is warmer today: less drag than last time
        tr.ride(2, 0.0)
        self.assertGreater(tr.sent[0], 0.015)                # lifted before any reading
        tr.ride(80, 0.0)
        self.assertEqual(tr.fill.probes, 1)
        probe = [r for r in tr.log if r[2] == vb.FILL_PROBE_GRADE]
        self.assertGreaterEqual(len(probe), 7)
        self.assertLessEqual(len(probe), 10)
        self.assertGreaterEqual(tr.fill.readings, 1)
        self.assertAlmostEqual(tr.fill.floor.force(8.0), tr.floor(8.0), delta=1.5)
        self.assertAlmostEqual(tr.fill.lift(), tr.gap_lift(8.0), delta=0.003)

    def test_a_probe_stops_when_a_climb_starts(self):
        tr = Trainer(saved=self.SAVED)
        for _ in range(90):
            tr.ride(1, 0.0)
            if tr.fill.probing(tr.t):
                break
        self.assertTrue(tr.fill.probing(tr.t))
        tr.ride(2, 0.03)
        self.assertFalse(tr.fill.probing(tr.t))
        self.assertGreater(tr.sent[0], 0.03)

    def test_no_probe_while_climbing(self):
        tr = Trainer(saved=self.SAVED)
        tr.ride(120, 0.02)
        self.assertEqual(tr.fill.probes, 0)

    def test_no_probe_without_a_lift(self):
        tr = Trainer(a0=3.0, b0=0.2, saved={"a": 3.0, "b": 0.2, "vlo": 6.0, "vhi": 10.0})
        tr.ride(120, 0.0)
        self.assertEqual(tr.fill.probes, 0)


class Switches(unittest.TestCase):
    def test_off_sends_the_game_gradient_unchanged(self):
        tr = Trainer(on=False, saved=Probes.SAVED)
        tr.ride(10, 0.01)
        self.assertAlmostEqual(tr.sent[0], 0.01)
        self.assertFalse(tr.fill.active(tr.t))

    def test_erg_stops_it(self):
        tr = Trainer()
        tr.ride(30, 0.0)
        tr.fill.erg()
        self.assertFalse(tr.fill.active(tr.t))
        self.assertEqual(tr.fill.command(tr.t)[0], 0.0)

    def test_the_game_going_quiet_stops_it(self):
        tr = Trainer()
        tr.ride(30, 0.0)
        self.assertTrue(tr.fill.active(tr.t))
        self.assertFalse(tr.fill.active(tr.t + 4.0))

    def test_saved_floor_round_trip(self):
        tr = Trainer()
        tr.ride(30, 0.0)
        tr.ride(40, -0.03, v_gear=11.0)
        again = vb.HillFill(tr.fill.floor.to_json())
        self.assertAlmostEqual(again.floor.force(8.0), tr.fill.floor.force(8.0), delta=0.05)
        self.assertAlmostEqual(again.floor.force(11.0), tr.fill.floor.force(11.0), delta=0.05)

    def test_the_lift_is_capped(self):
        tr = Trainer(a0=90.0, b0=0.0)
        tr.ride(30, 0.0)
        self.assertLessEqual(tr.fill.lift(), vb.FILL_MAX)

    def test_status_for_the_game(self):
        tr = Trainer()
        tr.ride(30, 0.0)
        st = tr.fill.status(tr.t)
        self.assertTrue(st["on"] and st["ready"])
        self.assertGreater(st["lift"], 0.015)
        self.assertIn("floor_w", st)
        self.assertAlmostEqual(st["ref"]["w"], tr.floor(8.0) * 8.0, delta=10)


if __name__ == "__main__":
    unittest.main()
