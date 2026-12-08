#!/usr/bin/env python3

import unittest

import ci_nightly_dedupe as nightly


class NightlyDedupeTests(unittest.TestCase):
    SHA = "a" * 40

    def run_entry(self, **fields):
        return {"id": 1, "head_sha": self.SHA, "event": "schedule", "status": "completed",
                "conclusion": "success", **fields}

    def test_only_an_earlier_successful_nightly_of_the_same_sha_matches(self):
        self.assertIsNotNone(nightly.prior_success([self.run_entry()], self.SHA, "2"))
        for fields in ({"id": 2}, {"head_sha": "b" * 40}, {"event": "push"}, {"conclusion": "failure"},
                       {"status": "in_progress"}):
            with self.subTest(fields=fields):
                self.assertIsNone(nightly.prior_success([self.run_entry(**fields)], self.SHA, "2"))


if __name__ == "__main__":
    unittest.main()
