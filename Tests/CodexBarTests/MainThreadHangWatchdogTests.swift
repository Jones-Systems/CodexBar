import Foundation
import Testing
@testable import CodexBar

#if DEBUG
@Suite(.serialized)
struct MainThreadHangWatchdogTests {
    @MainActor
    @Test
    func `breadcrumb tracks nested activity`() {
        #expect(MainThreadActivityBreadcrumb.current == nil)
        MainThreadActivityBreadcrumb.push("outer")
        MainThreadActivityBreadcrumb.push("inner")
        #expect(MainThreadActivityBreadcrumb.current == "inner")
        MainThreadActivityBreadcrumb.pop()
        #expect(MainThreadActivityBreadcrumb.current == "outer")
        MainThreadActivityBreadcrumb.pop()
        #expect(MainThreadActivityBreadcrumb.current == nil)
    }

    @Test
    func `watchdog reports a breadcrumb for a delayed main thread response`() throws {
        let watchdog = MainThreadHangWatchdog(
            pingInterval: 0.01,
            tracePollInterval: 0.005,
            hangThreshold: 0.01,
            sampleThreshold: 60,
            sampleCooldown: 3600)

        let reported = OSAllocatedBox<[(TimeInterval, [String])]>([])
        watchdog.onHangForTesting = { duration, activities in
            reported.append((duration, activities))
        }

        MainThreadActivityBreadcrumb.push("testStall")
        watchdog.traceHangForTesting(responseDelay: 0.03)
        MainThreadActivityBreadcrumb.pop()

        let report = try #require(reported.get().first)
        #expect(report.1.contains("testStall"))
        #expect(report.0 >= 0.01)
    }

    @Test
    func `watchdog polling loop reports a delayed ping response`() {
        let pingScheduled = DispatchSemaphore(value: 0)
        let hangDetected = DispatchSemaphore(value: 0)
        let reported = DispatchSemaphore(value: 0)
        let pendingResponse = OSAllocatedBox<(@Sendable () -> Void)?>(nil)
        let watchdog = MainThreadHangWatchdog(
            pingInterval: 0.01,
            tracePollInterval: 0.005,
            hangThreshold: 0.02,
            sampleThreshold: 60,
            sampleCooldown: 3600,
            schedulePing: { response in
                pendingResponse.set(response)
                pingScheduled.signal()
            })
        watchdog.onHangForTesting = { _, _ in
            reported.signal()
        }
        watchdog.onHangDetectionForTesting = {
            hangDetected.signal()
        }

        watchdog.start()
        defer { watchdog.stop() }

        #expect(pingScheduled.wait(timeout: .now() + 10) == .success)
        #expect(hangDetected.wait(timeout: .now() + 10) == .success)
        pendingResponse.get()?()
        #expect(reported.wait(timeout: .now() + 10) == .success)
    }

    @Test
    func `sample capture cannot inflate reported hang duration`() throws {
        // The response is scheduled 15 ms after the sample attempt, so it lands while the fake
        // capture is still running. The duration is timestamped when the ping responds, so it
        // must stay far below the capture time. Shared macOS runners delayed the 15 ms response
        // to 0.13-0.17 s, so the capture is long and the bound sits halfway, which still
        // separates scheduler latency from counting the capture.
        let captureDuration: TimeInterval = 1.0
        let sampleRequested = OSAllocatedBox(false)
        let watchdog = MainThreadHangWatchdog(
            pingInterval: 0.01,
            tracePollInterval: 0.005,
            hangThreshold: 0.01,
            sampleThreshold: 0.01,
            sampleCooldown: 3600,
            sampleCaptureOverride: {
                sampleRequested.set(true)
                Thread.sleep(forTimeInterval: captureDuration)
                return "/tmp/codexbar-watchdog-test-sample.txt"
            })

        let reported = OSAllocatedBox<[(TimeInterval, [String])]>([])
        watchdog.onHangForTesting = { duration, activities in
            reported.append((duration, activities))
        }

        MainThreadActivityBreadcrumb.push("sampledStall")
        watchdog.traceHangForTesting(responseDelay: 0.015, waitForSampleAttempt: true)
        MainThreadActivityBreadcrumb.pop()

        let report = try #require(reported.get().first)
        #expect(sampleRequested.get())
        #expect(report.1.contains("sampledStall"))
        #expect(report.0 >= 0.01)
        #expect(report.0 < captureDuration / 2)
    }

    @Test
    func `failed sample capture is attempted once per hang`() {
        let attempts = OSAllocatedBox(0)
        let watchdog = MainThreadHangWatchdog(
            pingInterval: 0.01,
            tracePollInterval: 0.005,
            hangThreshold: 0.01,
            sampleThreshold: 0,
            sampleCooldown: 3600,
            sampleCaptureOverride: {
                attempts.withValue { $0 += 1 }
                return nil
            })

        watchdog.traceHangForTesting(responseDelay: 0.02, waitForSampleAttempt: true)

        #expect(attempts.get() == 1)
    }

    @Test
    func `missed sample window does not consume cooldown`() {
        let attempts = OSAllocatedBox(0)
        let watchdog = MainThreadHangWatchdog(
            pingInterval: 0.01,
            tracePollInterval: 0.005,
            hangThreshold: 0.01,
            sampleThreshold: 0.01,
            sampleCooldown: 3600,
            sampleCaptureOverride: {
                attempts.withValue { $0 += 1 }
                return nil
            })

        watchdog.traceHangForTesting(responseDelay: 0.02, responseBeforeTrace: true)
        #expect(attempts.get() == 0)

        watchdog.traceHangForTesting(responseDelay: 0.015, waitForSampleAttempt: true)
        #expect(attempts.get() == 1)
    }

    @Test
    func `cooldown blocked hang samples when cooldown expires`() {
        let attempts = OSAllocatedBox(0)
        let clockReads = OSAllocatedBox(0)
        let attempt1Reached = DispatchSemaphore(value: 0)
        let attempt2Reached = DispatchSemaphore(value: 0)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let watchdog = MainThreadHangWatchdog(
            pingInterval: 0.01,
            tracePollInterval: 0.005,
            hangThreshold: 0.01,
            sampleThreshold: 0,
            sampleCooldown: 60,
            now: {
                let read = clockReads.withValue { count -> Int in
                    count += 1
                    return count
                }
                switch read {
                case 1:
                    return baseDate
                case 2:
                    return baseDate.addingTimeInterval(1)
                default:
                    return baseDate.addingTimeInterval(61)
                }
            },
            sampleCaptureOverride: {
                let count = attempts.withValue { value -> Int in
                    value += 1
                    return value
                }
                if count == 1 {
                    attempt1Reached.signal()
                } else if count == 2 {
                    attempt2Reached.signal()
                }
                return nil
            })

        watchdog.traceHangForTesting(waitForResponseSignal: attempt1Reached)
        #expect(attempts.get() == 1)

        watchdog.traceHangForTesting(waitForResponseSignal: attempt2Reached)
        #expect(clockReads.get() == 3)
        #expect(attempts.get() == 2)
    }
}
#endif

private final class OSAllocatedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func set(_ newValue: T) {
        self.lock.lock()
        self.value = newValue
        self.lock.unlock()
    }

    func get() -> T {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.value
    }
}

extension OSAllocatedBox {
    func append<Element>(_ element: Element) where T == [Element] {
        self.lock.lock()
        self.value.append(element)
        self.lock.unlock()
    }

    @discardableResult
    func withValue<Result>(_ body: (inout T) -> Result) -> Result {
        self.lock.lock()
        defer { self.lock.unlock() }
        return body(&self.value)
    }
}
