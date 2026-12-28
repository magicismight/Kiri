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

    func prepareForDisplay() {
        guard case .checked(let result) = state else { return }
        if case .rateLimited(let until) = result, until > Date() { return }
        state = .idle
    }

    private var releasePage: URL? {
        switch state {
        case .checked(.available(_, let page)): page
        case .checked(.rateLimited): UpdateChecker.latestPage
        default: nil
        }
    }

    @objc private func performAction() {
        if let page = releasePage {
            open(page)
            return
        }
        guard task == nil else { return }
        state = .checking
        task = Task { [weak self, checker] in
            let result = await checker.check()
            self?.finish(result)
        }
    }

    private func finish(_ result: UpdateChecker.Result) {
        task = nil
        state = .checked(result)
        if case .rateLimited(let until) = result {
            Task { [weak self] in
                try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
                if self?.state == .checked(result) { self?.state = .idle }
            }
        }
    }

    func localize() {
        UILayout.orient(message)
        UILayout.orient(button)
        let title: String
        let installed = L10n.leftToRight("Kiri \(checker.installed)")
        switch state {
        case .idle, .checking:
            message.stringValue = installed
            title = state == .checking ? L("Checking…") : L("Check for updates")
        case .checked(.current):
            message.stringValue = L("No updates available")
            title = L("Check for updates")
        case .checked(.available(let version, _)):
            message.stringValue = L("%@ is available", L10n.leftToRight("Kiri \(version)"))
            title = L("View update")
        case .checked(.rateLimited(let until)):
            let time = until.formatted(.dateTime.hour().minute().second().locale(Locale(identifier: L10n.code)))
            message.stringValue = L("Check again after %@", time)
            title = L("View update")
        case .checked(.failed):
            message.stringValue = L("Couldn’t check for updates")
            title = L("Retry")
        }
        button.isEnabled = state != .checking
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: button.isEnabled ? NSColor.linkColor : NSColor.disabledControlTextColor,
        ])
        button.setAccessibilityLabel(title)
        button.setAccessibilityIdentifier(releasePage == nil ? "kiri.updates.check" : "kiri.updates.release")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let buttonWidth = ceil(button.attributedTitle.size().width) + 6
        let textWidth = max(1, width - buttonWidth - 12)
        let textHeight = message.wrappedHeight(width: textWidth)
        separator.frame = NSRect(x: 0, y: bounds.height - 1, width: width, height: 1)
        message.frame = UILayout.frame(
            NSRect(x: 0, y: round(bounds.midY - textHeight / 2), width: textWidth, height: textHeight), in: width)
        button.frame = UILayout.frame(
            NSRect(x: width - buttonWidth, y: bounds.midY - 12, width: buttonWidth, height: 24), in: width)
    }
}
