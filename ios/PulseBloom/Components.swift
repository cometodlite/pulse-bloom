import UIKit

enum UI {
    static func label(_ text: String = "", size: CGFloat, weight: UIFont.Weight = .regular,
                      color: UIColor = Theme.ink, alpha: CGFloat = 1, serif: Bool = false) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font(size: size, weight: weight, serif: serif)
        label.textColor = color.withAlphaComponent(alpha)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        return label
    }

    /// serif는 제목·숫자에 쓰는 붓글씨 같은 명조체 (New York)
    static func font(size: CGFloat, weight: UIFont.Weight, serif: Bool = false) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard serif, let descriptor = base.fontDescriptor.withDesign(.serif) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }

    enum ButtonStyle { case primary, secondary, plain }

    static func button(_ title: String, symbol: String? = nil, style: ButtonStyle,
                       action: @escaping () -> Void) -> UIButton {
        // A안: 바탕은 차분하게. 주 버튼은 먹색 캡슐, 보조 버튼은 흰 캡슐에 옅은 테두리.
        var config: UIButton.Configuration = style == .plain ? .plain() : .filled()
        switch style {
        case .primary:
            config.baseBackgroundColor = Theme.ink
            config.baseForegroundColor = Watercolor.paper
        case .secondary:
            config.background.backgroundColor = .white
            config.background.strokeColor = Theme.ink.withAlphaComponent(0.12)
            config.background.strokeWidth = 1
            config.baseForegroundColor = Theme.ink
        case .plain:
            config.baseForegroundColor = Theme.ink.withAlphaComponent(0.65)
        }
        if style != .plain {
            config.cornerStyle = .capsule
        }
        config.title = title
        if let symbol {
            config.image = UIImage(systemName: symbol)
            config.imagePadding = 8
            config.preferredSymbolConfigurationForImage = .init(pointSize: 14, weight: .bold)
        }
        let size: CGFloat = style == .plain ? 14 : 17
        config.titleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = UI.font(size: size, weight: style == .plain ? .semibold : .bold)
            if style == .primary { attributes.uiKit.kern = 1 }
            return attributes
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        if style != .plain {
            button.heightAnchor.constraint(equalToConstant: 54).isActive = true
        }
        return button
    }

    static func column(_ views: [UIView], spacing: CGFloat) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.spacing = spacing
        return stack
    }

    static func row(_ views: [UIView], spacing: CGFloat) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.spacing = spacing
        stack.distribution = .fillEqually
        return stack
    }
}
