import UIKit

/// 곡 팩 하나를 그린 디스크. 테두리에 곡 커버가 돌아가며 놓이고, 위쪽 바늘 아래에 온 곡이 선택된다.
/// 디스크를 꾹 누른 채 손가락을 돌리면 디스크가 따라 돈다.
final class DiscView: UIView {
    let packName: String
    let songs: [Song]
    /// 선택이 바뀌면 (돌리는 중에도) 부른다.
    var onSelect: (Int) -> Void = { _ in }
    /// 돌리기를 마치고 한 곡에 멈추면 부른다.
    var onSettle: (Int) -> Void = { _ in }
    /// 꾹 눌러 돌리는 동안 바깥 스크롤을 막는다.
    var onSpinningChange: (Bool) -> Void = { _ in }
    /// 디스크가 돈 각도 (시계 방향이 +)와 걸리는 시간. 손가락을 그대로 따라 돌 때는 시간이 0이다.
    var onTurn: (_ angle: CGFloat, _ duration: TimeInterval) -> Void = { _, _ in }

    /// 바늘이 내려온 디스크를 시계 방향으로 충분히 돌리면 부른다.
    var onLaunch: () -> Void = {}
    /// 게임에 들어가려고 돌린 정도 (0~1)
    var onLaunchTurn: (CGFloat) -> Void = { _ in }

    private(set) var selected = 0
    /// 디스크가 시계 방향으로 돈 각도 (라디안)
    private var rotation: CGFloat = 0
    private var spinStart: (touch: CGFloat, rotation: CGFloat)?

    private let body = UIView()
    private let sheen = CAGradientLayer()
    private let grooves = CAShapeLayer()
    private let rotor = UIView()
    private let centerCover = UIImageView()
    private let spindle = UIView()
    private let needle = CAShapeLayer()
    private var rimCovers: [UIImageView] = []

    // 게임 진입 (축음기)
    private var armed = false
    /// 바늘이 디스크에 닿아 돌릴 수 있는 상태
    private var needleDown = false
    /// 바늘이 내려온 뒤 시계 방향으로 돈 각도
    private var turned: CGFloat = 0
    private let launchTurn: CGFloat = 80 * .pi / 180
    private let dye = CALayer()
    private let dyeMask = CAShapeLayer()
    private let guide = CAShapeLayer()
    private let guideHead = CAShapeLayer()
    private let progress = CAShapeLayer()
    private var tonearm: TonearmView?
    private weak var press: UILongPressGestureRecognizer?

    private var step: CGFloat { 2 * .pi / CGFloat(max(songs.count, 1)) }

    init(packName: String, songs: [Song], selected: Int) {
        self.packName = packName
        self.songs = songs
        self.selected = min(max(selected, 0), max(songs.count - 1, 0))
        super.init(frame: .zero)

        // 두꺼운 수채화 종이를 오려 만든 둥근 판
        body.backgroundColor = Watercolor.paperDeep
        body.layer.borderWidth = 1.5
        body.layer.shadowColor = Theme.ink.cgColor
        body.layer.shadowOpacity = 0.18
        body.layer.shadowRadius = 22

        body.layer.shadowOffset = .zero
        body.clipsToBounds = false
        addSubview(body)

        // 돌 때 빛이 미끄러지는 느낌을 주는 원뿔형 광택과 홈
        sheen.type = .conic
        sheen.startPoint = CGPoint(x: 0.5, y: 0.5)
        sheen.endPoint = CGPoint(x: 0.5, y: 0)
        sheen.colors = [UIColor.white.withAlphaComponent(0.0), UIColor.white.withAlphaComponent(0.22),
                        UIColor.white.withAlphaComponent(0.0), UIColor.white.withAlphaComponent(0.0),
                        UIColor.white.withAlphaComponent(0.22), UIColor.white.withAlphaComponent(0.0)]
            .map(\.cgColor)
        sheen.locations = [0, 0.12, 0.25, 0.5, 0.62, 0.75]
        grooves.fillColor = UIColor.clear.cgColor
        grooves.strokeColor = Theme.ink.withAlphaComponent(0.045).cgColor
        grooves.lineWidth = 1
        dye.mask = dyeMask
        dye.isHidden = true
        rotor.layer.addSublayer(dye)
        rotor.layer.addSublayer(sheen)
        rotor.layer.addSublayer(grooves)
        addSubview(rotor)

        rimCovers = songs.map { song in
            let image = UIImageView(image: BloomArt.cover(for: song, side: 120))
            image.clipsToBounds = true
            image.layer.borderColor = Watercolor.paper.cgColor
            rotor.addSubview(image)
            return image
        }

        centerCover.clipsToBounds = true
        centerCover.layer.borderWidth = 3
        centerCover.layer.borderColor = Watercolor.paper.cgColor
        addSubview(centerCover)
        spindle.backgroundColor = Watercolor.paper
        spindle.layer.borderWidth = 1.5
        spindle.layer.borderColor = Theme.ink.withAlphaComponent(0.25).cgColor
        addSubview(spindle)

        needle.fillColor = Theme.ink.cgColor
        layer.addSublayer(needle)
        for line in [guide, progress, guideHead] {
            line.fillColor = UIColor.clear.cgColor
            line.lineCap = .round
            line.lineJoin = .round
            line.opacity = 0
            layer.addSublayer(line)
        }
        guide.lineWidth = 2
        guideHead.lineWidth = 2.5
        progress.lineWidth = 4
        progress.strokeEnd = 0

        let press = UILongPressGestureRecognizer(target: self, action: #selector(spin(_:)))
        press.minimumPressDuration = 0.22
        press.allowableMovement = 14
        addGestureRecognizer(press)
        self.press = press
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapRim(_:))))

        rotation = -CGFloat(self.selected) * step
        applySelection(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 디스크 판에 번진 곡 색
    private static var washes: [String: UIImage] = [:]
    private static func wash(for song: Song) -> UIImage {
        if let image = washes[song.id] { return image }
        let theme = SongTheme.of(song.id)
        let side: CGFloat = 360
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let cg = context.cgContext
            var random = Watercolor.Random(song.id + "disc")
            Watercolor.paperDeep.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: side, height: side))
            Watercolor.blot(center: CGPoint(x: side * 0.35, y: side * 0.3), radius: side * 0.42,
                            color: theme.accent, in: cg, random: &random, opacity: 0.04)
            Watercolor.blot(center: CGPoint(x: side * 0.7, y: side * 0.75), radius: side * 0.4,
                            color: Watercolor.secondPigment(theme), in: cg, random: &random, opacity: 0.025)
            Watercolor.drawGrain(in: cg, rect: CGRect(x: 0, y: 0, width: side, height: side), dark: true)
        }
        washes[song.id] = image
        return image
    }

    private var discDiameter: CGFloat { max(0, min(bounds.width - 56, bounds.height - 40)) }
    private var discCenter: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY + 10) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let diameter = discDiameter
        let center = discCenter
        body.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        body.center = center
        body.layer.cornerRadius = diameter / 2
        body.layer.shadowPath = UIBezierPath(ovalIn: body.bounds).cgPath

        rotor.transform = .identity
        rotor.bounds = body.bounds
        rotor.center = center
        rotor.layer.cornerRadius = diameter / 2
        rotor.clipsToBounds = true
        sheen.frame = rotor.bounds
        let grooveRings = UIBezierPath()
        for fraction in stride(from: 0.30, through: 0.97, by: 0.045) {
            let r = diameter / 2 * fraction
            grooveRings.append(UIBezierPath(ovalIn: CGRect(x: diameter / 2 - r, y: diameter / 2 - r,
                                                           width: r * 2, height: r * 2)))
        }
        grooves.path = grooveRings.cgPath

        let side = diameter * 0.2
        let reach = diameter / 2 - side / 2 - 10
        for (index, cover) in rimCovers.enumerated() {
            let angle = CGFloat(index) * step
            cover.transform = .identity
            cover.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            cover.center = CGPoint(x: diameter / 2 + reach * sin(angle), y: diameter / 2 - reach * cos(angle))
            cover.layer.cornerRadius = side / 2
        }

        let middle = diameter * 0.42
        centerCover.bounds = CGRect(x: 0, y: 0, width: middle, height: middle)
        centerCover.center = center
        centerCover.layer.cornerRadius = middle / 2
        spindle.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
        spindle.center = center
        spindle.layer.cornerRadius = 6

        // 디스크 위쪽에서 아래를 가리키는 바늘
        let tip = CGPoint(x: center.x, y: center.y - diameter / 2 + 4)
        let path = UIBezierPath()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: tip.x - 9, y: tip.y - 16))
        path.addLine(to: CGPoint(x: tip.x + 9, y: tip.y - 16))
        path.close()
        needle.path = path.cgPath

        dye.frame = rotor.bounds
        layoutGuide()
        applyRotation()
    }

    private func applyRotation() {
        rotor.transform = CGAffineTransform(rotationAngle: rotation + turned)
        centerCover.transform = CGAffineTransform(rotationAngle: turned)
        // 커버는 디스크와 함께 돌되, 그림은 늘 똑바로 서 있게 한다.
        for (index, cover) in rimCovers.enumerated() {
            let scale: CGFloat = index == selected ? 1.18 : 1
            cover.transform = CGAffineTransform(rotationAngle: -rotation).scaledBy(x: scale, y: scale)
        }
    }

    /// 지금 각도에서 바늘에 가장 가까운 곡
    private var nearest: Int {
        guard songs.count > 1 else { return 0 }
        let raw = Int((-rotation / step).rounded())
        return ((raw % songs.count) + songs.count) % songs.count
    }

    private func applySelection(animated: Bool) {
        guard !songs.isEmpty else { return }
        let song = songs[selected]
        let accent = SongTheme.of(song.id).accent
        body.layer.borderColor = accent.pigment.withAlphaComponent(0.35).cgColor
        rotor.layer.contents = Self.wash(for: song).cgImage
        needle.fillColor = accent.pigment.cgColor
        for (index, cover) in rimCovers.enumerated() {
            cover.layer.borderWidth = index == selected ? 3 : 0
            cover.alpha = index == selected ? 1 : 0.55
        }
        let image = BloomArt.cover(for: song, side: 240)
        if animated {
            UIView.transition(with: centerCover, duration: 0.18, options: .transitionCrossDissolve) {
                self.centerCover.image = image
            }
        } else {
            centerCover.image = image
        }
        applyRotation()
    }

    /// 손가락 위치의 각도 (위쪽이 0, 시계 방향으로 커진다)
    private func angle(of point: CGPoint) -> CGFloat {
        atan2(point.x - discCenter.x, discCenter.y - point.y)
    }

    @objc private func spin(_ press: UILongPressGestureRecognizer) {
        let point = press.location(in: self)
        if armed { return turnToLaunch(press, at: point) }
        switch press.state {
        case .began:
            spinStart = (angle(of: point), rotation)
            onSpinningChange(true)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            UIView.animate(withDuration: 0.15) { self.body.transform = CGAffineTransform(scaleX: 1.03, y: 1.03) }
        case .changed:
            guard let start = spinStart, songs.count > 1 else { return }
            // 손가락이 디스크 한가운데를 지나면 각도가 튀므로 너무 가까우면 무시한다.
            guard hypot(point.x - discCenter.x, point.y - discCenter.y) > 24 else { return }
            var delta = angle(of: point) - start.touch
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            rotation = start.rotation + delta
            onTurn(delta, 0)
            // 반 바퀴 넘게 돌려도 이어지도록 기준을 옮긴다.
            spinStart = (angle(of: point), rotation)
            let next = nearest
            if next != selected {
                selected = next
                UISelectionFeedbackGenerator().selectionChanged()
                applySelection(animated: true)
                onSelect(selected)
            } else {
                applyRotation()
            }
        default:
            spinStart = nil
            onSpinningChange(false)
            UIView.animate(withDuration: 0.15) { self.body.transform = .identity }
            settle()
        }
    }

    @objc private func tapRim(_ tap: UITapGestureRecognizer) {
        guard !armed else { return }
        for (index, cover) in rimCovers.enumerated()
        where cover.bounds.insetBy(dx: -8, dy: -8).contains(tap.location(in: cover)) {
            select(index, animated: true)
            return
        }
    }

    /// 바깥(곡 선택 화면)에서 곡을 고를 때
    func select(_ index: Int, animated: Bool) {
        guard index != selected || animated else { return }
        let changed = index != selected
        selected = index
        // 가장 짧은 쪽으로 돌린다.
        var target = -CGFloat(index) * step
        while target - rotation > .pi { target -= 2 * .pi }
        while target - rotation < -.pi { target += 2 * .pi }
        if animated { onTurn(target - rotation, 0.35) }
        rotation = target
        if changed {
            UISelectionFeedbackGenerator().selectionChanged()
            onSelect(selected)
        }
        if animated {
            UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.8,
                           initialSpringVelocity: 0) { self.applySelection(animated: true) }
        } else {
            applySelection(animated: false)
        }
        onSettle(selected)
    }

    /// 손을 떼면 바늘 아래 곡에 딱 맞춰 멈춘다.
    private func settle() {
        selected = nearest
        let target = (rotation / step).rounded() * step
        onTurn(target - rotation, 0.3)
        rotation = target
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.75,
                       initialSpringVelocity: 0) { self.applyRotation() }
        onSettle(selected)
    }

    // MARK: - 게임 진입 (축음기)

    /// 곡 색으로 가득 물든 디스크
    private static var dyes: [String: UIImage] = [:]
    static func dyed(for song: Song) -> UIImage {
        if let image = dyes[song.id] { return image }
        let theme = SongTheme.of(song.id)
        let side: CGFloat = 360
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let cg = context.cgContext
            var random = Watercolor.Random(song.id + "dye")
            theme.accent.mixed(with: theme.top, 0.28).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: side, height: side))
            for (x, y, color) in [(0.3, 0.28, theme.accent), (0.74, 0.7, theme.top),
                                  (0.24, 0.78, Watercolor.secondPigment(theme))] as [(CGFloat, CGFloat, UIColor)] {
                Watercolor.blot(center: CGPoint(x: side * x, y: side * y), radius: side * 0.36,
                                color: color, in: cg, random: &random, opacity: 0.035)
            }
            Watercolor.drawGrain(in: cg, rect: CGRect(x: 0, y: 0, width: side, height: side), dark: true)
        }
        dyes[song.id] = image
        return image
    }

    // 회전축은 디스크 오른쪽 위 바깥에 있다. 돌릴수록 바늘이 안쪽으로 조금씩 들어간다.
    private static let armAway: CGFloat = -18 * .pi / 180
    private func armSwing(_ amount: CGFloat) -> CGFloat { (14 + 5.5 * amount) * .pi / 180 }

    /// 디스크 왼쪽을 따라 위로 올라가는 (시계 방향) 안내선
    private func layoutGuide() {
        let radius = discDiameter / 2 + 12
        let center = discCenter
        let end = -CGFloat.pi * 0.72
        let line = UIBezierPath(arcCenter: center, radius: radius, startAngle: end - launchTurn, endAngle: end,
                                clockwise: true)
        guide.path = line.cgPath
        progress.path = line.cgPath
        let tip = CGPoint(x: center.x + radius * cos(end), y: center.y + radius * sin(end))
        let forward = end + .pi / 2
        let head = UIBezierPath()
        for (index, side) in [2.5, 0, -2.5].enumerated() {
            let point = index == 1 ? tip : CGPoint(x: tip.x + 10 * cos(forward + side), y: tip.y + 10 * sin(forward + side))
            index == 0 ? head.move(to: point) : head.addLine(to: point)
        }
        guideHead.path = head.cgPath
    }

    /// 바늘을 내리고 디스크를 곡 색으로 물들인다. 이때부터 돌리면 게임으로 들어간다.
    func arm() {
        guard !armed, !songs.isEmpty else { return }
        armed = true
        DiscSound.shared.prepare()
        needleDown = false
        turned = 0
        press?.minimumPressDuration = 0
        isAccessibilityElement = true
        accessibilityLabel = "\(songs[selected].title) 디스크"
        accessibilityHint = "시계 방향으로 돌리면 게임이 시작됩니다. 두 번 탭해도 됩니다."
        accessibilityTraits = .button

        let color = SongTheme.of(songs[selected].id).accent.pigment
        guide.strokeColor = Theme.ink.withAlphaComponent(0.22).cgColor
        guideHead.strokeColor = color.cgColor
        progress.strokeColor = color.cgColor
        progress.strokeEnd = 0

        tonearm?.removeFromSuperview()
        let radius = discDiameter / 2
        let arm = TonearmView(reach: radius * 1.11, theme: SongTheme.of(songs[selected].id))
        arm.center = CGPoint(x: discCenter.x + radius, y: discCenter.y - radius * 1.2)
        arm.swing = Self.armAway
        arm.lift = 1
        arm.alpha = 0
        addSubview(arm)
        tonearm = arm

        UIView.animate(withDuration: 0.3) {
            arm.alpha = 1
            self.rimCovers.forEach { $0.alpha = 0 }
        }
        needle.opacity = 0
        // 판 위로 건너와서, 사뿐히 내려앉는다.
        UIView.animate(withDuration: 0.6, delay: 0.25, options: .curveEaseInOut) {
            arm.swing = self.armSwing(0)
        }
        UIView.animate(withDuration: 0.3, delay: 0.85, options: .curveEaseIn) {
            arm.lift = 0
        } completion: { [weak self] _ in
            guard let self, armed, tonearm === arm else { return }
            needleDown = true
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            spreadDye(from: arm.tip(in: rotor))
            for line in [guide, guideHead, progress] { line.opacity = 1 }
        }
    }

    /// 바늘이 닿은 곳에서부터 물감이 번진다.
    private func spreadDye(from point: CGPoint) {
        let dot = UIBezierPath(ovalIn: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2)).cgPath
        let reach = discDiameter * 1.05
        let full = UIBezierPath(ovalIn: CGRect(x: point.x - reach, y: point.y - reach,
                                               width: reach * 2, height: reach * 2)).cgPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dye.contents = Self.dyed(for: songs[selected]).cgImage
        dye.opacity = 1
        dye.isHidden = false
        dyeMask.path = full
        CATransaction.commit()
        let spread = CABasicAnimation(keyPath: "path")
        spread.fromValue = dot
        spread.toValue = full
        spread.duration = 0.9
        spread.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dyeMask.add(spread, forKey: "spread")
    }

    /// 바늘을 치우고 곡을 고르는 디스크로 되돌린다.
    func disarm() {
        guard armed else { return }
        armed = false
        DiscSound.shared.release()
        needleDown = false
        spinStart = nil
        press?.minimumPressDuration = 0.22
        isAccessibilityElement = false
        for line in [guide, guideHead, progress] { line.opacity = 0 }
        needle.opacity = 1
        dye.opacity = 0
        let arm = tonearm
        tonearm = nil
        UIView.animate(withDuration: 0.4) {
            arm?.lift = 1
            arm?.swing = Self.armAway
            arm?.alpha = 0
            self.turned = 0
            self.applySelection(animated: false)
        } completion: { _ in arm?.removeFromSuperview() }
    }

    private func turnToLaunch(_ press: UILongPressGestureRecognizer, at point: CGPoint) {
        let distance = hypot(point.x - discCenter.x, point.y - discCenter.y)
        switch press.state {
        case .began:
            guard distance < discDiameter / 2 + 24 else { return }
            spinStart = (angle(of: point), 0)
            DiscSound.shared.grab()
        case .changed:
            guard let start = spinStart else { return }
            let now = angle(of: point)
            spinStart = (now, 0)
            // 바늘이 내려오는 중이거나 손가락이 한가운데를 지날 때는 기준만 옮긴다.
            guard needleDown, distance > 24 else { return }
            var delta = now - start.touch
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            // 한가운데를 지나 건너뛴 각도는 돌린 것으로 치지 않는다.
            guard abs(delta) < 1 else { return }
            // 반대로는 뻑뻑하게 조금만 밀린다.
            let before = turned
            turned = max(turned + (turned + delta < 0 ? delta * 0.2 : delta), -0.2)
            DiscSound.shared.turn(by: turned - before, amount: turned / launchTurn, .rising)
            showTurn()
            if turned >= launchTurn { launch() }
        default:
            spinStart = nil
            guard needleDown, turned != 0 else { return }
            turned = 0
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0) {
                self.showTurn()
            }
        }
    }

    private func showTurn() {
        let amount = min(max(turned / launchTurn, 0), 1)
        applyRotation()
        tonearm?.swing = armSwing(amount)
        CATransaction.begin()
        CATransaction.setDisableActions(spinStart != nil)
        progress.strokeEnd = amount
        CATransaction.commit()
        onLaunchTurn(amount)
    }

    /// 손을 놓아도 디스크가 저절로 계속 돌며 게임으로 넘어간다.
    private func launch() {
        guard armed, needleDown else { return }
        needleDown = false
        spinStart = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        for line in [guide, guideHead, progress] { line.opacity = 0 }
        DiscSound.shared.finish(.rising)
        turned += .pi * 0.9
        UIView.animate(withDuration: 1.1, delay: 0, options: .curveEaseOut) { self.applyRotation() }
        tonearm?.ride(for: 1.1)
        onLaunch()
    }

    override func accessibilityActivate() -> Bool {
        guard armed, needleDown else { return false }
        launch()
        return true
    }
}
