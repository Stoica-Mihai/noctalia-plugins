"""Offline tests for nethome.py. Run: <msmart-ng python> -I -B test_nethome.py

Frames are real replies captured from the unit (msmart-ng 2026.7.0 debug log).
"""

import asyncio
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import nethome  # noqa: E402
from msmart.device.AC.command import Response  # noqa: E402

# state reply: power on, heat, target 30
STATE_HEAT_30 = bytes.fromhex("aa22ac00000000000302c0018e667f7f0000000000523300000000000000000000ed08")
# capabilities reply, which the unit sometimes repeats in answer to a state request
CAPABILITIES = bytes.fromhex("aa29ac00000000000303b5071202010113020101140201011502010116020101170201001a020101dedb")

CACHE = {"IP": "192.0.2.1", "ID": "10995116281900", "NAME": "test"}


def fake_device(*replies):
    """AC whose every send returns the next batch of raw frames; [] = no answer."""
    d = nethome.device(CACHE)
    batches = list(replies)
    sent = []

    async def send(cmd):
        sent.append(cmd)
        raw = batches.pop(0) if batches else []
        d._online = len(raw) > 0
        return [Response.construct(r) for r in raw]

    d._send_commands_get_responses = send
    d.sent = sent
    return d


def run(coro):
    return asyncio.run(coro)


class ReadState(unittest.TestCase):
    def test_state_frame_counts(self):
        d = fake_device([STATE_HEAT_30])
        self.assertTrue(run(nethome.read_state(d)))
        self.assertEqual(int(d.operational_mode), 4)
        self.assertEqual(d.target_temperature, 30.0)

    def test_stray_capabilities_reply_is_not_a_reading(self):
        d = fake_device([CAPABILITIES])
        self.assertFalse(run(nethome.read_state(d)))
        self.assertTrue(d.online)  # msmart's own flag is fooled

    def test_dead_connection_is_not_a_reading(self):
        d = fake_device([])
        self.assertFalse(run(nethome.read_state(d)))


class ApplySet(unittest.TestCase):
    def setUp(self):
        self._load = nethome.load_cache
        self._sleep = asyncio.sleep
        nethome.load_cache = lambda: CACHE

        async def no_sleep(_):
            pass
        nethome.asyncio.sleep = no_sleep

    def tearDown(self):
        nethome.load_cache = self._load
        nethome.asyncio.sleep = self._sleep

    def _apply(self, spec, d):
        nethome.device = lambda c: d
        try:
            return run(nethome.apply_set(spec))
        finally:
            nethome.device = type(self)._device

    _device = staticmethod(nethome.device)

    def test_target_change_keeps_mode_after_stray_reply(self):
        # capabilities, stray capabilities to the first refresh, real state, apply
        d = fake_device([CAPABILITIES], [CAPABILITIES], [STATE_HEAT_30], [STATE_HEAT_30])
        captured = {}

        async def send(cmd, orig=d._send_commands_get_responses):
            if type(cmd).__name__ == "SetStateCommand":
                captured["mode"] = int(cmd.operational_mode)
                captured["target"] = cmd.target_temperature
                captured["power"] = cmd.power_on
            return await orig(cmd)
        d._send_commands_get_responses = send

        self.assertEqual(self._apply("running=1,target_temperature=28", d), 0)
        self.assertEqual(captured, {"mode": 4, "target": 28.0, "power": True})

    def test_refuses_to_apply_without_a_state_frame(self):
        d = fake_device([CAPABILITIES], [CAPABILITIES], [], [CAPABILITIES])
        self.assertEqual(self._apply("running=1,target_temperature=28", d), 1)
        self.assertFalse(any(type(c).__name__ == "SetStateCommand" for c in d.sent))


if __name__ == "__main__":
    unittest.main(verbosity=2)
