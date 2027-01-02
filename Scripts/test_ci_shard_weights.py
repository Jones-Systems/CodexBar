#!/usr/bin/env python3
"""Recorded-duration shard packing contracts; no Swift toolchain required."""

import json
from pathlib import Path
import random
import tempfile
import unittest

import ci_swift_test_by_suite as runner
import ci_swift_test_campaign as campaign


ORDINARY_SIZE = int(campaign.ORDINARY_GROUP_SIZE)
# Normal-profile CLI suites the full profile adds; they have no hosted recording.
FULL_ONLY_SELECTIONS = ["CodexBarTests.CLICacheTests", "CodexBarTests.CLIToonSnapshotTests",
                        "CodexBarTests.CLIUnificationGoldenTests", "CodexBarTests.ToonFormatterTests"]


def chunk(names, size):
    return [names[offset:offset + size] for offset in range(0, len(names), size)]


def shard_loads(groups, assignment, costs, shard_count):
    loads = [0] * shard_count
    for number, shard in enumerate(assignment):
        loads[shard] += costs[number]
    return loads


class RecordedWeightsTests(unittest.TestCase):
    def setUp(self):
        self.weights = campaign.load_shard_weights()
        self.assertIsNotNone(self.weights, "checked-in shard weights are missing")
        self.selections, self.overhead = self.weights
        # The recorded inventory is the hosted normal-profile selection list, which the
        # runner sorts and chunks exactly as here.
        self.inventory = sorted(self.selections)
        self.groups = chunk(self.inventory, ORDINARY_SIZE)

    def test_recording_covers_the_hosted_inventory(self):
        self.assertEqual(len(self.inventory), 714)
        self.assertEqual(len(self.groups), 30)
        self.assertTrue(all(campaign.selection_name(name if name.endswith("()") else name + "/t()") == name
                            for name in self.inventory))
        self.assertGreater(self.selections.get("CodexBarTests.ClaudeWatchdogTests", 0), 0)
        self.assertNotIn("CodexBarTests.CLIEntryTests", self.selections)
        self.assertTrue(set(FULL_ONLY_SELECTIONS).isdisjoint(self.selections))
        self.assertGreater(self.overhead, 0)

    def test_every_arm_is_a_complete_disjoint_order_preserving_partition(self):
        full = sorted(self.inventory + FULL_ONLY_SELECTIONS)
        for inventory in (self.inventory, full):
            for size in map(int, campaign.GROUP_SIZES):
                groups = chunk(inventory, size)
                for count in (1, 2, 3):
                    with self.subTest(size=size, count=count, selections=len(inventory)):
                        shards = [campaign.shard_partition(groups, index, count, self.weights)
                                  for index in range(count)]
                        selected = [tuple(group) for shard in shards for group in shard]
                        self.assertEqual(sorted(selected), sorted(map(tuple, groups)))
                        self.assertEqual(len(selected), len(set(selected)))
                        self.assertEqual(sorted(name for group in selected for name in group), inventory)
                        for shard in shards:
                            numbers = [groups.index(group) for group in shard]
                            self.assertEqual(numbers, sorted(numbers))

    def test_ordinary_shards_are_balanced_by_recorded_cost(self):
        costs = campaign.group_costs(self.groups, self.weights)
        round_robin = shard_loads(self.groups, [n % 2 for n in range(len(self.groups))], costs, 2)
        packed = shard_loads(self.groups, campaign.shard_assignment(self.groups, 2, self.weights), costs, 2)
        self.assertEqual(sum(round_robin), sum(packed))
        # Refreshed main recording: round-robin 324.025 s / 187.487 s, packed 255.904 s / 255.608 s.
        self.assertGreaterEqual(max(round_robin) - max(packed), 20_000)
        self.assertLessEqual(max(packed) - min(packed), 2_000)
        self.assertLessEqual(max(packed), sum(packed) / 2 + max(costs))

    def test_batching_keeps_three_consecutive_shard_groups_per_process(self):
        plan = campaign.resolve_plan("push")["include"]
        self.assertEqual({(item["group-size"], item["groups-per-process"], item["shard-count"]) for item in plan},
                         {(ORDINARY_SIZE, campaign.ORDINARY_GROUPS_PER_PROCESS, 2)})
        per_process = campaign.ORDINARY_GROUPS_PER_PROCESS
        for index in (0, 1):
            shard = campaign.shard_partition(self.groups, index, 2, self.weights)
            batches = chunk(shard, per_process)
            self.assertEqual([group for batch in batches for group in batch], shard)
            self.assertTrue(all(len(batch) == per_process for batch in batches[:-1]))
            for batch in batches:
                self.assertLessEqual(
                    sum(campaign.group_costs(batch, self.weights)),
                    campaign.group_timeout(campaign.ORDINARY_GROUP_SIZE) * len(batch) * 1000)

    def test_runner_and_campaign_verification_select_the_same_groups(self):
        selections = [[runner.TestSelection(name, "^" + name + "/") for name in group] for group in self.groups]
        for index in (0, 1):
            ran = runner.shard_groups(selections, index, 2, self.weights)
            verified = campaign.shard_partition(self.groups, index, 2, self.weights)
            self.assertEqual([[item.name for item in group] for group in ran], verified)
        self.assertEqual(runner.shard_groups(selections, None, None, self.weights), selections)
        with self.assertRaises(ValueError):
            runner.shard_groups(selections, 2, 2, self.weights)


class UnknownGroupTests(unittest.TestCase):
    WEIGHTS = ({"M.A": 9000, "M.B": 1000, "M.C": 1000, "M.D": 1000}, 100)

    def test_unrecorded_selections_fall_back_to_round_robin(self):
        groups = chunk([f"New.Suite{index:02}" for index in range(23)], 4)
        for weights in (None, self.WEIGHTS):
            for count in (1, 2, 3):
                self.assertEqual(campaign.shard_assignment(groups, count, weights),
                                 [number % count for number in range(len(groups))])

    def test_unknown_selection_costs_the_recorded_mean(self):
        # Mean of the recording is 3000 ms, so a new group weighs its size.
        groups = [["M.A"], ["M.B", "M.C"], ["New.X", "New.Y"], ["M.D"]]
        self.assertEqual(campaign.group_costs(groups, self.WEIGHTS), [9100, 2100, 6100, 1100])
        self.assertEqual(campaign.shard_assignment(groups, 2, self.WEIGHTS), [0, 1, 1, 1])

    def test_packing_is_deterministic_and_independent_of_recording_order(self):
        selections, overhead = campaign.load_shard_weights()
        names = sorted(selections) + ["New.Added", "New.Another", "Zed.New"]
        groups = chunk(sorted(names), ORDINARY_SIZE)
        expected = campaign.shard_assignment(groups, 2, (selections, overhead))
        shuffled = list(selections.items())
        for seed in range(5):
            random.Random(seed).shuffle(shuffled)
            self.assertEqual(campaign.shard_assignment(groups, 2, (dict(shuffled), overhead)), expected)

    def test_equal_costs_break_ties_by_group_then_shard(self):
        weights = ({"M.A": 5, "M.B": 5, "M.C": 5, "M.D": 5, "M.E": 5}, 0)
        groups = [["M.A"], ["M.B"], ["M.C"], ["M.D"], ["M.E"]]
        self.assertEqual(campaign.shard_assignment(groups, 2, weights), [0, 1, 0, 1, 0])
        self.assertEqual(campaign.shard_assignment([], 2, weights), [])

    def test_missing_file_disables_and_malformed_file_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "weights.json"
            self.assertIsNone(campaign.load_shard_weights(path))
            valid = {"schema": campaign.SHARD_WEIGHTS_SCHEMA, "group_overhead_milliseconds": 1,
                     "selection_milliseconds": {"M.A": 1}}
            path.write_text(json.dumps(valid))
            self.assertEqual(campaign.load_shard_weights(path), ({"M.A": 1}, 1))
            for broken in ([], {**valid, "schema": "other"}, {**valid, "selection_milliseconds": {}},
                           {**valid, "selection_milliseconds": {"M.A": 1.5}},
                           {**valid, "selection_milliseconds": {"M.A": -1}},
                           {**valid, "group_overhead_milliseconds": None}):
                path.write_text(json.dumps(broken))
                with self.subTest(broken=broken), self.assertRaises(ValueError):
                    campaign.load_shard_weights(path)
        with self.assertRaises(ValueError):
            campaign.shard_assignment([["M.A"]], 0, self.WEIGHTS)


if __name__ == "__main__":
    unittest.main()
