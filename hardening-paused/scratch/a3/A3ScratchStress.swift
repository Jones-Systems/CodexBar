#if os(Linux)
import Foundation
import Glibc
import Testing
@testable import CodexBarCore

private func openFDs() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd")) ?? []).count }
private func threads() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []).count }
private func childStates() -> [String: Int] {
    let me = getpid()
    var out: [String: Int] = [:]
    for e in (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? [] {
        guard let pid = Int32(e), let s = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8),
              let close = s.lastIndex(of: ")") else { continue }
        let f = s[s.index(after: close)...].split(separator: " ")
        if Int32(f[1]) == me || Int32(f[1]) == 1 { out[String(f[0]), default: 0] += 1 }
    }
    return out
}
private func say(_ s: String) { FileHandle.standardError.write(Data(("A3 " + s + "\n").utf8)) }

@Suite(.serialized)
struct A3ScratchStress {
    @Test
    func `short children`() async throws {
        let env = ProcessInfo.processInfo.environment
        for i in 0..<20 { _ = try await SubprocessRunner.run(binary: "/bin/echo", arguments: ["w\(i)"], environment: env, timeout: 5, label: "w") }
        try await Task.sleep(for: .milliseconds(500))
        let f0 = openFDs(), t0 = threads()
        let start = Date()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for w in 0..<16 {
                group.addTask {
                    for i in 0..<60 {
                        let r = try await SubprocessRunner.run(binary: "/bin/echo", arguments: ["\(w)-\(i)"], environment: env, timeout: 10, label: "s")
                        if r.stdout != "\(w)-\(i)\n" { say("BAD OUTPUT \(r.stdout)") }
                    }
                }
            }
            try await group.waitForAll()
        }
        let el = Date().timeIntervalSince(start)
        try await Task.sleep(for: .milliseconds(500))
        say("short 960 in \(el)s fds \(f0)->\(openFDs()) threads \(t0)->\(threads()) children \(childStates())")
    }

    @Test
    func `large output`() async throws {
        let start = Date()
        let r = try await SubprocessRunner.run(binary: "/bin/sh", arguments: ["-c", "head -c 60000000 /dev/zero | tr '\\0' 'x'; echo done >&2"], environment: ["PATH": "/usr/bin:/bin"], timeout: 20, label: "big")
        say("large \(r.stdout.utf8.count) err \(r.stderr) in \(Date().timeIntervalSince(start))")
        do {
            _ = try await SubprocessRunner.run(binary: "/bin/sh", arguments: ["-c", "yes"], environment: ["PATH": "/usr/bin:/bin"], timeout: 1, label: "yes")
        } catch { say("yes -> \(error) in \(Date().timeIntervalSince(start))") }
    }

    @Test
    func `ignores TERM and closes stdout`() async throws {
        for (name, script) in [
            ("ignoreTERM", "trap '' TERM; sleep 31 & sleep 31; sleep 31"),
            ("closeStdout", "exec 1>&- 2>&-; sleep 0.3; exit 3"),
            ("closeStdoutHang", "exec 1>&- 2>&-; sleep 31"),
            ("grandchildHolds", "(sleep 3; echo late) & echo hi"),
            ("setsidEscape", "setsid sleep 32 & sleep 32"),
        ] {
            let start = Date()
            do {
                let r = try await SubprocessRunner.run(binary: "/bin/sh", arguments: ["-c", script], environment: ["PATH": "/usr/bin:/bin"], timeout: 1, acceptsNonZeroExit: true, label: name)
                say("\(name) ok code \(r.exitCode) out \(r.stdout) in \(Date().timeIntervalSince(start))")
            } catch { say("\(name) err \(error) in \(Date().timeIntervalSince(start))") }
        }
        try await Task.sleep(for: .milliseconds(300))
        let ps = try await SubprocessRunner.run(binary: "/bin/sh", arguments: ["-c", "for p in /proc/[0-9]*; do tr '\\0' ' ' < $p/cmdline 2>/dev/null | grep -E '^sleep 3' ; done"], environment: ["PATH": "/usr/bin:/bin"], timeout: 5, acceptsNonZeroExit: true, label: "ps")
        say("left over: \(ps.stdout.replacingOccurrences(of: "\n", with: ";")) children \(childStates())")
    }

    @Test
    func `random cancellation`() async throws {
        try await Task.sleep(for: .milliseconds(500))
        let f0 = openFDs(), t0 = threads()
        await withTaskGroup(of: Void.self) { group in
            for w in 0..<8 {
                group.addTask {
                    for i in 0..<25 {
                        let t = Task { try await SubprocessRunner.run(binary: "/bin/sh", arguments: ["-c", "echo a; sleep 0.02; echo b"], environment: ["PATH": "/usr/bin:/bin"], timeout: 5, label: "c") }
                        try? await Task.sleep(for: .microseconds((w * 7919 + i * 104729) % 40000))
                        t.cancel()
                        _ = try? await t.value
                    }
                }
            }
        }
        try? await Task.sleep(for: .seconds(1))
        say("cancel fds \(f0)->\(openFDs()) threads \(t0)->\(threads()) children \(childStates())")
    }

    @Test
    func `shell command stress`() async throws {
        let shell = "/bin/sh"
        for _ in 0..<5 { _ = ShellCommandLocator.test_runShellCommand(shell: shell, arguments: ["-c", "echo x"], timeout: 5) }
        try await Task.sleep(for: .milliseconds(500))
        let f0 = openFDs(), t0 = threads()
        let start = Date()
        let bad = LockedInt()
        await withTaskGroup(of: Void.self) { group in
            for w in 0..<6 {
                group.addTask {
                    await withCheckedContinuation { c in
                        Thread.detachNewThread {
                            for i in 0..<250 {
                                let d = ShellCommandLocator.test_runShellCommand(shell: shell, arguments: ["-c", "echo \(w)-\(i); echo err >&2"], timeout: 5)
                                if d.map({ String(decoding: $0, as: UTF8.self) }) != "\(w)-\(i)\n" { bad.add() }
                            }
                            c.resume()
                        }
                    }
                }
            }
        }
        let el = Date().timeIntervalSince(start)
        try await Task.sleep(for: .milliseconds(500))
        say("shell 1500 in \(el) bad \(bad.value) fds \(f0)->\(openFDs()) threads \(t0)->\(threads()) children \(childStates())")
    }

    @Test
    func `tty stress`() async throws {
        let f0 = openFDs(), t0 = threads()
        let start = Date()
        var bad = 0
        for i in 0..<30 {
            var o = TTYCommandRunner.Options(timeout: 5, initialDelay: 0.0)
            o.returnOnEmptyProcessExit = true
            do {
                let r = try TTYCommandRunner().run(binary: "/bin/sh", send: "", options: { var x = o; x.extraArgs = ["-c", "echo hi\(i)"]; return x }())
                if !r.text.contains("hi\(i)") { bad += 1 }
            } catch { bad += 1; say("tty \(error)") }
        }
        try await Task.sleep(for: .milliseconds(500))
        say("tty 30 in \(Date().timeIntervalSince(start)) bad \(bad) fds \(f0)->\(openFDs()) threads \(t0)->\(threads()) children \(childStates())")
    }
}

private final class LockedInt: @unchecked Sendable {
    private let l = NSLock(); private var v = 0
    func add() { self.l.withLock { self.v += 1 } }
    var value: Int { self.l.withLock { self.v } }
}
#endif
