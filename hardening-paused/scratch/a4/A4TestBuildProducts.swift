import Foundation

enum TestBuildProducts {
    static func executableURL(named name: String) -> URL {
        Bundle.main.bundleURL.appendingPathComponent(name)
    }
}
