import UIKit

/// 곡이 끝난 뒤나 일시정지했을 때의 디스크. 돌던 판이 서서히 멈추고 바늘이 들리면 손으로 돌릴 수 있다.
/// 시계 반대 방향으로 충분히 돌릴 때마다 `onTurned`를 부른다.
final class ResultDiscView: UIView {
    private let body = UIView()
    /// 물든 판과 홈, 광택. 함께 돈다.
    private let rotor = UIView()
    private let dye = CALayer()
    private let sheen = CAGradientLayer()
    private let grooves = CAShapeLayer()
    private let cover = UIImageView()
    /// 등급이 찍히는 가운데 종이
    private let plate = UIView()
    private let stamp: UIStackView
    /// 정확도 홈: 빈 홈과 물든 부분
    private let track = CAShapeLayer()
    private let fill = CAShapeLayer()
    private var arm: TonearmView?
    private var revealed = false

    // 시계 반대 방향으로 돌리기
    var onTurned: () -> Void = {}
    private let guide = CAShapeLayer()
    private let guideHead = CAShapeLayer()
    private let progress = CAShapeLayer()
    private lazy var press = UILongPressGestureRecognizer(target: self, action: #selector(spin(_:)))
    /// 이미 돌아가 있는 각도와, 이번에 손으로 돌린 각도 (시계 반대 방향이 −)
    private var rotation: CGFloat = 0
    private var turned: CGFloat = 0
    private var lastTouch: CGFloat?
    private let fullTurn: CGFloat = 80 * .pi / 180
    private var ready = false
    private var sound = DiscSound.Turn.rising
    /// 화면 낭독에서 두 번 탭했을 때 돌리기 대신 할 일
    var onActivate: (() -> Void)?

    private let accuracy: CGFloat
    /// 화면 낭독용 등급과 정확도
    let summary: String

    private let theme: SongTheme

    /// - Parameter keeper: 점수가 없는 일시정지 화면에서는 비운다.
    init(song: Song, keeper: ScoreKeeper?) {
        let theme = SongTheme.of(song.id)
        self.theme = theme
        accuracy = CGFloat(min(max((keeper?.accuracy ?? 0) / 100, 0), 1))
        summary = keeper.map { String(format: "등급 %@, 정확도 %.2f퍼센트", $0.grade, $0.accuracy) } ?? ""
        let grade = UI.label(keeper?.grade ?? "", size: 44, weight: .heavy, color: theme.accent.pigment, serif: true)
        let percent = UI.label(keeper.map { String(format: "%.2f%%", $0.accuracy) } ?? "", size: 12, weight: .semibold, alpha: 0.75)
        stamp = UI.column([grade, percent], spacing: -2)
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .button
        press.minimumPressDuration = 0
        press.isEnabled = false
        addGestureRecognizer(press)

        body.backgroundColor = Watercolor.paperDeep
        body.layer.shadowColor = Theme.ink.cgColor
        body.layer.shadowOpacity = 0.18
        body.layer.shadowRadius = 22
        body.layer.shadowOffset = .zero

        dye.contents = DiscView.dyed(for: song).cgImage
        dye.masksToBounds = true
        sheen.type = .conic
        sheen.startPoint = CGPoint(x: 0.5, y: 0.5)
        sheen.endPoint = CGPoint(x: 0.5, y: 0)
        sheen.colors = [0, 0.3, 0, 0, 0.3, 0].map { UIColor.white.withAlphaComponent($0).cgColor }
        sheen.locations = [0, 0.12, 0.25, 0.5, 0.62, 0.75]
        grooves.fillColor = UIColor.clear.cgColor
        grooves.strokeColor = Theme.ink.withAlphaComponent(0.07).cgColor
        grooves.lineWidth = 1
        [dye, sheen, grooves].forEach(rotor.layer.addSublayer)

        track.strokeColor = Watercolor.paper.withAlphaComponent(0.8).cgColor
        fill.strokeColor = (keeper?.isAllPerfect == true ? NoteArt.pairGold.pigment : theme.top).cgColor
        fill.lineCap = .round
        fill.strokeEnd = 0
        for ring in [track, fill] {
            ring.fillColor = UIColor.clear.cgColor
            ring.opacity = 0
        }

        cover.image = BloomArt.cover(for: song, side: 200)
        cover.clipsToBounds = true
        cover.layer.borderWidth = 3
        cover.layer.borderColor = Watercolor.paper.cgColor
        plate.backgroundColor = Watercolor.paper
        plate.alpha = 0
        stamp.alpha = 0

        addSubview(body)
        addSubview(rotor)
        rotor.addSubview(cover)
        layer.addSublayer(track)
        layer.addSublayer(fill)
        addSubview(plate)
        addSubview(stamp)
        for line in [guide, progress, guideHead] {
            line.fillColor = UIColor.clear.cgColor
            line.strokeColor = theme.accent.pigment.cgColor
            line.lineCap = .round
            line.lineJoin = .round
            line.opacity = 0
            layer.addSublayer(line)
        }
        guide.strokeColor = Theme.ink.withAlphaComponent(0.22).cgColor
        guide.lineWidth = 2
        guideHead.lineWidth = 2.5
        progress.lineWidth = 4
        progress.strokeEnd = 0
        stamp.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stamp.centerXAnchor.constraint(equalTo: centerXAnchor),
            stamp.centerYAnchor.constraint(equalTo: centerYAnchor),
            stamp.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.38),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height), r = side / 2
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in [body, rotor] {
            view.bounds = square
            view.center = center
        }
        body.layer.cornerRadius = r
        body.layer.shadowPath = UIBezierPath(ovalIn: square).cgPath
        dye.frame = square
        dye.cornerRadius = r
        sheen.frame = square
        sheen.cornerRadius = r
        sheen.masksToBounds = true
        let rings = UIBezierPath()
        for fraction in stride(from: CGFloat(0.5), through: 0.82, by: 0.045) {
            rings.append(UIBezierPath(ovalIn: square.insetBy(dx: r * (1 - fraction), dy: r * (1 - fraction))))
        }
        grooves.path = rings.cgPath
        cover.bounds = CGRect(x: 0, y: 0, width: side * 0.42, height: side * 0.42)
        cover.center = CGPoint(x: r, y: r)
        cover.layer.cornerRadius = side * 0.21
        plate.bounds = CGRect(x: 0, y: 0, width: side * 0.46, height: side * 0.46)
        plate.center = center
        plate.layer.cornerRadius = side * 0.23
        let ring = UIBezierPath(arcCenter: center, radius: r * 0.9, startAngle: -.pi / 2, endAngle: .pi * 1.5,
                                clockwise: true).cgPath
        track.path = ring
        track.lineWidth = r * 0.075
        fill.path = ring
        fill.lineWidth = r * 0.045

        // 디스크 오른쪽을 따라 위로 올라가는 화살표
        let reach = r + 11, end = -CGFloat.pi * 0.27
        let line = UIBezierPath(arcCenter: center, radius: reach, startAngle: .pi * 0.17, endAngle: end, clockwise: false)
        guide.path = line.cgPath
        progress.path = line.cgPath
        let tip = CGPoint(x: center.x + reach * cos(end), y: center.y + reach * sin(end))
        let heading = end - .pi / 2
        let head = UIBezierPath()
        for (index, side) in [CGFloat(-0.6), 0, 0.6].enumerated() {
            let back = heading + .pi + side
            let point = side == 0 ? tip : CGPoint(x: tip.x + 11 * cos(back), y: tip.y + 11 * sin(back))
            index == 0 ? head.move(to: point) : head.addLine(to: point)
        }
        guideHead.path = head.cgPath
        CATransaction.commit()
    }

    /// 바늘이 안쪽 홈에 얹힌 채 판이 돌다가 멈춘다.
    func spinDown(duration: TimeInterval) {
        layoutIfNeeded()
        let r = min(bounds.width, bounds.height) / 2
        let arm = TonearmView(reach: r * 1.11, theme: theme)
        arm.center = CGPoint(x: bounds.midX + r, y: bounds.midY - r * 1.2)
        arm.swing = 19.5 * .pi / 180
        addSubview(arm)
        arm.ride(for: duration)
        self.arm = arm

        // 처음 속도(초당 한 바퀴 남짓)에서 고르게 느려져 0이 된다.
        let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        let total = CGFloat(duration) * .pi * 1.3
        let frames = 40
        turn.values = (0...frames).map { index -> CGFloat in
            let left = 1 - CGFloat(index) / CGFloat(frames)
            return -total * left * left
        }
        turn.duration = duration
        rotor.layer.add(turn, forKey: "spin")
    }

    /// 판을 세우고 바늘을 들어 바깥으로 치운다.
    func liftArm() {
        rotor.layer.removeAnimation(forKey: "spin")
        guard let arm else { return }
        self.arm = nil
        UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseOut) { arm.lift = 1 }
        UIView.animate(withDuration: 0.5, delay: 0.15, options: .curveEaseInOut) { arm.swing = -18 * .pi / 180 }
        UIView.animate(withDuration: 0.25, delay: 0.5) { arm.alpha = 0 } completion: { _ in arm.removeFromSuperview() }
    }

    /// 손으로 돌릴 수 있게 하고 안내 화살표를 보인다.
    func enableTurning(label: String, sound: DiscSound.Turn) {
        ready = true
        self.sound = sound
        DiscSound.shared.prepare()
        turned = 0
        lastTouch = nil
        press.isEnabled = true
        accessibilityLabel = label
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progress.strokeEnd = 0
        CATransaction.commit()
        for line in [guide, guideHead, progress] { line.opacity = 1 }
    }

    /// 등급을 찍고 정확도 홈을 채운다.
    func reveal(animated: Bool) {
        guard !revealed else { return }
        revealed = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.opacity = 1
        fill.opacity = accuracy > 0 ? 1 : 0
        fill.strokeEnd = accuracy
        CATransaction.commit()
        guard animated else {
            plate.alpha = 1
            stamp.alpha = 1
            return
        }
        let pour = CABasicAnimation(keyPath: "strokeEnd")
        pour.fromValue = 0
        pour.duration = 0.9
        pour.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fill.add(pour, forKey: "pour")
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.duration = 0.2
        track.add(appear, forKey: "appear")

        stamp.transform = CGAffineTransform(scaleX: 1.5, y: 1.5)
        UIView.animate(withDuration: 0.25) { self.plate.alpha = 1 }
        UIView.animate(withDuration: 0.4, delay: 0.1, usingSpringWithDamping: 0.65, initialSpringVelocity: 0) {
            self.stamp.alpha = 1
            self.stamp.transform = .identity
        }
    }

    // MARK: - 돌리기

    @objc private func spin(_ press: UILongPressGestureRecognizer) {
        guard ready else { return }
        let point = press.location(in: self)
        let away = CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY)
        let angle = atan2(away.y, away.x)
        switch press.state {
        case .began:
            lastTouch = angle
            DiscSound.shared.grab()
        case .changed:
            guard let last = lastTouch else { return }
            lastTouch = angle
            // 한가운데를 지날 때 건너뛴 각도는 돌린 것으로 치지 않는다.
            guard hypot(away.x, away.y) > 24 else { return }
            var delta = angle - last
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            guard abs(delta) < 1 else { return }
            // 시계 방향으로는 뻑뻑하게 조금만 밀린다.
            let before = turned
            turned = min(turned + (turned + delta > 0 ? delta * 0.2 : delta), 0.2)
            DiscSound.shared.turn(by: turned - before, amount: -turned / fullTurn, sound)
            showTurn(following: true)
            if turned <= -fullTurn { finishTurn() }
        default:
            lastTouch = nil
            guard turned != 0 else { return }
            turned = 0
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0,
                           options: .allowUserInteraction) { self.showTurn(following: false) }
        }
    }

    private func showTurn(following: Bool) {
        rotor.transform = CGAffineTransform(rotationAngle: rotation + turned)
        CATransaction.begin()
        CATransaction.setDisableActions(following)
        progress.strokeEnd = min(max(-turned / fullTurn, 0), 1)
        CATransaction.commit()
    }

    /// 손을 놓아도 디스크가 저절로 조금 더 돈다.
    private func finishTurn() {
        ready = false
        press.isEnabled = false
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        DiscSound.shared.finish(sound)
        DiscSound.shared.release()
        for line in [guide, guideHead, progress] { line.opacity = 0 }
        rotation += turned - .pi * 0.8
        turned = 0
        UIView.animate(withDuration: 1.1, delay: 0, options: .curveEaseOut) {
            self.rotor.transform = CGAffineTransform(rotationAngle: self.rotation)
        }
        onTurned()
    }

    /// 돌리기를 거두고 처음 모습으로 되돌린다.
    func disableTurning() {
        ready = false
        press.isEnabled = false
        turned = 0
        lastTouch = nil
        rotor.transform = CGAffineTransform(rotationAngle: rotation)
        for line in [guide, guideHead, progress] { line.opacity = 0 }
        DiscSound.shared.release()
    }

    override func accessibilityActivate() -> Bool {
        if let onActivate {
            onActivate()
            return true
        }
        guard ready else { return false }
        finishTurn()
        return true
    }
}
