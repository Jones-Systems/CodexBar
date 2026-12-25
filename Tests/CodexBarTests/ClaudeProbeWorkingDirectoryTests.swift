import Foundation
import Testing
@testable import CodexBarCore

struct ClaudeProbeWorkingDirectoryTests {
    @Test
    func `probe working directory disables deep link registration`() throws {
        let directory = try Self.makeTemporaryDirectory()

        try ClaudeStatusProbe.prepareProbeWorkingDirectory(at: directory)

        let settings = try Self.readSettings(from: directory)
        #expect(settings["disableDeepLinkRegistration"] as? String == "disable")
    }

    @Test
    func `probe working directory preserves existing local settings`() throws {
        let directory = try Self.makeTemporaryDirectory()
        let settingsURL = directory
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("settings.local.json")
        try FileManager.default.createDirectory(
            at: settingsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        let existing: [String: Any] = [
            "permissions": [
                "allow": ["Bash(*)"],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: existing)
        try data.write(to: settingsURL)

        try ClaudeStatusProbe.prepareProbeWorkingDirectory(at: directory)

        let settings = try Self.readSettings(from: directory)
        #expect(settings["disableDeepLinkRegistration"] as? String == "disable")
        let permissions = try #require(settings["permissions"] as? [String: Any])
        #expect(permissions["allow"] as? [String] == ["Bash(*)"])
    }

    @Test
    func `probe working directory overwrites invalid local settings`() throws {
        let directory = try Self.makeTemporaryDirectory()
        let settingsURL = directory
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("settings.local.json")
        try FileManager.default.createDirectory(
            at: settingsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try Data("{".utf8).write(to: settingsURL)

        try ClaudeStatusProbe.prepareProbeWorkingDirectory(at: directory)

        let settings = try Self.readSettings(from: directory)
        #expect(settings["disableDeepLinkRegistration"] as? String == "disable")
    }

    @Test
    func `unavailable probe folder falls back to a private folder that never starts a session`() throws {
        let root = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let usual = root.appendingPathComponent("ClaudeProbe", isDirectory: true)
        try ClaudeStatusProbe.$dedicatedProbeDirectoryOverrideForTesting.withValue(usual) {
            #expect(ClaudeStatusProbe.probeWorkingDirectoryURL() == usual)
            let isolated = try ClaudeCLISession.isolatedProbeWorkingDirectoryURL()
            #expect(isolated == usual)
            #expect(!ClaudeStatusProbe.isDedicatedProbeWorkingDirectory(root))
        }

        // A plain file in the path makes the usual folder impossible to create.
        let blocker = root.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        let unavailable = blocker.appendingPathComponent("ClaudeProbe", isDirectory: true)
        try ClaudeStatusProbe.$dedicatedProbeDirectoryOverrideForTesting.withValue(unavailable) {
            let fallback = ClaudeStatusProbe.preparedProbeWorkingDirectoryURL()
            #expect(fallback.lastPathComponent.hasPrefix("CodexBar-ClaudeProbe-"))
            #expect(fallback == ClaudeStatusProbe.probeWorkingDirectoryURL())
            let contents = try FileManager.default.contentsOfDirectory(atPath: fallback.path)
            let permissions = try Self.permissions(of: fallback)
            #expect(contents.isEmpty)
            #expect(permissions == 0o700)
            #expect(!ClaudeStatusProbe.isDedicatedProbeWorkingDirectory(fallback))
            #expect(throws: ClaudeCLISession.SessionError.self) {
                try ClaudeCLISession.isolatedProbeWorkingDirectoryURL()
            }
        }
    }

    @Test(arguments: [false, true])
    func `redirected probe paths are never trusted or prepared`(redirectParent: Bool) throws {
        let root = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("user-project", isDirectory: true)
        let parent = root.appendingPathComponent("CodexBar", isDirectory: true)
        let dedicated = parent.appendingPathComponent("ClaudeProbe", isDirectory: true)
        let target = redirectParent ? project.appendingPathComponent("ClaudeProbe", isDirectory: true) : project
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        if redirectParent {
            try FileManager.default.createSymbolicLink(atPath: parent.path, withDestinationPath: project.path)
        } else {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: dedicated.path, withDestinationPath: project.path)
        }
        ClaudeStatusProbe.$dedicatedProbeDirectoryOverrideForTesting.withValue(dedicated) {
            let prepared = ClaudeStatusProbe.preparedProbeWorkingDirectoryURL()
            #expect(!ClaudeStatusProbe.isDedicatedProbeWorkingDirectory(dedicated))
            #expect(prepared.lastPathComponent.hasPrefix("CodexBar-ClaudeProbe-"))
        }
        #expect(!FileManager.default.fileExists(atPath: target.appendingPathComponent(".claude").path))
    }

    @Test
    func `private folder is replaced once it is missing or no longer private`() throws {
        let root = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        var cached: URL?
        let missingParent = root.appendingPathComponent("missing", isDirectory: true)
        let failed = ClaudeStatusProbe.privateProbeDirectory(in: missingParent, cached: &cached)
        #expect(cached == nil)
        #expect(!FileManager.default.fileExists(atPath: failed.path))

        let first = ClaudeStatusProbe.privateProbeDirectory(in: root, cached: &cached)
        #expect(ClaudeStatusProbe.privateProbeDirectory(in: root, cached: &cached) == first)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: first.path)
        let second = ClaudeStatusProbe.privateProbeDirectory(in: root, cached: &cached)
        #expect(second != first)
        let permissions = try Self.permissions(of: second)
        #expect(permissions == 0o700)
    }

    @Test
    func `probe project directory name matches Claude Code encoding`() {
        let cases = [
            (
                "/Users/test/Library/Application Support/CodexBar/ClaudeProbe",
                "-Users-test-Library-Application-Support-CodexBar-ClaudeProbe"),
            (
                "/Users/test.name/t\u{00E9}st_under/Library/Application Support/CodexBar/ClaudeProbe",
                "-Users-test-name-t-st-under-Library-Application-Support-CodexBar-ClaudeProbe"),
            (
                "/Users/test/emoji_😀/ClaudeProbe",
                "-Users-test-emoji----ClaudeProbe"),
            (
                "/tmp/\(String(repeating: "segment_", count: 40))/ClaudeProbe",
                "-tmp-segment-segment-segment-segment-segment-segment-segment-segment-segment-segment-segment-" +
                    "segment-segment-segment-segment-segment-segment-segment-segment-segment-segment-segment-" +
                    "segment-segment-seg-x9mpdi"),
        ]

        for (path, expected) in cases {
            let directory = URL(fileURLWithPath: path)
            #expect(ClaudeProbeSessionArtifactCleaner.claudeProjectDirectoryName(for: directory) == expected)
        }
    }

    @Test
    func `cleanup removes only probe session jsonl artifacts`() throws {
        let probeDirectory = try Self.makeTemporaryDirectory()
        let claudeRoot = try Self.makeTemporaryDirectory()
        let projectsRoot = claudeRoot.appendingPathComponent("projects", isDirectory: true)
        let probeProject = projectsRoot
            .appendingPathComponent(
                ClaudeProbeSessionArtifactCleaner.claudeProjectDirectoryName(for: probeDirectory),
                isDirectory: true)
        let unrelatedProject = projectsRoot.appendingPathComponent("unrelated-project", isDirectory: true)
        try FileManager.default.createDirectory(at: probeProject, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelatedProject, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: probeDirectory)
            try? FileManager.default.removeItem(at: claudeRoot)
        }

        let probeSession = probeProject.appendingPathComponent("probe-session.jsonl")
        let probeNote = probeProject.appendingPathComponent("keep.txt")
        let unrelatedSession = unrelatedProject.appendingPathComponent("user-session.jsonl")
        try Data("{}\n".utf8).write(to: probeSession)
        try Data("keep".utf8).write(to: probeNote)
        try Data("{}\n".utf8).write(to: unrelatedSession)

        let removed = ClaudeProbeSessionArtifactCleaner.cleanupProbeSessionArtifacts(
            probeDirectory: probeDirectory,
            environment: ["CLAUDE_CONFIG_DIR": claudeRoot.path, "HOME": claudeRoot.path])

        #expect(removed.map(\.lastPathComponent) == ["probe-session.jsonl"])
        #expect(!FileManager.default.fileExists(atPath: probeSession.path))
        #expect(FileManager.default.fileExists(atPath: probeNote.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedSession.path))
    }

    @Test
    func `cleanup removes hashed long probe project artifacts`() throws {
        let probeDirectory = URL(fileURLWithPath: "/tmp/\(String(repeating: "segment_", count: 40))/ClaudeProbe")
        let claudeRoot = try Self.makeTemporaryDirectory()
        let projectsRoot = claudeRoot.appendingPathComponent("projects", isDirectory: true)
        let probeProject = projectsRoot
            .appendingPathComponent(
                ClaudeProbeSessionArtifactCleaner.claudeProjectDirectoryName(for: probeDirectory),
                isDirectory: true)
        try FileManager.default.createDirectory(at: probeProject, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: claudeRoot)
        }

        let probeSession = probeProject.appendingPathComponent("probe-session.jsonl")
        try Data("{}\n".utf8).write(to: probeSession)

        let removed = ClaudeProbeSessionArtifactCleaner.cleanupProbeSessionArtifacts(
            probeDirectory: probeDirectory,
            environment: ["CLAUDE_CONFIG_DIR": claudeRoot.path, "HOME": claudeRoot.path])

        #expect(removed.map(\.lastPathComponent) == ["probe-session.jsonl"])
        #expect(!FileManager.default.fileExists(atPath: probeSession.path))
    }

    @Test
    func `cleanup resolves one literal relative profile root like Claude`() throws {
        let probeDirectory = try Self.makeTemporaryDirectory()
        let homeDirectory = try Self.makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: probeDirectory)
            try? FileManager.default.removeItem(at: homeDirectory)
        }

        let relativeProfile = "profiles/team,a"
        let selectedRoot = probeDirectory.appendingPathComponent(relativeProfile, isDirectory: true)
        let defaultRoot = homeDirectory.appendingPathComponent(".claude", isDirectory: true)
        let projectDirectoryName = ClaudeProbeSessionArtifactCleaner.claudeProjectDirectoryName(
            for: probeDirectory)
        let selectedProject = selectedRoot
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(projectDirectoryName, isDirectory: true)
        let defaultProject = defaultRoot
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(projectDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: selectedProject, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: defaultProject, withIntermediateDirectories: true)

        let selectedTranscript = selectedProject.appendingPathComponent("selected.jsonl")
        let defaultTranscript = defaultProject.appendingPathComponent("default.jsonl")
        try Data("{}\n".utf8).write(to: selectedTranscript)
        try Data("{}\n".utf8).write(to: defaultTranscript)

        let removed = ClaudeProbeSessionArtifactCleaner.cleanupProbeSessionArtifacts(
            probeDirectory: probeDirectory,
            environment: ["CLAUDE_CONFIG_DIR": relativeProfile, "HOME": homeDirectory.path])

        #expect(removed.map(\.lastPathComponent) == ["selected.jsonl"])
        #expect(!FileManager.default.fileExists(atPath: selectedTranscript.path))
        #expect(FileManager.default.fileExists(atPath: defaultTranscript.path))
    }

    private static func makeTemporaryDirectory() throws -> URL {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func permissions(of directory: URL) throws -> Int? {
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue
    }

    private static func readSettings(from directory: URL) throws -> [String: Any] {
        let settingsURL = directory
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("settings.local.json")
        let data = try Data(contentsOf: settingsURL)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
