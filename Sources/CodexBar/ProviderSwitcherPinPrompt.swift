import AppKit
import CodexBarCore

/// The action a right-click reveals over the provider switcher.
///
/// AppKit refuses to open a second `NSMenu` while the status menu is tracking (`popUp` returns
/// false immediately), so the pin action is drawn inside the switcher instead of a context menu.
/// `ProviderSwitcherView` owns hit testing; this view only draws.
final class ProviderSwitcherPinPrompt: NSView {
    let provider: ProviderInstanceID
    let title: String
    /// The pin that clicking this prompt applies; nil removes the current pin.
    let resultingPin: ProviderInstanceID?
    private let label: NSTextField
    private let iconView: NSImageView

    init(provider: ProviderInstanceID, displayName: String, isPinned: Bool) {
        self.provider = provider
        self.resultingPin = isPinned ? nil : provider
        self.title = isPinned
            ? L("Unpin %@ from Menu Bar", displayName)
            : L("Pin %@ to Menu Bar", displayName)
        self.label = NSTextField(labelWithString: self.title)
        self.iconView = NSImageView()
        super.init(frame: .zero)

        self.wantsLayer = true
        self.layer?.cornerRadius = 6
        self.layer?.borderWidth = 1
        self.translatesAutoresizingMaskIntoConstraints = false

        self.iconView.image = NSImage(
            systemSymbolName: isPinned ? "pin.slash" : "pin",
            accessibilityDescription: nil)
        self.label.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        self.label.lineBreakMode = .byTruncatingTail
        self.label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [self.iconView, self.label])
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: self.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: self.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: self.trailingAnchor, constant: -8),
        ])
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.button)
        self.setAccessibilityLabel(self.title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func applyStyle(background: CGColor, rim: CGColor, textColor: NSColor) {
        self.layer?.backgroundColor = background
        self.layer?.borderColor = rim
        self.label.textColor = textColor
        self.iconView.contentTintColor = textColor
    }
}
