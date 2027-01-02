import Foundation
import Testing
@testable import CodexBarCore

/// Bounded default-suite subset of the synthetic LF-span investigation; no timing assertions.
private let jsonlSmallStrings = [
    "",
    "\n",
    "\n\n",
    "\r",
    "\r\n",
    "x\n",
    "{}",
    "{}\n",
    "[]",
    "[]\r\n\n{}",
    "{\"x\":\"a\\\"b\\\\c{[}]\"}",
    "{\"x\":\"a\\u1234\"}",
    "{\"x\":\"a\\u12",
    "{\"x\":\"abc\\",
    "{\"x\":[1,{\"y\":2}]}",
    "{}junk",
    "{]",
    "{{}}",
    "]}",
    "true",
    "tru",
    "false",
    "fals",
    "null",
    "nul",
    "true ",
    "truex",
    "0",
    "-",
    "-0",
    "12",
    "12 ",
    "1.",
    "1.2",
    "1e",
    "1e-",
    "1e+2",
    "1e2 ",
    "01",
    "\"str\"",
    "\"str",
    " \t\r",
    " \ttrue\r",
    "{\"u\":\"é🦞é\"}\r\n",
    "{}\n{\"partial\":",
    "\n[1]\nfalse\n3\n",
]
private let jsonlConfigurations = [(-1, -1), (0, 0), (1, 0), (0, 1), (2, 7), (7, 2), (Int.max, Int.max)]
private let jsonlChunkSizes = [262_143, 262_144, 262_145, 524_289]
private let jsonlEofSuffixes = ["{}", "\"ok\"", "true", "12", "12 ", "{", "\"open\\", "tru", "1e-"]

/// Yield between bounded batches so oracle scans share the executor without interrupting comparisons.
struct CostUsageJsonlDifferentialTests {
    @Test
    func `all short byte splits and persisted resumes match the frozen scalar scanner`() async throws {
        let fixture = try JsonlParityFixture()
        defer { fixture.remove() }
        let file = fixture.file
        let inputs = jsonlSmallStrings.map { Data($0.utf8) } + [
            Data([0, 255, 13, 10, 34, 255, 34]),
            Data([123, 10, 125, 10, 10, 0, 10]),
        ]
        for (i, data) in inputs.enumerated() {
            try data.write(to: file)
            for (maximum, prefix) in jsonlConfigurations {
                for split in 0...data.count {
                    let first = try fixture.compare("all-short-byte-splits: " + "\(i)/\(maximum)/\(prefix)/\(split)") {
                        fixture.run($0, file, maximum: maximum, prefix: prefix, budget: Int64(split))
                    }
                    if first.resume != nil || first.committed != Int64(data.count) {
                        _ = try fixture.compare("cross-version-resume: " + "\(i)/\(split)") {
                            fixture.run(
                                $0,
                                file,
                                offset: first.committed ?? 0,
                                maximum: maximum,
                                prefix: prefix,
                                resume: first.resume)
                        }
                    }
                }
            }
            for (maximum, prefix) in [(0, 0), (2, 7), (Int.max, Int.max)] {
                for budget: Int64 in [-1, Int64.min, Int64.max] {
                    _ = try fixture.compare("signed-budget-edges: " + "\(i)/\(maximum)/\(prefix)/\(budget)") {
                        fixture.run($0, file, maximum: maximum, prefix: prefix, budget: budget)
                    }
                }
            }
            for split in 0...data.count {
                let part = Data(data.prefix(split))
                try part.write(to: file)
                let first = try fixture.compare("append-initial-eof: " + "\(i)/\(split)") { variant in
                    fixture.run(variant, file, maximum: 7, prefix: 7)
                }
                if split < data.count {
                    try data.write(to: file)
                }
                _ = try fixture.compare("append-resume: " + "\(i)/\(split)") { variant in
                    fixture.run(
                        variant,
                        file,
                        offset: first.committed ?? 0,
                        maximum: 7,
                        prefix: 7,
                        resume: first.resume)
                }
            }
            try data.write(to: file)
            for offset in [-1, 0, 1, data.count, data.count + 7] {
                _ = try fixture.compare("offset-edges: " + "\(i)/\(offset)") { fixture.run(
                    $0,
                    file,
                    offset: Int64(offset)) }
            }
            if (i + 1).isMultiple(of: 16) {
                await Task.yield()
            }
        }
        // Preserve (64, 64) truncation/prefix boundary coverage on a line body exceeding 64 bytes.
        let boundary65 = Data((String(repeating: "x", count: 65) + "\n").utf8)
        try boundary65.write(to: file)
        for split in [0, 63, 64, 65, 66] {
            let first = try fixture.compare("boundary-64-64: \(split)") {
                fixture.run($0, file, maximum: 64, prefix: 64, budget: Int64(split))
            }
            if first.resume != nil || first.committed != Int64(boundary65.count) {
                _ = try fixture.compare("boundary-64-64-resume: \(split)") {
                    fixture.run(
                        $0,
                        file,
                        offset: first.committed ?? 0,
                        maximum: 64,
                        prefix: 64,
                        resume: first.resume)
                }
            }
        }
        print("JSONL differential comparisons: \(fixture.comparisons)")
    }

    @Test(arguments: jsonlChunkSizes)
    func `chunk thresholds cancellation and file mutations match the frozen scalar scanner`(
        length: Int) async throws
    {
        let fixture = try JsonlParityFixture()
        defer { fixture.remove() }
        let file = fixture.file
        let chunk = 256 * 1024
        var yieldCounter = 0
        func maybeYield() async {
            yieldCounter += 1
            if yieldCounter.isMultiple(of: 16) {
                await Task.yield()
            }
        }
        // The first LF falls immediately before, at, or after a read boundary.
        let text = "{\"body\":\""
            + String(repeating: "x", count: length - 12)
            + "\"}\r\n\n{\"next\":true}\n{\"partial\":\"\\u12"
        let data = Data(text.utf8)
        try data.write(to: file)
        let splits = Array(Set([chunk - 1, chunk, chunk + 1, data.count])).sorted()
        for (maximum, prefix) in [(524_288, 64), (64, 524_288), (0, 0)] {
            for split in splits {
                let first = try fixture
                    .compare("chunk-prefix-budget-edges: " + "\(length)/\(split)/\(maximum)/\(prefix)") {
                        fixture.run($0, file, maximum: maximum, prefix: prefix, budget: Int64(split))
                    }
                _ = try fixture.compare("chunk-cross-resume: " + "\(length)/\(split)") {
                    fixture.run(
                        $0,
                        file,
                        offset: first.committed ?? 0,
                        maximum: maximum,
                        prefix: prefix,
                        resume: first.resume)
                }
                await maybeYield()
            }
        }
        guard length == chunk - 1 || length == 2 * chunk + 1 else {
            print("JSONL differential comparisons: \(fixture.comparisons)")
            return
        }
        for stop in 1...4 {
            let first = try fixture.compare("should-stop-chunks: " + "\(length)/\(stop)") { fixture.run(
                $0,
                file,
                stopAt: stop) }
            _ = try fixture.compare("should-stop-resume: " + "\(length)/\(stop)") {
                fixture.run($0, file, offset: first.committed ?? 0, resume: first.resume)
            }
            await maybeYield()
        }
        _ = try fixture.compare("should-stop-after-line: " + "\(length)") { fixture.run(
            $0,
            file,
            stopAfterLine: true) }
        let normal = fixture.run(.scalar, file)
        let checkCount = normal.events.count(where: { $0.hasPrefix("check:") })
        for cancel in 1...(checkCount + 1) {
            _ = try fixture.compare("cancellation-every-callback: " + "\(length)/\(cancel)") { fixture.run(
                $0,
                file,
                cancelAt: cancel) }
            await maybeYield()
        }
        _ = try fixture.compare("cancellation-after-line: " + "\(length)") { fixture.run(
            $0,
            file,
            cancelAfterLine: true) }
        let partial = fixture.run(.scalar, file, prefix: 64, budget: Int64(chunk - 1))
        for replacement in [Data(), Data("{}\n".utf8), data.prefix(chunk + 2)] {
            try replacement.write(to: file)
            _ = try fixture.compare("truncate-between-resumes: " + "\(length)/\(replacement.count)") { variant in
                fixture.run(
                    variant,
                    file,
                    offset: partial.committed ?? 0,
                    prefix: 64,
                    resume: partial.resume)
            }
            await maybeYield()
        }
        // Active scan mutations are synthetic and occur at a known existing cancellation boundary.
        for mutation in ["append", "truncate"] {
            _ = try fixture.compare("mutation-during-scan: " + "\(length)/\(mutation)") { variant in
                try data.write(to: file)
                return fixture.run(variant, file, action: { check in
                    if check == 3 {
                        let handle = try FileHandle(forWritingTo: file)
                        defer { try? handle.close() }
                        if mutation == "append" {
                            try handle.seekToEnd()
                            try handle.write(contentsOf: Data("34\"}\n".utf8))
                        } else {
                            try handle.truncate(atOffset: 0)
                        }
                    }
                })
            }
            await maybeYield()
        }
        print("JSONL differential comparisons: \(fixture.comparisons)")
    }

    @Test(arguments: jsonlEofSuffixes)
    func `EOF stop precedence and file errors match the frozen scalar scanner`(
        suffix: String) throws
    {
        let fixture = try JsonlParityFixture()
        defer { fixture.remove() }
        let file = fixture.file
        let chunk = 256 * 1024
        if suffix == "{}" {
            for errorFile in [fixture.root.appendingPathComponent("does-not-exist.jsonl"), fixture.root] {
                let result = try fixture.compare("open-read-errors: " + errorFile.lastPathComponent) {
                    fixture.run($0, errorFile)
                }
                #expect(result.failure != nil)
            }
            try Data("{}".utf8).write(to: file)
            // Filesystems can reject Int64.max; preserve exact error/state parity rather than require success.
            _ = try fixture.compare("maximum-offset: Int64.max") { fixture.run(
                $0,
                file,
                offset: Int64.max,
                budget: 0) }
            let supportedOffset = try fixture.compare("supported-eof-offset") { fixture.run(
                $0,
                file,
                offset: 2,
                budget: 0) }
            #expect(supportedOffset.failure == nil)
            #expect(supportedOffset.committed == 2)
            #expect(supportedOffset.read == 2)
        }
        // Budget runs ending exactly at complete EOF, and time-stop precedence over EOF commit.
        // Cover all 9 suffixes while running the full 3x3 prefix/stop grid on both a complete ("{}")
        // and incomplete ("{") value (18 + 14 = 32 full-256 KiB comparisons).
        let fullGridSuffixes: Set = ["{}", "{"]
        let fullGridPairs: [(Int, Int?)] = [0, 64, chunk * 2].flatMap { prefix in
            [nil, 1, 2].map { (prefix, $0) }
        }
        let representativePairs: [(Int, Int?)] = [(chunk * 2, nil), (64, 1)]
        let data = Data((String(repeating: " ", count: chunk - 1) + suffix).utf8)
        try data.write(to: file)
        let pairs = fullGridSuffixes.contains(suffix) ? fullGridPairs : representativePairs
        for (prefix, stop) in pairs {
            _ = try fixture.compare("eof-budget-stop-precedence: " + suffix) {
                fixture.run(
                    $0,
                    file,
                    maximum: prefix,
                    prefix: prefix,
                    budget: Int64(data.count),
                    stopAt: stop)
            }
        }
        print("JSONL differential comparisons: \(fixture.comparisons)")
    }

    @Test
    func `unusual decoded checkpoints retain scalar checked operations`() async throws {
        let fixture = try JsonlParityFixture()
        defer { fixture.remove() }
        let file = fixture.file
        try Data("{".utf8).write(to: file)
        let seedState = try #require(fixture.run(.scalar, file).resume)
        var yieldCounter = 0
        func maybeYield() async {
            yieldCounter += 1
            if yieldCounter.isMultiple(of: 16) {
                await Task.yield()
            }
        }
        for depth in [Int.min, Int.min + 1, -1, 0, Int.max - 4, Int.max - 1, Int.max] {
            for suffix in ["x\n", "}x\n", "\n\nx\n"] {
                // Avoid intentionally crashing the baseline at Int.min minus one.
                if depth == Int.min, suffix.hasPrefix("}") { continue }
                var state = try #require(JSONSerialization.jsonObject(with: seedState) as? [String: Any])
                var tail = try #require(state["jsonTailState"] as? [String: Any])
                tail["containerDepth"] = depth
                state["jsonTailState"] = tail
                state["lineBytes"] = Int.max - 8
                state["truncated"] = true
                state["offset"] = 0
                let encoded = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
                try Data(suffix.utf8).write(to: file)
                _ = try fixture.compare("safe-integer-limit-codable-resumes: " + "\(depth)/\(suffix)") {
                    fixture.run($0, file, maximum: Int.max, prefix: 64, resume: encoded)
                }
                await maybeYield()
            }
        }
        for literal in ["trueLiteral", "falseLiteral", "nullLiteral"] {
            for matched in [-1, Int.min] {
                for started in [false, true] {
                    var state = try #require(JSONSerialization.jsonObject(with: seedState) as? [String: Any])
                    var tail = try #require(state["jsonTailState"] as? [String: Any])
                    tail["scalarState"] = [literal: ["_0": matched]]
                    tail["sawNonWhitespace"] = started
                    state["jsonTailState"] = tail
                    state["offset"] = 0
                    let encoded = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
                    try Data((started ? "\n" : " \tx\n").utf8).write(to: file)
                    let result = try fixture
                        .compare("safe-negative-literal-codable-resumes: " + "\(literal)/\(matched)/\(started)") {
                            fixture.run($0, file, resume: encoded)
                        }
                    #expect(result.failure == nil)
                    await maybeYield()
                }
            }
        }
        for negativeBytes in [-1, -2, -5, Int.min] {
            for suffix in ["ab\n\" \n{}", "\n\n[]", "xyz\n{}\ntrue ", " ", "\"}", "abc\n\"}"] {
                var state = try #require(JSONSerialization.jsonObject(with: seedState) as? [String: Any])
                state["lineBytes"] = negativeBytes
                state["offset"] = 0
                let encoded = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
                try Data(suffix.utf8).write(to: file)
                let result = try fixture
                    .compare("negative-line-byte-codable-resumes: " + "\(negativeBytes)/\(suffix)") {
                        fixture.run($0, file, resume: encoded)
                    }
                #expect(result.failure == nil)
                await maybeYield()
            }
        }
        print("JSONL differential comparisons: \(fixture.comparisons)")
    }
}
