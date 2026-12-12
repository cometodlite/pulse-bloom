import UIKit

/// 앱을 켤 때 한 번 나오는 인트로.
/// 종이 위로 물감 한 방울이 떨어져 꽃처럼 번지고, Aquarelle 글자가 왼쪽부터 써진 뒤
/// 글자는 상자 화면의 제목 자리로 올라가고 나머지는 걷힌다. 누르면 바로 건너뛴다.
final class IntroView: UIView {
    /// 인트로가 걷히고 나서 부른다.
    var onFinish: (() -> Void)?
    /// 글자가 마지막에 옮겨 갈 자리(이 뷰 좌표). 없으면 제자리에서 사라진다.
    var wordmarkTarget: CGRect?

    private let paper = PaperView()
    private let flower = UIView()
    private let halo = UIImageView()
    private let petals = UIImageView()
    private let core = UIImageView()
    private let drop = UIView()
    private let ripple = CAShapeLayer()
    private let wordmark = UILabel()
    private let wordMask = CAGradientLayer()
    private var started = false
    private var finished = false

    private static let bloom: CGFloat = 260
    private static let fontSize: CGFloat = 40
    /// BEGIN 곡들의 색 (상자와 같은 물감)
    private static let pigments: [UIColor] = [UIColor(hex: 0x6c9bd2), UIColor(hex: 0xe58fa6), UIColor(hex: 0x8fc7b5)]

    static func wordmarkFont(size: CGFloat) -> UIFont {
        let base = UI.font(size: size, weight: .semibold, serif: true)
        return base.fontDescriptor.withSymbolicTraits([.traitItalic, .traitBold])
            .map { UIFont(descriptor: $0, size: size) } ?? base
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        paper.frame = bounds
        paper.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(paper)

        let size = Self.bloom
        flower.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        addSubview(flower)
        for (image, layer) in [(Self.haloImage, halo), (Self.petalsImage, petals), (Self.coreImage, core)] {
            layer.image = image
            layer.frame = flower.bounds
            layer.alpha = 0
            flower.addSubview(layer)
        }

        ripple.fillColor = UIColor.clear.cgColor
        ripple.strokeColor = Self.pigments[0].mixed(with: Theme.ink, 0.25).withAlphaComponent(0.35).cgColor
        ripple.lineWidth = 1.5
        ripple.opacity = 0
        flower.layer.addSublayer(ripple)

        drop.bounds = CGRect(x: 0, y: 0, width: 12, height: 16)
        drop.layer.cornerRadius = 6
        drop.backgroundColor = Self.pigments[0].mixed(with: Theme.ink, 0.2)
        drop.alpha = 0
        addSubview(drop)

        wordmark.attributedText = NSAttributedString(
            string: "Aquarelle",
            attributes: [.kern: 1.3, .font: Self.wordmarkFont(size: Self.fontSize), .foregroundColor: Theme.ink])
        wordmark.sizeToFit()
        wordmark.bounds.size.width += 12   // 기울어진 끝 글자가 잘리지 않게
        wordmark.textAlignment = .center
        // 왼쪽부터 써지는 마스크: 불투명 → 투명 그라디언트를 오른쪽으로 민다
        wordMask.startPoint = CGPoint(x: 0, y: 0.5)
        wordMask.endPoint = CGPoint(x: 1, y: 0.5)
        wordMask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        wordMask.locations = [0, 0.8, 1]
        wordmark.layer.mask = wordMask
        addSubview(wordmark)

        isAccessibilityElement = true
        accessibilityLabel = "Aquarelle"
        accessibilityHint = "눌러서 건너뛰기"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(skip)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var bloomCenter: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY - 50) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !started else { return }
        flower.center = bloomCenter
        drop.center = CGPoint(x: bloomCenter.x, y: -20)
        wordmark.center = CGPoint(x: bounds.midX, y: bloomCenter.y + Self.bloom / 2 + 40)
        let w = wordmark.bounds.width
        wordMask.frame = CGRect(x: -w * 2.5, y: 0, width: w * 2.5, height: wordmark.bounds.height)
        ripple.path = UIBezierPath(ovalIn: CGRect(x: Self.bloom / 2 - 6, y: Self.bloom / 2 - 6,
                                                  width: 12, height: 12)).cgPath
    }

    // MARK: - 재생

    func play() {
        guard !started else { return }
        layoutIfNeeded()
        started = true
        if UIAccessibility.isReduceMotionEnabled {
            [halo, petals, core].forEach { $0.alpha = 1 }
            wordMask.frame.origin.x = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.finish(fast: false) }
            return
        }

        // 1. 물감 한 방울이 떨어진다
        let fall = 0.42
        drop.alpha = 1
        UIView.animate(withDuration: fall, delay: 0.15, options: [.curveEaseIn]) {
            self.drop.center = self.bloomCenter
            self.drop.transform = CGAffineTransform(scaleX: 0.85, y: 1.25)
        } completion: { _ in
            // 닿는 순간 납작하게 퍼지며 사라진다
            UIView.animate(withDuration: 0.16) {
                self.drop.transform = CGAffineTransform(scaleX: 2.4, y: 0.35)
                self.drop.alpha = 0
            }
        }
        let impact = 0.15 + fall

        // 2. 물결 한 겹
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.4
        grow.toValue = 14
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0.9, 0]
        fade.keyTimes = [0, 0.15, 1]
        let ring = CAAnimationGroup()
        ring.animations = [grow, fade]
        ring.duration = 0.9
        ring.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.beginTime = CACurrentMediaTime() + impact
        ring.fillMode = .backwards
        ripple.add(ring, forKey: "ripple")

        // 3. 꽃이 번진다: 가운데 → 꽃잎 → 바깥 번짐 순으로
        core.transform = CGAffineTransform(scaleX: 0.15, y: 0.15)
        petals.transform = CGAffineTransform(scaleX: 0.25, y: 0.25).rotated(by: -0.5)
        halo.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
        UIView.animate(withDuration: 0.6, delay: impact, usingSpringWithDamping: 0.75, initialSpringVelocity: 0) {
            self.core.alpha = 1
            self.core.transform = .identity
        }
        UIView.animate(withDuration: 1.1, delay: impact + 0.08, options: [.curveEaseOut]) {
            self.petals.alpha = 1
            self.petals.transform = .identity
        }
        UIView.animate(withDuration: 1.6, delay: impact + 0.2, options: [.curveEaseOut]) {
            self.halo.alpha = 1
            self.halo.transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
        }

        // 4. 글자가 왼쪽부터 써진다
        let write = CABasicAnimation(keyPath: "position.x")
        write.fromValue = wordMask.position.x
        write.toValue = wordMask.position.x + wordMask.bounds.width
        write.duration = 0.9
        write.beginTime = CACurrentMediaTime() + impact + 0.55
        write.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        write.fillMode = .backwards
        wordMask.position.x += wordMask.bounds.width
        wordMask.add(write, forKey: "write")

        // 5. 잠깐 머물렀다가 걷힌다
        DispatchQueue.main.asyncAfter(deadline: .now() + impact + 2.0) { [weak self] in
            self?.finish(fast: false)
        }
    }

    @objc private func skip() {
        guard started else { return }
        finish(fast: true)
    }

    private func finish(fast: Bool) {
        guard !finished else { return }
        finished = true
        isUserInteractionEnabled = false
        // 진행 중인 애니메이션을 지금 모습으로 멈춘다
        for view in [drop, core, petals, halo] {
            if let presentation = view.layer.presentation() {
                view.layer.transform = presentation.transform
                view.alpha = CGFloat(presentation.opacity)
            }
            view.layer.removeAllAnimations()
        }
        if let presentation = wordMask.presentation() { wordMask.position = presentation.position }
        wordMask.removeAllAnimations()

        let duration = fast ? 0.35 : 0.75
        // 글자 마스크는 다 보이게 풀어 둔다 (건너뛰었을 때 반쯤 써진 채로 올라가지 않게)
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration * 0.5)
        wordMask.frame.origin.x = 0   // 불투명한 부분이 글자 전체를 덮는 자리
        CATransaction.commit()

        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut]) {
            self.paper.alpha = 0
            self.flower.alpha = 0
            self.flower.transform = CGAffineTransform(scaleX: 1.12, y: 1.12)
            self.drop.alpha = 0
            if let target = self.wordmarkTarget {
                let scale = target.height / self.wordmark.bounds.height
                self.wordmark.center = CGPoint(x: target.midX, y: target.midY)
                self.wordmark.transform = CGAffineTransform(scaleX: scale, y: scale)
            } else {
                self.wordmark.alpha = 0
            }
        } completion: { _ in
            self.removeFromSuperview()
            self.onFinish?()
        }
    }

    // MARK: - 물감 그림 (한 번만 그린다)

    private static func render(_ draw: (CGContext, inout Watercolor.Random) -> Void, seed: String) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: bloom, height: bloom)).image { context in
            var random = Watercolor.Random(seed)
            draw(context.cgContext, &random)
        }
    }

    private static var center: CGPoint { CGPoint(x: bloom / 2, y: bloom / 2) }

    /// 바깥으로 옅게 번진 물
    private static let haloImage = render({ cg, random in
        for (index, color) in pigments.enumerated() {
            let angle = CGFloat(index) / 3 * 2 * .pi - .pi / 2
            let spot = CGPoint(x: center.x + cos(angle) * bloom * 0.12, y: center.y + sin(angle) * bloom * 0.12)
            Watercolor.blot(center: spot, radius: bloom * 0.3, color: color, in: cg, random: &random,
                            layers: 12, opacity: 0.028, edge: false)
        }
    }, seed: "intro-halo")

    /// 여섯 장 꽃잎. 세 가지 물감이 번갈아 든다.
    private static let petalsImage = render({ cg, random in
        let count = 6
        for index in 0..<count {
            let angle = CGFloat(index) / CGFloat(count) * 2 * .pi - .pi / 2
            let dir = CGPoint(x: cos(angle), y: sin(angle))
            let normal = CGPoint(x: -dir.y, y: dir.x)
            let mid = CGPoint(x: center.x + dir.x * bloom * 0.2, y: center.y + dir.y * bloom * 0.2)
            let along = bloom * 0.16, across = bloom * 0.095
            let sides = 12
            let shape = (0..<sides).map { step -> CGPoint in
                let t = CGFloat(step) / CGFloat(sides) * 2 * .pi
                // 바깥쪽이 둥글고 안쪽이 좁은 꽃잎
                let pinch = 0.55 + 0.45 * (1 + cos(t)) / 2
                let a = cos(t) * along, b = sin(t) * across * pinch
                return CGPoint(x: mid.x + dir.x * a + normal.x * b, y: mid.y + dir.y * a + normal.y * b)
            }
            Watercolor.paint(shape, color: pigments[index % pigments.count], in: cg, random: &random,
                             layers: 18, opacity: 0.06, spread: 0.32)
        }
    }, seed: "intro-petals")

    /// 꽃 가운데: 물감이 겹쳐 진해진 자리
    private static let coreImage = render({ cg, random in
        Watercolor.blot(center: center, radius: bloom * 0.085, color: pigments[1].mixed(with: pigments[0], 0.4),
                        in: cg, random: &random, layers: 16, opacity: 0.09)
        Watercolor.blot(center: center, radius: bloom * 0.03, color: Theme.ink, in: cg, random: &random,
                        layers: 10, opacity: 0.1, edge: false)
    }, seed: "intro-core")
}
