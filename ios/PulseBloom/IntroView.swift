import UIKit

/// 앱을 켤 때 한 번 나오는 인트로.
/// 종이 위로 떨어진 물감 한 방울이 번져 종이 디스크가 되고, 라벨에 꽃이 핀 디스크가
/// 피아노 음을 펼치며 한 바퀴 돈다. 마지막 화음에 Aquarelle 글자가 써지면
/// 글자는 상자 화면의 제목 자리로, 디스크는 상자 속으로 들어간다. 누르면 바로 건너뛴다.
final class IntroView: UIView {
    /// 인트로가 걷히기 시작할 때 부른다. 디스크를 상자에 넘길 예정이면 true.
    var onLeave: ((Bool) -> Void)?
    /// 다 걷히면 부른다. 상자에 넣을 디스크를 넘긴다 (건너뛰었으면 nil).
    var onFinish: ((UIView?) -> Void)?
    /// 글자가 마지막에 옮겨 갈 자리(이 뷰 좌표). 없으면 제자리에서 사라진다.
    var wordmarkTarget: CGRect?
    /// 디스크가 상자에 들어가기 직전에 멈출 자리(이 뷰 좌표)
    var discTarget: CGPoint?

    private let paper = PaperView()
    private let halo = UIImageView(image: IntroView.haloImage)
    /// 그림자를 가진 디스크. 안의 `rotor`만 돈다.
    private let disc = UIView()
    private let rotor = UIView()
    /// 아직 마르지 않은 물감. 번지며 옅어진다.
    private let wet = UIView()
    private let petals = UIImageView(image: IntroView.petalsImage)
    private let core = UIImageView(image: IntroView.coreImage)
    private let spread = CALayer()
    private let drop = UIView()
    private let ripple = CAShapeLayer()
    private let wordmark = UILabel()
    private let wordMask = CAGradientLayer()
    private var cues: [DispatchWorkItem] = []
    private var started = false
    private var finished = false

    private static let side: CGFloat = 244
    private static let flower: CGFloat = 124
    private static let boxScale: CGFloat = 0.62
    private static let fontSize: CGFloat = 40
    /// BEGIN 곡들의 색 (상자와 같은 물감)
    private static let pigments: [UIColor] = [UIColor(hex: 0x6c9bd2), UIColor(hex: 0xe58fa6), UIColor(hex: 0x8fc7b5)]

    /// 장면이 시작하는 때 (초)
    private enum Cue {
        static let fall = 0.1
        static let impact = 0.5
        static let spin = 0.9
        static let firstNote = 1.0
        static let noteGap = 0.27
        static let chord = 2.4
        static let leave = 3.6
    }

    static func wordmarkFont(size: CGFloat) -> UIFont {
        let base = UI.font(size: size, weight: .semibold, serif: true)
        return base.fontDescriptor.withSymbolicTraits([.traitItalic, .traitBold])
            .map { UIFont(descriptor: $0, size: size) } ?? base
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        DiscSound.shared.prepare()
        paper.frame = bounds
        paper.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(paper)

        let side = Self.side, middle = CGPoint(x: side / 2, y: side / 2)
        halo.bounds = CGRect(x: 0, y: 0, width: side * 1.6, height: side * 1.6)
        halo.alpha = 0
        addSubview(halo)

        ripple.fillColor = UIColor.clear.cgColor
        ripple.strokeColor = Self.pigments[0].mixed(with: Theme.ink, 0.25).withAlphaComponent(0.35).cgColor
        ripple.lineWidth = 1.5
        ripple.opacity = 0
        ripple.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
        ripple.path = UIBezierPath(ovalIn: ripple.bounds).cgPath
        layer.addSublayer(ripple)

        disc.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        disc.layer.shadowPath = UIBezierPath(ovalIn: disc.bounds.insetBy(dx: 3, dy: 3)).cgPath
        disc.layer.shadowColor = Theme.ink.cgColor
        disc.layer.shadowRadius = 14
        disc.layer.shadowOffset = CGSize(width: 0, height: 7)
        disc.layer.shadowOpacity = 0.16
        disc.isHidden = true
        addSubview(disc)
        rotor.frame = disc.bounds
        rotor.layer.contents = Self.discImage.cgImage
        disc.addSubview(rotor)
        wet.frame = rotor.bounds.insetBy(dx: 3, dy: 3)
        wet.layer.cornerRadius = wet.bounds.width / 2
        wet.backgroundColor = Self.pigments[0]
        wet.alpha = 0
        rotor.addSubview(wet)
        for part in [petals, core] {
            part.bounds = CGRect(x: 0, y: 0, width: Self.flower, height: Self.flower)
            part.center = middle
            rotor.addSubview(part)
        }
        let hole = UIView(frame: CGRect(x: middle.x - 4.5, y: middle.y - 4.5, width: 9, height: 9))
        hole.backgroundColor = Watercolor.paper
        hole.layer.cornerRadius = 4.5
        hole.layer.borderWidth = 1
        hole.layer.borderColor = Theme.ink.withAlphaComponent(0.25).cgColor
        rotor.addSubview(hole)

        // 물감이 번지는 모양. 다 번지면 디스크보다 커져서 가위로 오린 둥근 테두리가 드러난다.
        spread.contents = Self.spreadImage.cgImage
        spread.bounds = CGRect(x: 0, y: 0, width: side * 1.9, height: side * 1.9)
        spread.position = middle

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
        // 제목 자리로 올라갈 때 디스크 뒤로 지나간다
        insertSubview(wordmark, belowSubview: disc)

        isAccessibilityElement = true
        accessibilityLabel = "Aquarelle"
        accessibilityHint = "눌러서 건너뛰기"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(skip)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var discCenter: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY - 50) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !started else { return }
        disc.center = discCenter
        halo.center = discCenter
        ripple.position = discCenter
        drop.center = CGPoint(x: discCenter.x, y: -20)
        wordmark.center = CGPoint(x: bounds.midX, y: discCenter.y + Self.side / 2 + 52)
        let w = wordmark.bounds.width
        wordMask.frame = CGRect(x: -w * 2.5, y: 0, width: w * 2.5, height: wordmark.bounds.height)
    }

    // MARK: - 재생

    private func at(_ time: Double, _ action: @escaping () -> Void) {
        let cue = DispatchWorkItem(block: action)
        cues.append(cue)
        DispatchQueue.main.asyncAfter(deadline: .now() + time, execute: cue)
    }

    func play() {
        guard !started else { return }
        layoutIfNeeded()
        started = true
        if UIAccessibility.isReduceMotionEnabled {
            disc.isHidden = false
            halo.alpha = 1
            wordMask.frame.origin.x = 0
            at(0.3) { DiscSound.shared.introChord() }
            at(1.6) { [weak self] in self?.fadeAway(0.5) }
            return
        }
        let now = CACurrentMediaTime()

        // 1. 물감 한 방울이 떨어진다
        drop.alpha = 1
        UIView.animate(withDuration: Cue.impact - Cue.fall, delay: Cue.fall, options: [.curveEaseIn]) {
            self.drop.center = self.discCenter
            self.drop.transform = CGAffineTransform(scaleX: 0.85, y: 1.25)
        } completion: { _ in
            // 닿는 순간 납작하게 퍼지며 사라진다
            UIView.animate(withDuration: 0.16) {
                self.drop.transform = CGAffineTransform(scaleX: 2.4, y: 0.35)
                self.drop.alpha = 0
            }
        }

        // 2. 물결 한 겹
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = 28
        let thin = CABasicAnimation(keyPath: "lineWidth")
        thin.fromValue = 0.9
        thin.toValue = 0.04
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0.9, 0]
        fade.keyTimes = [0, 0.15, 1]
        let ring = CAAnimationGroup()
        ring.animations = [grow, thin, fade]
        ring.duration = 1.0
        ring.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.beginTime = now + Cue.impact
        ripple.add(ring, forKey: "ripple")

        // 3. 닿은 자리에서 물감이 번져 종이 디스크가 된다
        at(Cue.impact) { [weak self] in
            DiscSound.shared.introDrop()
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            self?.bloom()
        }

        // 4. 디스크가 한 바퀴 돌며 음을 하나씩 펼친다
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * CGFloat.pi
        spin.duration = Cue.leave - Cue.spin
        spin.beginTime = now + Cue.spin
        spin.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.25, 1)
        rotor.layer.add(spin, forKey: "spin")
        for index in 0..<DiscSound.introSteps {
            at(Cue.firstNote + Double(index) * Cue.noteGap) { DiscSound.shared.introStep(index) }
        }

        // 5. 화음과 함께 글자가 왼쪽부터 써진다
        at(Cue.chord) { DiscSound.shared.introChord() }
        let write = CABasicAnimation(keyPath: "position.x")
        write.fromValue = wordMask.position.x
        write.toValue = wordMask.position.x + wordMask.bounds.width
        write.duration = 0.85
        write.beginTime = now + Cue.chord
        write.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        write.fillMode = .backwards
        wordMask.position.x += wordMask.bounds.width
        wordMask.add(write, forKey: "write")

        // 6. 상자 화면으로 넘어간다
        at(Cue.leave) { [weak self] in self?.handOver() }
    }

    private func bloom() {
        disc.isHidden = false
        rotor.layer.mask = spread
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.rotor.layer.mask = nil }
        let soak = CABasicAnimation(keyPath: "transform.scale")
        soak.fromValue = 0.04
        soak.toValue = 1
        soak.duration = 0.85
        soak.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.4, 1)
        spread.add(soak, forKey: "soak")
        CATransaction.commit()
        // 종이가 다 드러날 때쯤 바닥에서 살짝 떠오른다
        let lift = CABasicAnimation(keyPath: "shadowOpacity")
        lift.fromValue = 0
        lift.duration = 0.5
        lift.beginTime = CACurrentMediaTime() + 0.5
        lift.fillMode = .backwards
        disc.layer.add(lift, forKey: "lift")

        wet.alpha = 0.75
        UIView.animate(withDuration: 1.0, delay: 0.1, options: [.curveEaseOut]) { self.wet.alpha = 0 }
        core.alpha = 0
        core.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
        petals.alpha = 0
        petals.transform = CGAffineTransform(rotationAngle: -0.6).scaledBy(x: 0.2, y: 0.2)
        UIView.animate(withDuration: 0.7, delay: 0.35, usingSpringWithDamping: 0.75, initialSpringVelocity: 0) {
            self.core.alpha = 1
            self.core.transform = .identity
        }
        UIView.animate(withDuration: 1.2, delay: 0.45, options: [.curveEaseOut]) {
            self.petals.alpha = 1
            self.petals.transform = .identity
        }
        UIView.animate(withDuration: 1.8, delay: 0.3, options: [.curveEaseOut]) { self.halo.alpha = 1 }
    }

    // MARK: - 걷히기

    @objc private func skip() {
        guard started else { return }
        fadeAway(0.35)
    }

    /// 앱이 뒤로 갔다. 소리도 장면도 바로 끝낸다.
    func cut() {
        guard started, leave(withDisc: false, music: false) else { return }
        done(nil)
    }

    /// 한 번만 걷힌다. 이미 걷히는 중이면 false.
    private func leave(withDisc: Bool, music: Bool = true) -> Bool {
        guard !finished else { return false }
        finished = true
        isUserInteractionEnabled = false
        cues.forEach { $0.cancel() }
        cues = []
        DiscSound.shared.release()
        if music { onLeave?(withDisc) }
        return true
    }

    private func done(_ disc: UIView?) {
        onFinish?(disc)
        removeFromSuperview()
    }

    /// 글자는 제목 자리로, 디스크는 상자 바로 위로 옮긴 뒤 넘긴다.
    private func handOver() {
        guard let target = discTarget else { return fadeAway(0.6) }
        guard leave(withDisc: true) else { return }
        UIView.animate(withDuration: 0.3) {
            self.halo.alpha = 0
        }
        UIView.animate(withDuration: 0.6, delay: 0, options: [.curveEaseInOut]) {
            self.paper.alpha = 0
            self.disc.center = target
            self.disc.transform = CGAffineTransform(scaleX: Self.boxScale, y: Self.boxScale)
            self.settleWordmark()
        } completion: { _ in self.done(self.disc) }
    }

    /// 건너뛰었을 때: 지금 모습 그대로 옅어진다.
    private func fadeAway(_ duration: Double) {
        guard leave(withDisc: false) else { return }
        // 글자 마스크는 다 보이게 풀어 둔다 (반쯤 써진 채로 올라가지 않게)
        if let presentation = wordMask.presentation() { wordMask.position = presentation.position }
        wordMask.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration * 0.5)
        wordMask.frame.origin.x = 0
        CATransaction.commit()
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut]) {
            for view in [self.paper, self.halo, self.disc, self.drop] { view.alpha = 0 }
            self.settleWordmark()
        } completion: { _ in self.done(nil) }
    }

    private func settleWordmark() {
        guard let target = wordmarkTarget else { return wordmark.alpha = 0 }
        let scale = target.height / wordmark.bounds.height
        wordmark.center = CGPoint(x: target.midX, y: target.midY)
        wordmark.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    // MARK: - 물감 그림 (한 번만 그린다)

    private static let bloom: CGFloat = 260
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
            Watercolor.blot(center: spot, radius: bloom * 0.27, color: color, in: cg, random: &random,
                            layers: 12, opacity: 0.022, edge: false)
        }
    }, seed: "intro-halo").blurred(radius: bloom * 0.04)

    /// 번지는 물감 모양 (가운데는 꽉 차고 가장자리만 결이 진다)
    private static let spreadImage = render({ cg, random in
        Watercolor.blot(center: center, radius: bloom * 0.39, color: .black, in: cg, random: &random,
                        layers: 20, opacity: 0.3, edge: false)
        cg.setFillColor(UIColor.black.cgColor)
        cg.fillEllipse(in: CGRect(origin: .zero, size: CGSize(width: bloom, height: bloom))
            .insetBy(dx: bloom * 0.21, dy: bloom * 0.21))
    }, seed: "intro-spread").blurred(radius: bloom * 0.02)

    /// 손으로 오린 둥근 종이. 반지름이 아주 조금씩 다르다.
    private static func cut(_ radius: CGFloat, _ random: inout Watercolor.Random) -> CGPath {
        let a = random.range(0, 6.28), b = random.range(0, 6.28)
        let path = CGMutablePath()
        path.addLines(between: (0..<180).map { step in
            let t = CGFloat(step) / 180 * 2 * .pi
            let r = radius + 0.6 * sin(3 * t + a) + 0.45 * sin(7 * t + b)
            return CGPoint(x: center.x + cos(t) * r, y: center.y + sin(t) * r)
        })
        path.closeSubpath()
        return path
    }

    /// 디스크에 번진 물감. 종이와 홈은 또렷해야 해서 물감만 따로 흐린다.
    private static let discWash = render({ cg, random in
        // 넓고 옅은 물을 먼저 깔아 이웃한 색끼리 섞이게 하고, 그 위에 작은 덩이로 농담을 준다
        for (reach, size, count, opacity) in [(0.26, 0.4, 3, 0.02), (0.33, 0.2, 9, 0.02), (0.36, 0.1, 15, 0.016)]
            as [(CGFloat, CGFloat, Int, CGFloat)] {
            for index in 0..<count {
                let angle = (CGFloat(index) + random.range(-0.3, 0.3)) / CGFloat(count) * 2 * .pi
                let spot = CGPoint(x: center.x + cos(angle) * bloom * reach, y: center.y + sin(angle) * bloom * reach)
                let color = pigments[index * 3 / count]
                Watercolor.blot(center: spot, radius: bloom * size, color: color, in: cg, random: &random,
                                layers: 18, opacity: opacity, edge: size < 0.3)
            }
        }
    }, seed: "intro-wash").blurred(radius: bloom * 0.035)

    /// 세 가지 물감이 번진 종이 디스크와 꽃이 필 하얀 라벨
    private static let discImage = render({ cg, random in
        let edge = cut(bloom / 2 - 2, &random)
        cg.saveGState()
        cg.addPath(edge)
        cg.clip()
        Watercolor.paperDeep.setFill()
        cg.fill(CGRect(x: 0, y: 0, width: bloom, height: bloom))
        discWash.draw(at: .zero)
        // 연필로 그은 듯한 홈
        cg.setLineWidth(0.8)
        for fraction in stride(from: 0.54, through: 0.95, by: 0.058) {
            cg.setStrokeColor(Theme.ink.withAlphaComponent(random.range(0.05, 0.11)).cgColor)
            cg.addPath(cut(bloom / 2 * fraction, &random))
            cg.strokePath()
        }
        let label = cut(bloom * 0.235, &random)
        cg.addPath(label)
        cg.setFillColor(Watercolor.paper.cgColor)
        cg.fillPath()
        cg.addPath(label)
        cg.setStrokeColor(Theme.ink.withAlphaComponent(0.14).cgColor)
        cg.strokePath()
        Watercolor.drawGrain(in: cg, rect: CGRect(x: 0, y: 0, width: bloom, height: bloom), dark: true)
        cg.restoreGState()
        cg.addPath(edge)
        cg.setStrokeColor(Theme.ink.withAlphaComponent(0.16).cgColor)
        cg.setLineWidth(1.2)
        cg.strokePath()
    }, seed: "intro-disc")

    /// 여섯 장 꽃잎. 세 가지 물감이 번갈아 든다.
    private static let petalsImage = render({ cg, random in
        let count = 6
        for index in 0..<count {
            let angle = CGFloat(index) / CGFloat(count) * 2 * .pi - .pi / 2
            let dir = CGPoint(x: cos(angle), y: sin(angle))
            let normal = CGPoint(x: -dir.y, y: dir.x)
            let mid = CGPoint(x: center.x + dir.x * bloom * 0.2, y: center.y + dir.y * bloom * 0.2)
            let along = bloom * 0.16, across = bloom * 0.125
            let sides = 12
            let shape = (0..<sides).map { step -> CGPoint in
                let t = CGFloat(step) / CGFloat(sides) * 2 * .pi
                // 바깥쪽이 둥글고 안쪽이 좁은 꽃잎
                let pinch = 0.55 + 0.45 * (1 + cos(t)) / 2
                let a = cos(t) * along, b = sin(t) * across * pinch
                return CGPoint(x: mid.x + dir.x * a + normal.x * b, y: mid.y + dir.y * a + normal.y * b)
            }
            Watercolor.paint(shape, color: pigments[index % pigments.count], in: cg, random: &random,
                             layers: 20, opacity: 0.035, spread: 0.26)
            // 꽃심 쪽에 물감이 고여 진해진다
            let pool = CGPoint(x: center.x + dir.x * bloom * 0.13, y: center.y + dir.y * bloom * 0.13)
            Watercolor.blot(center: pool, radius: bloom * 0.05,
                            color: pigments[index % pigments.count].mixed(with: Theme.ink, 0.12), in: cg, random: &random,
                            layers: 16, opacity: 0.035, edge: false)
        }
    }, seed: "intro-petals").blurred(radius: bloom * 0.005)

    /// 꽃 가운데: 물감이 겹쳐 진해진 자리
    private static let coreImage = render({ cg, random in
        Watercolor.blot(center: center, radius: bloom * 0.085, color: pigments[1].mixed(with: pigments[0], 0.4),
                        in: cg, random: &random, layers: 16, opacity: 0.09)
        Watercolor.blot(center: center, radius: bloom * 0.03, color: Theme.ink, in: cg, random: &random,
                        layers: 10, opacity: 0.1, edge: false)
    }, seed: "intro-core")
}
