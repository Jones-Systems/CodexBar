#!/usr/bin/env python3

import unittest

import ci_nightly_dedupe as nightly


def job(name, conclusion="success"):
    return {"name": name, "conclusion": conclusion}


LINUX = [job("build-linux-musl-cli"), job("build-linux-cli (linux-x64, ubuntu-24.04)"),
         job("build-linux-cli (linux-arm64, ubuntu-24.04-arm)")]
SPLIT = [job("swift-build-macos"), job("swift-test-macos (0, 2)"), job("swift-test-macos (1, 2)")]


class NightlyDedupeTests(unittest.TestCase):
    SHA = "a" * 40

    def run_entry(self, **fields):
        return {"id": 1, "head_sha": self.SHA, "event": "schedule", "status": "completed",
                "conclusion": "success", **fields}

    def match(self, run, jobs=()):
        return nightly.prior_success([run], self.SHA, "2", lambda _: list(jobs))

    def test_only_an_earlier_successful_nightly_of_the_same_sha_matches(self):
        self.assertIsNotNone(self.match(self.run_entry()))
        for fields in ({"id": 2}, {"head_sha": "b" * 40}, {"event": "pull_request"}, {"conclusion": "failure"},
                       {"status": "in_progress"}):
            with self.subTest(fields=fields):
                self.assertIsNone(self.match(self.run_entry(**fields), SPLIT + LINUX))

    def test_push_run_counts_only_with_full_platform_coverage(self):
        push = self.run_entry(event="push")
        single = [job("swift-macos"), job("swift-build-macos", "skipped"), job("swift-test-macos", "skipped")]
        self.assertIsNotNone(self.match(push, SPLIT + [job("swift-macos", "skipped")] + LINUX))
        self.assertIsNotNone(self.match(push, single + LINUX))
        for jobs in (
            [job("swift-build-macos", "skipped"), job("swift-test-macos", "skipped")] + LINUX,  # macOS gated off
            SPLIT + LINUX[:2] + [job("build-linux-musl-cli", "skipped")],                    # musl gated off
            SPLIT[:2] + [job("swift-test-macos (1, 2)", "failure")] + LINUX,
            SPLIT + [job("swift-macos")] + LINUX,                                             # both routes
            SPLIT + LINUX[:2],                                                                # Linux job missing
            [],
        ):
            with self.subTest(jobs=[(item["name"], item["conclusion"]) for item in jobs]):
                self.assertIsNone(self.match(push, jobs))


if __name__ == "__main__":
    unittest.main()
