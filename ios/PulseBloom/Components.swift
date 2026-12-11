import UIKit

/// 화면 전체에 깔리는 세로 그라데이션
final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    func apply(_ theme: SongTheme, animated: Bool) {
        guard let gradient = layer as? CAGradientLayer else { return }
        let colors = [theme.top.cgColor, theme.bottom.cgColor]
        if animated {
            let fade = CABasicAnimation(keyPath: "colors")
            fade.fromValue = gradient.presentation()?.colors ?? gradient.colors
            fade.toValue = colors
            fade.duration = 0.4
            gradient.add(fade, forKey: "colors")
        }
        gradient.colors = colors
    }
}

enum UI {
    static func label(_ text: String = "", size: CGFloat, weight: UIFont.Weight = .regular,
                      color: UIColor = .white, alpha: CGFloat = 1, rounded: Bool = false) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font(size: size, weight: weight, rounded: rounded)
        label.textColor = color.withAlphaComponent(alpha)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        return label
    }

    static func font(size: CGFloat, weight: UIFont.Weight, rounded: Bool = false) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }

    enum ButtonStyle { case primary, secondary, plain }

    static func button(_ title: String, symbol: String? = nil, style: ButtonStyle,
                       action: @escaping () -> Void) -> UIButton {
        var config: UIButton.Configuration
        switch style {
        case .primary:
            config = .filled()
            config.baseBackgroundColor = .white
            config.baseForegroundColor = Theme.ink
        case .secondary:
            config = .filled()
            config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.12)
            config.baseForegroundColor = .white
        case .plain:
            config = .plain()
            config.baseForegroundColor = UIColor.white.withAlphaComponent(0.7)
        }
        config.title = title
        config.cornerStyle = .capsule
        if let symbol {
            config.image = UIImage(systemName: symbol)
            config.imagePadding = 8
            config.preferredSymbolConfigurationForImage = .init(pointSize: 14, weight: .bold)
        }
        let size: CGFloat = style == .plain ? 14 : 17
        config.titleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = UI.font(size: size, weight: .semibold, rounded: true)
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
