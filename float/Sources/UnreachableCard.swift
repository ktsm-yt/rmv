import AppKit

/// Sits in the middle of the window while the page cannot be reached.
final class UnreachableCard: NSBox {
    let button = NSButton(title: "再読み込み", target: nil, action: nil)
    private let reasonLabel = NSTextField(wrappingLabelWithString: "")

    var reason = "" {
        didSet { reasonLabel.stringValue = "理由: \(reason)・読み直し中" }
    }

    init() {
        super.init(frame: .zero)
        boxType = .custom
        cornerRadius = 10
        borderWidth = 2
        borderColor = .systemRed
        fillColor = .windowBackgroundColor

        let title = NSTextField(labelWithString: "rmv につながりません")
        title.font = .boldSystemFont(ofSize: 16)
        reasonLabel.textColor = .secondaryLabelColor
        reasonLabel.alignment = .center
        button.bezelColor = .controlAccentColor
        let stack = NSStackView(views: [title, reasonLabel, button])
        stack.orientation = .vertical
        stack.spacing = 10
        contentView = stack
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([ // NSBox does not size itself to its content.
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            reasonLabel.widthAnchor.constraint(equalToConstant: 210) // Fits the narrowest window (280).
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    static func reason(for error: Error) -> String {
        switch (error as? URLError)?.code {
        case .timedOut: return "時間切れ"
        case .cannotConnectToHost: return "開く先が動いていないか、届きません"
        case .cannotFindHost, .dnsLookupFailed: return "開く先の名前が見つかりません"
        case .notConnectedToInternet: return "ネットワークにつながっていません"
        case .networkConnectionLost: return "通信が途中で切れました"
        default: return error.localizedDescription
        }
    }
}
