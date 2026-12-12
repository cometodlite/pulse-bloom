import UIKit

/// 결과 화면에서 디스크 둘레에 떠오르는 수채화 물방울. 값 하나와 이름을 담는다.
final class ScoreBubble: UIView {
    /// 화면 크기에 맞춘 배율
    var fit: CGFloat = 1 {
        didSet { if shown { transform = resting } }
    }
    private var shown = true
    private var resting: CGAffineTransform { CGAffineTransform(scaleX: fit, y: fit) }

    init(name: String, value: String, color: UIColor, side: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "\(name) \(value)"

        let drop = UIImageView(image: Self.drop(color: color, side: side, seed: name))
        drop.center = CGPoint(x: side / 2, y: side / 2)
        addSubview(drop)
        layer.shadowColor = Theme.ink.cgColor
        layer.shadowOpacity = 0.1
        layer.shadowRadius = 7
        layer.shadowOffset = CGSize(width: 0, height: 4)
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath

        let text = UI.column([
            UI.label(value, size: side > 110 ? 27 : 22, weight: .semibold, serif: true),
            UI.label(name, size: side > 110 ? 11 : 10, weight: .bold, color: color.mixed(with: Theme.ink, 0.45)),
        ], spacing: 0)
        addSubview(text)
        text.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            text.centerXAnchor.constraint(equalTo: centerXAnchor),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.78),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 종이 위에 떨어진 물방울. 물감이 아래쪽과 가장자리로 밀려나고 가운데는 맑게 남는다.
    private static func drop(color: UIColor, side: CGFloat, seed: String) -> UIImage {
        let margin: CGFloat = 4
        let full = CGSize(width: side + margin * 2, height: side + margin * 2)
        return UIGraphicsImageRenderer(size: full).image { context in
            let cg = context.cgContext
            var random = Watercolor.Random("bubble-" + seed)
            let center = CGPoint(x: full.width / 2, y: full.height / 2), r = side / 2
            // 손으로 그린 듯 살짝 일그러진 동그라미
            func ring(_ radius: CGFloat) -> CGPath {
                let phase = random.range(0, 2 * .pi), wobble = random.range(0.008, 0.018)
                let path = CGMutablePath()
                path.addLines(between: (0..<72).map { index in
                    let angle = CGFloat(index) / 72 * 2 * .pi
                    let d = radius * (1 + wobble * sin(angle * 2 + phase) + wobble * 0.6 * sin(angle * 3 - phase))
                    return CGPoint(x: center.x + cos(angle) * d, y: center.y + sin(angle) * d)
                })
                path.closeSubpath()
                return path
            }
            let outline = ring(r * 0.97)
            cg.saveGState()
            cg.addPath(outline)
            cg.clip()
            Watercolor.paper.setFill()
            cg.fill(CGRect(origin: .zero, size: full))
            // 맑은 가운데에서 가장자리로 번지는 물
            if let wash = CGGradient(colorsSpace: nil, colors: [color.withAlphaComponent(0.03).cgColor,
                                                                color.withAlphaComponent(0.1).cgColor,
                                                                color.withAlphaComponent(0.34).cgColor] as CFArray,
                                     locations: [0, 0.55, 1]) {
                cg.drawRadialGradient(wash, startCenter: CGPoint(x: center.x - r * 0.15, y: center.y - r * 0.22),
                                      startRadius: 0, endCenter: center, endRadius: r, options: .drawsAfterEndLocation)
            }
            // 물감이 한 번 더 고인 두 군데. 글자가 있는 가운데까지는 오지 않는다.
            let start = random.range(0.2, 0.8) * .pi
            for (turn, size) in [(0, 0.5), (2.4, 0.36)] as [(CGFloat, CGFloat)] {
                Watercolor.blot(center: CGPoint(x: center.x + cos(start + turn) * r, y: center.y + sin(start + turn) * r),
                                radius: r * size, color: color, in: cg, random: &random, layers: 18, opacity: 0.012)
            }
            // 마르면서 가장자리에 짙게 고인 물감
            for (width, alpha) in [(r * 0.2, 0.07), (r * 0.1, 0.1), (3, 0.16)] as [(CGFloat, CGFloat)] {
                cg.addPath(ring(r * 0.97))
                cg.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
                cg.setLineWidth(width)
                cg.strokePath()
            }
            Watercolor.drawGrain(in: cg, rect: CGRect(origin: .zero, size: full), dark: true)
            cg.restoreGState()
            cg.addPath(outline)
            cg.setStrokeColor(color.withAlphaComponent(0.45).cgColor)
            cg.setLineWidth(1)
            cg.strokePath()
        }
    }

    func hide() {
        shown = false
        alpha = 0
    }

    /// `offset`만큼 떨어진 곳에서 작게 생겨나 제자리로 떠오른다. `delay`가 없으면 바로 보인다.
    func pop(from offset: CGPoint, delay: TimeInterval?) {
        shown = true
        guard let delay, !UIAccessibility.isReduceMotionEnabled else {
            alpha = 1
            transform = resting
            float()
            return
        }
        transform = CGAffineTransform(translationX: offset.x * fit, y: offset.y * fit).scaledBy(x: 0.1, y: 0.1)
        UIView.animate(withDuration: 0.15, delay: delay, options: .allowUserInteraction) { self.alpha = 1 }
        UIView.animate(withDuration: 0.7, delay: delay, usingSpringWithDamping: 0.6, initialSpringVelocity: 0,
                       options: .allowUserInteraction) { self.transform = self.resting }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard self?.window != nil else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        }
        float()
    }

    /// 톡 터지며 사라진다.
    func burst(delay: TimeInterval) {
        UIView.animate(withDuration: 0.22, delay: delay, options: .curveEaseOut) {
            self.transform = self.resting.scaledBy(x: 1.3, y: 1.3)
            self.alpha = 0
        }
    }

    /// 물에 뜬 듯 천천히 오르내린다. 버블마다 빠르기가 다르다.
    private func float() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let drift = CABasicAnimation(keyPath: "transform.translation.y")
        drift.fromValue = -2.5
        drift.toValue = 2.5
        drift.isAdditive = true
        drift.duration = 1.6 + Double.random(in: 0...0.9)
        drift.autoreverses = true
        drift.repeatCount = .infinity
        drift.isRemovedOnCompletion = false
        drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(drift, forKey: "float")
    }
}
