from __future__ import annotations

from dataclasses import replace
import unittest
from unittest.mock import Mock

import benchmark_smt as smt


class HostAffinityTests(unittest.TestCase):
    start = smt.Reading(10, 50, 1000, 10000, 200, 10000, 2000, 700)
    end = replace(start, worker_cycles=20, worker_run=60, utility_clock=800)
    wake = replace(end, sibling_clock=1000010000, sibling_switches=202, sibling_run=1010)

    def test_topology_is_not_an_adjacent_cpu_guess(self):
        self.assertEqual(smt.sibling_of({0: 0, 1: 1, 4: 0, 5: 1}, 1), 5)
        for topology in ({}, {1: 0}, {1: 0, 2: 0, 3: 0}):
            with self.assertRaises(ValueError):
                smt.sibling_of(topology, 1)

    def test_any_observed_sibling_activity_invalidates_the_pair(self):
        for key in ("sibling_clock", "sibling_switches", "sibling_user", "sibling_run", "sibling_utility"):
            with self.subTest(key=key):
                for delta in (-1, 1):
                    changed = replace(self.end, **{key: getattr(self.end, key) + delta})
                    self.assertTrue(smt.rejection(self.start, changed))
        self.assertTrue(smt.rejection(self.start, self.start))
        self.assertTrue(smt.rejection(self.start, replace(self.end, utility_clock=700)))
        self.assertFalse(smt.rejection(self.start, self.end))

    def test_idle_accounting_must_advance_and_cover_the_whole_window(self):
        self.assertFalse(smt.idle_witness(self.end, self.end, 100, 100))
        short = replace(self.end, sibling_clock=10021, sibling_run=1001, sibling_switches=201)
        self.assertTrue(smt.idle_witness(self.end, short, 2000, 100))
        self.assertFalse(smt.idle_witness(self.end, short, 2001, 100))
        self.assertFalse(smt.idle_witness(self.end, replace(short, sibling_run=999), 100, 100))

    def test_late_busy_time_cannot_be_charged_to_the_guarded_pair(self):
        self.assertFalse(smt.idle_witness(self.end, self.wake, 2000, 900))
        self.assertTrue(smt.idle_witness(self.end, self.wake, 2000, 1000))

    def test_retries_are_whole_pairs_in_the_same_order(self):
        busy = replace(self.end, sibling_switches=201)
        guard = smt.Guard(1, 5, Mock(side_effect=[self.start, busy, self.start, self.end, self.wake]))
        measure = Mock(side_effect=[(1, 2), (9, 8)])
        rows = []
        self.assertEqual(guard.pair(measure, rows.append, attempts=2), (9, 8))
        self.assertEqual([r["accepted"] for r in rows], [False, True])
        self.assertEqual([r["attempt"] for r in rows], [1, 2])
        self.assertEqual(measure.call_count, 2)

    def test_never_returns_results_without_an_idle_witness(self):
        guard = smt.Guard(1, 5, Mock(side_effect=[self.start, self.end]))
        rows = []
        with self.assertRaisesRegex(RuntimeError, "no uncontended pair"):
            guard.pair(lambda: 1, rows.append, witness_timeout=0)
        self.assertFalse(rows[0]["accepted"])

    def test_benchmark_and_counter_errors_are_not_retried(self):
        for failing in (True, False):
            with self.subTest(failing=failing):
                measure = Mock(side_effect=ValueError if failing else None)
                guard = smt.Guard(1, 5, Mock(side_effect=[self.start, ValueError]))
                record = Mock()
                with self.assertRaises(ValueError):
                    guard.pair(measure, record, attempts=2)
                measure.assert_called_once()
                record.assert_not_called()


if __name__ == "__main__":
    unittest.main()
