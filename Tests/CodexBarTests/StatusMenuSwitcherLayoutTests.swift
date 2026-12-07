import AppKit
import CodexBarCore
import Testing
@testable import CodexBar

@MainActor
@Suite(.serialized)
struct StatusMenuSwitcherLayoutTests {
    @Test(arguments: [false, true])
    func `overview switcher segment matches provider segment height when quota bars are present`(
        allProviders: Bool) throws
    {
        let providers = allProviders ? UsageProvider.allCases : [.claude, .codex]
        let view = ProviderSwitcherView(
            providers: providers,
            selected: .overview,
            includesOverview: true,
            width: 300,
            showsIcons: true,
            iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
            weeklyRemainingProvider: { _ in 50 },
            onSelect: { _ in })
        view.updateConstraintsForSubtreeIfNeeded()
        view.layoutSubtreeIfNeeded()

        let frames = view._test_buttonFrames()
        #expect(frames.count == providers.count + 1)
        let overviewFrame = try #require(frames.first)

        for frame in frames.dropFirst() {
            #expect(frame.height == overviewFrame.height)
            #expect(frame.minY == overviewFrame.minY)
            #expect(frame.maxY == overviewFrame.maxY)
        }

        // The two-provider layout uses inline icons. The full provider list stacks icons over their titles.
        #expect(view._test_rowCount() == 1)
        #expect(view._test_rowHeight() == (allProviders ? 42 : 32))
        #expect(overviewFrame.height == view._test_rowHeight())
        let trackFrames = view._test_quotaIndicatorTrackFrames()
        #expect(trackFrames.count == providers.count)
        #expect(view._test_quotaIndicatorFillRatios() == Array(repeating: 0.5, count: providers.count))
        #expect(view._test_quotaIndicatorVisibility().allSatisfy { !$0.trackHidden && !$0.fillHidden })
        for (frame, trackFrame) in zip(frames.dropFirst(), trackFrames) {
            #expect(trackFrame.width > 0)
            #expect(trackFrame.height == 4)
            #expect(trackFrame.minX - frame.minX == 7)
            #expect(frame.maxX - trackFrame.maxX == 7)
            #expect(trackFrame.minY - frame.minY == 3)
            #expect(trackFrame.maxY <= frame.maxY)
        }
    }

    @Test
    func `quota bars do not offset inline switcher content`() throws {
        let view = ProviderSwitcherView(
            providers: [.codex, .claude],
            selected: .provider(.codex),
            includesOverview: true,
            width: 300,
            showsIcons: true,
            iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
            weeklyRemainingProvider: { provider in
                provider == .claude ? 50 : nil
            },
            onSelect: { _ in })
        view.updateConstraintsForSubtreeIfNeeded()
        view.layoutSubtreeIfNeeded()

        let buttonFrames = view._test_buttonFrames()
        let contentFrames = view._test_buttonContentFrames()
        let trackFrames = view._test_quotaIndicatorTrackFrames()
        #expect(buttonFrames.count == 3)
        #expect(contentFrames.count == 3)
        #expect(trackFrames.count == 1)
        #expect(view._test_rowHeight() == 32)

        let overviewFrame = try #require(buttonFrames.first)
        for (buttonFrame, contentFrame) in zip(buttonFrames, contentFrames) {
            let contentFrame = try #require(contentFrame)
            #expect(buttonFrame.minY == overviewFrame.minY)
            #expect(buttonFrame.maxY == overviewFrame.maxY)
            #expect(abs(contentFrame.midY - buttonFrame.height / 2) < 0.01)
        }

        let claudeButtonFrame = try #require(buttonFrames.last)
        let lastContentFrame: NSRect? = contentFrames.last.flatMap(\.self)
        let claudeContentFrame = try #require(lastContentFrame)
        let claudeTrackFrame = try #require(trackFrames.first)
        #expect(claudeContentFrame.minY + claudeButtonFrame.minY - claudeTrackFrame.maxY >= 1)
        #expect(claudeContentFrame.maxY <= claudeButtonFrame.height)
    }

    @Test(arguments: [false, true])
    func `stacked titles clear the quota track even with descenders on two lines`(multipleRows: Bool) throws {
        let view = ProviderSwitcherView(
            providers: [.codex, .claude, .antigravity],
            selected: .provider(.antigravity),
            includesOverview: true,
            width: multipleRows ? 100 : 300,
            showsIcons: true,
            iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
            weeklyRemainingProvider: { $0 == .antigravity ? 50 : nil },
            onSelect: { _ in })
        let button = try #require(view.subviews.compactMap { $0 as? StackedToggleButton }.first { $0.tag == 3 })
        if multipleRows {
            button.title = "Anti\ngravity"
            button.setAllowsTwoLineTitle(true)
        }
        view.layoutSubtreeIfNeeded()

        #expect(view._test_rowCount() == (multipleRows ? 4 : 1))
        #expect(button.frame.height == (multipleRows ? 52 : 42))
        let stack = try #require(button.subviews.compactMap { $0 as? NSStackView }.first)
        let title = try #require(stack.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
        let labelFrame = view.convert(title.bounds, from: title)
        let track = try #require(view._test_quotaIndicatorTrackFrames().first)
        #expect(labelFrame.minY - track.maxY >= 2)
        #expect(labelFrame.maxY <= button.frame.maxY)
        let oneLine = NSTextField(labelWithString: "gravity")
        oneLine.font = title.font
        #expect(title.bounds.height >= oneLine.intrinsicContentSize.height * (multipleRows ? 2 : 1) - 1)
    }

    @Test
    func `selection and hover restyle the pill and track in both appearances`() throws {
        var remaining: [UsageProvider: Double] = [.codex: 50]
        let view = ProviderSwitcherView(
            providers: [.codex, .claude],
            selected: .provider(.codex),
            includesOverview: false,
            width: 300,
            showsIcons: true,
            iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
            weeklyRemainingProvider: { remaining[$0] },
            onSelect: { _ in })
        let codex = try #require(view.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 0 })
        let claude = try #require(view.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 1 })
        let codexLayer = try #require(codex.layer)
        let claudeLayer = try #require(claude.layer)
        let codexTrack = try #require(codex.subviews.last?.layer)

        view.appearance = NSAppearance(named: .darkAqua)
        view._test_setHoveredButtonTag(1)
        try Self.expectRGB(codexLayer.backgroundColor, red: 58, green: 58, blue: 63)
        #expect(codexLayer.borderWidth == 1)
        try Self.expectRGB(codexLayer.borderColor, red: 255, green: 255, blue: 255, alpha: 0.15)
        #expect(codex.contentTintColor == .white)
        #expect(claudeLayer.backgroundColor != codexLayer.backgroundColor)
        let hover = try #require(claudeLayer.backgroundColor)
        #expect(abs(hover.alpha - 0.06) < 0.001)
        try Self.expectRGB(codexTrack.backgroundColor, red: 0, green: 0, blue: 0, alpha: 0.52)
        #expect(codexTrack.borderWidth == 0.5)
        try Self.expectRGB(codexTrack.borderColor, red: 255, green: 255, blue: 255, alpha: 0.12)

        view.updateSelection(.provider(.claude))
        #expect(codexLayer.borderWidth == 0)
        #expect(codexLayer.borderColor == nil)
        #expect(codexTrack.borderWidth == 0)
        #expect(codexTrack.borderColor == nil)
        try Self.expectRGB(codexTrack.backgroundColor, red: 255, green: 255, blue: 255, alpha: 0.18)

        view.appearance = NSAppearance(named: .aqua)
        view.viewDidChangeEffectiveAppearance()
        remaining[.claude] = 50
        view.updateQuotaIndicators()
        let claudeTrack = try #require(claude.subviews.last?.layer)
        try Self.expectRGB(claudeLayer.backgroundColor, red: 216, green: 216, blue: 222)
        #expect(claudeLayer.borderWidth == 1)
        try Self.expectRGB(claudeLayer.borderColor, red: 0, green: 0, blue: 0, alpha: 0.12)
        #expect(claude.contentTintColor == .labelColor)
        #expect(claudeTrack.borderWidth == 0.5)
        try Self.expectRGB(claudeTrack.backgroundColor, red: 0, green: 0, blue: 0, alpha: 0.22)
        try Self.expectRGB(claudeTrack.borderColor, red: 0, green: 0, blue: 0, alpha: 0.12)
        try Self.expectRGB(codexTrack.backgroundColor, red: 0, green: 0, blue: 0, alpha: 0.14)
        view.layoutSubtreeIfNeeded()
        #expect(view._test_quotaIndicatorFillFrames().map(\.height) == [4, 4])
    }

    private static func expectRGB(
        _ color: CGColor?,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        alpha: CGFloat = 1) throws
    {
        let cgColor = try #require(color)
        let rgb = try #require(NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB))
        #expect(abs(rgb.redComponent - red / 255) < 0.001)
        #expect(abs(rgb.greenComponent - green / 255) < 0.001)
        #expect(abs(rgb.blueComponent - blue / 255) < 0.001)
        #expect(abs(rgb.alphaComponent - alpha) < 0.001)
    }

    @Test
    func `integrated quota indicator selects its provider`() {
        let view = ProviderSwitcherView(
            providers: [.codex, .claude],
            selected: .provider(.codex),
            includesOverview: true,
            width: 300,
            showsIcons: true,
            iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
            weeklyRemainingProvider: { $0 == .claude ? 50 : nil },
            onSelect: { _ in })

        #expect(view._test_simulateRuntimeClickOnQuotaIndicator(buttonTag: 2))
    }

    @Test
    func `localized inline switcher titles fit without losing equal sizing`() throws {
        try CodexBarLocalizationOverride.$appLanguage.withValue("tr") {
            for width in stride(from: CGFloat(280), through: CGFloat(330), by: 1) {
                let view = ProviderSwitcherView(
                    providers: [.codex, .claude],
                    selected: .overview,
                    includesOverview: true,
                    width: width,
                    showsIcons: true,
                    iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
                    weeklyRemainingProvider: { _ in nil },
                    onSelect: { _ in })
                view.updateConstraintsForSubtreeIfNeeded()
                view.layoutSubtreeIfNeeded()

                let frames = view._test_buttonFrames()
                let desiredWidths = view._test_buttonDesiredWidths()
                #expect(frames.count == 3)
                #expect(desiredWidths.count == frames.count)
                let firstWidth = try #require(frames.first?.width)

                for (frame, desiredWidth) in zip(frames, desiredWidths) {
                    #expect(frame.width == firstWidth)
                    let minimalInsetAllowedWidth = floor((width - 12 - 2) / 3)
                    let evenMinimalInsetAllowedWidth = minimalInsetAllowedWidth
                        .truncatingRemainder(dividingBy: 2) == 0
                        ? minimalInsetAllowedWidth
                        : minimalInsetAllowedWidth - 1
                    let roundedDesiredWidth = ceil(desiredWidth)
                    let evenDesiredWidth = roundedDesiredWidth.truncatingRemainder(dividingBy: 2) == 0
                        ? roundedDesiredWidth
                        : roundedDesiredWidth + 1
                    if evenMinimalInsetAllowedWidth >= evenDesiredWidth {
                        #expect(frame.width >= desiredWidth)
                    }
                }
            }
        }
    }
}
