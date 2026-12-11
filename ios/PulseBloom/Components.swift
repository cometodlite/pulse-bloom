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
        // 버튼은 종이 위에 그은 붓 자국
        var config: UIButton.Configuration = style == .plain ? .plain() : .filled()
        switch style {
        case .primary:
            config.background.image = Watercolor.stroke(color: Theme.ink, seed: title)
            config.baseForegroundColor = Watercolor.paper
        case .secondary:
            config.background.image = Watercolor.stroke(color: Theme.ink, opacity: 0.1, seed: title)
            config.baseForegroundColor = Theme.ink
        case .plain:
            config.baseForegroundColor = Theme.ink.withAlphaComponent(0.65)
        }
        if style != .plain {
            config.background.imageContentMode = .scaleToFill
            config.background.backgroundColor = .clear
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
            attributes.font = UI.font(size: size, weight: .semibold, serif: true)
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
