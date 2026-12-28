import AppKit

@MainActor final class UpdateRow: NSView {
    enum State: Equatable {
        case idle, checking
        case checked(UpdateChecker.Result)
    }

    private let checker: UpdateChecker
    private let open: (URL) -> Void
    private let separator = NSBox()
    let message = NSTextField(wrappingLabelWithString: "")
    let button = NSButton()
    private(set) var task: Task<Void, Never>?
    var state: State = .idle {
        didSet { localize() }
    }

    init(checker: UpdateChecker = UpdateChecker(), open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.checker = checker
        self.open = open
        super.init(frame: .zero)
        separator.boxType = .separator
        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        message.setAccessibilityIdentifier("kiri.updates.status")
        button.target = self
        button.action = #selector(performAction)
        button.isBordered = false
        addSubview(separator)
        addSubview(message)
        addSubview(button)
        localize()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func performAction() {
        switch state {
        case .idle:
            state = .checking
            task = Task { [weak self, checker] in
                let result = await checker.check()
                self?.state = .checked(result)
                self?.task = nil
            }
        case .checked(.available(_, let page)):
            open(page)
        case .checking, .checked(.current), .checked(.failed):
            break
        }
    }

    func localize() {
        UILayout.orient(message)
        UILayout.orient(button)
        let installed = L10n.leftToRight("Kiri \(checker.installed)")
        var action: (title: String, id: String)?
        switch state {
        case .idle:
            message.stringValue = installed
            action = (L("Check for updates"), "kiri.updates.check")
        case .checking:
            message.stringValue = installed + " · " + L("Checking…")
        case .checked(.current):
            message.stringValue = installed + " · " + L("No updates available")
        case .checked(.failed):
            message.stringValue = installed + " · " + L("Couldn’t check for updates")
        case .checked(.available(let version, _)):
            message.stringValue = L("%@ is available", L10n.leftToRight("Kiri \(version)"))
            action = (L("View update"), "kiri.updates.release")
        }
        button.isHidden = action == nil
        button.isEnabled = action != nil
        if let action {
            button.attributedTitle = NSAttributedString(
                string: action.title, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.linkColor])
            button.setAccessibilityLabel(action.title)
            button.setAccessibilityIdentifier(action.id)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let buttonWidth = button.isHidden ? 0 : ceil(button.attributedTitle.size().width) + 6
        let textWidth = button.isHidden ? width : max(1, width - buttonWidth - 12)
        let textHeight = message.wrappedHeight(width: textWidth)
        separator.frame = NSRect(x: 0, y: bounds.height - 1, width: width, height: 1)
        message.frame = UILayout.frame(
            NSRect(x: 0, y: round(bounds.midY - textHeight / 2), width: textWidth, height: textHeight), in: width)
        button.frame = UILayout.frame(
            NSRect(x: width - buttonWidth, y: bounds.midY - 12, width: buttonWidth, height: 24), in: width)
    }
}
