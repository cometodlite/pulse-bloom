import UIKit

/// 게임 화면 위에 덮는 블러 화면의 공통 틀
class Overlay: UIView {
    let content = UIStackView()

    /// 가로 화면(플로잉)이면 노치를 피하고 너비를 제한한다.
    let wide: Bool

    init(wide: Bool = false) {
        self.wide = wide
        super.init(frame: .zero)
        // 게임 위에 맑은 종이 한 장을 덮는다(A안). 뒤의 화면이 살짝 비친다.
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialLight))
        let sheet = UIView()
        sheet.backgroundColor = Watercolor.paper.withAlphaComponent(0.9)
        content.axis = .vertical
        content.spacing = 12
        for view in [sheet] {
            blur.contentView.addSubview(view)
            view.frame = blur.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        for view in [blur, content] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
        ])
        if wide {
            let fill = content.widthAnchor.constraint(equalTo: safeAreaLayoutGuide.widthAnchor, constant: -48)
            fill.priority = .defaultHigh
            NSLayoutConstraint.activate([
                content.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
                content.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
                fill,
            ])
        } else {
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
                content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -36),
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(in view: UIView) {
        frame = view.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        alpha = 0
        view.addSubview(self)
        UIView.animate(withDuration: 0.2) { self.alpha = 1 }
    }
}

/// 일시정지 화면. 나가기와 다시 하기는 버튼을 누르면 디스크가 나오고, 손으로 움직여서 정한다.
/// - 나가기: 디스크를 위로 밀어 빼면 곡 선택으로 간다.
/// - 다시: 디스크를 시계 반대 방향으로 되감으면 처음부터 한다.
final class PauseOverlay: Overlay {
    private enum Stage { case menu, removing, rewinding, leaving }

    private let disc: ResultDiscView
    private let hint = UILabel()
    /// 위로 밀라고 알려 주는 화살표
    private let arrow = UIImageView()
    private lazy var cancel = UI.button("일시정지로 돌아가기", symbol: "chevron.left", style: .plain) { [weak self] in
        self?.showMenu()
    }
    private lazy var pull = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
    private var pulled: CGFloat = 0
    private var stage = Stage.menu
    private let restart: () -> Void
    private let quit: () -> Void

    init(chart: Chart, wide: Bool = false, resume: @escaping () -> Void, restart: @escaping () -> Void,
         calibrate: @escaping () -> Void, quit: @escaping () -> Void) {
        disc = ResultDiscView(song: chart.song, keeper: nil)
        self.restart = restart
        self.quit = quit
        super.init(wide: wide)
        let title = UI.label("일시정지", size: 34, weight: .bold, serif: true)
        let song = UI.label("\(chart.title) · \(chart.level.name) \(chart.level.levelText)", size: 15, alpha: 0.6)
        content.addArrangedSubview(title)
        content.addArrangedSubview(song)
        content.setCustomSpacing(wide ? 20 : 36, after: song)
        content.addArrangedSubview(UI.button("계속하기", symbol: "play.fill", style: .primary, action: resume))
        content.addArrangedSubview(UI.row([
            UI.button("다시", symbol: "arrow.counterclockwise", style: .secondary) { [weak self] in
                self?.showDisc(.rewinding)
            },
            UI.button("나가기", symbol: "xmark", style: .secondary) { [weak self] in self?.showDisc(.removing) },
        ], spacing: 12))
        content.addArrangedSubview(UI.button("입력 보정 \(InputOffset.text)", symbol: "metronome",
                                             style: .plain, action: calibrate))

        hint.font = UI.font(size: 14, weight: .medium)
        hint.textColor = Theme.ink.withAlphaComponent(0.75)
        hint.textAlignment = .center
        arrow.image = UIImage(systemName: "chevron.compact.up",
                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .regular))
        arrow.tintColor = SongTheme.of(chart.song.id).accent.pigment
        arrow.contentMode = .center
        for view in [arrow, disc, hint, cancel] {
            view.isHidden = true
            addSubview(view)
        }
        disc.addGestureRecognizer(pull)
        disc.onTurned = { [weak self] in self?.rewound() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: safeAreaInsets)
        let side = wide ? min(area.height * 0.52, 220) : min(area.width * 0.68, 270)
        let center = CGPoint(x: area.midX, y: area.midY - (wide ? 14 : 24))
        disc.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        disc.center = center
        arrow.bounds = CGRect(x: 0, y: 0, width: 60, height: 24)
        arrow.center = CGPoint(x: center.x, y: center.y - side / 2 - 28)
        hint.frame = CGRect(x: area.minX + 20, y: center.y + side / 2 + (wide ? 18 : 44), width: area.width - 40, height: 20)
        cancel.bounds = CGRect(x: 0, y: 0, width: 220, height: 44)
        cancel.center = CGPoint(x: center.x, y: area.maxY - (wide ? 24 : 40))
    }

    /// 메뉴를 걷고 디스크를 꺼낸다.
    private func showDisc(_ next: Stage) {
        guard stage == .menu else { return }
        stage = next
        let removing = next == .removing
        layoutIfNeeded()
        for view in [disc, hint, cancel, arrow] {
            view.isHidden = view === arrow && !removing
            view.alpha = 0
        }
        pull.isEnabled = removing
        if removing {
            DiscSound.shared.prepare()
            disc.accessibilityLabel = "디스크. 위로 밀어서 곡 선택으로 나가기"
            disc.onActivate = { [weak self] in self?.remove() }
        } else {
            disc.onActivate = nil
            disc.enableTurning(label: "디스크. 시계 반대 방향으로 돌려 처음부터 다시 하기", sound: .falling)
        }
        hint.say(removing ? "디스크를 위로 밀어 빼면 곡 선택으로" : "디스크를 시계 반대 방향으로 되감아 처음부터",
                 symbol: removing ? "arrow.up" : "arrow.counterclockwise")
        disc.transform = CGAffineTransform(translationX: 0, y: 70).scaledBy(x: 0.8, y: 0.8)
        UIView.animate(withDuration: 0.2) { self.content.alpha = 0 }
        UIView.animate(withDuration: 0.5, delay: 0.08, usingSpringWithDamping: 0.78, initialSpringVelocity: 0,
                       options: .allowUserInteraction) {
            self.disc.alpha = 1
            self.disc.transform = .identity
        }
        UIView.animate(withDuration: 0.3, delay: 0.25, options: .allowUserInteraction) {
            for view in [self.hint, self.cancel, self.arrow] { view.alpha = 1 }
        }
        if removing, !UIAccessibility.isReduceMotionEnabled {
            let float = CABasicAnimation(keyPath: "transform.translation.y")
            float.fromValue = 5
            float.toValue = -5
            float.duration = 0.8
            float.autoreverses = true
            float.repeatCount = .infinity
            float.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            arrow.layer.add(float, forKey: "float")
        }
        content.isUserInteractionEnabled = false
        content.accessibilityElementsHidden = true
        UIAccessibility.post(notification: .screenChanged, argument: disc)
    }

    /// 디스크를 넣고 일시정지 메뉴로 돌아간다.
    private func showMenu() {
        guard stage == .removing || stage == .rewinding else { return }
        stage = .menu
        disc.disableTurning()
        content.isUserInteractionEnabled = true
        content.accessibilityElementsHidden = false
        UIView.animate(withDuration: 0.2) {
            for view in [self.disc, self.hint, self.cancel, self.arrow] { view.alpha = 0 }
            self.disc.transform = CGAffineTransform(translationX: 0, y: 50).scaledBy(x: 0.85, y: 0.85)
        }
        UIView.animate(withDuration: 0.25, delay: 0.1, options: .allowUserInteraction) { self.content.alpha = 1 }
        UIAccessibility.post(notification: .screenChanged, argument: content)
    }

    // MARK: - 위로 빼기

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        guard stage == .removing else { return }
        let move = pan.translation(in: self)
        // 위로는 손을 그대로 따라오고, 아래와 옆으로는 뻑뻑하다.
        let y = move.y < 0 ? move.y : move.y * 0.15
        switch pan.state {
        case .began:
            pulled = 0
            DiscSound.shared.grab()
        case .changed:
            disc.transform = CGAffineTransform(translationX: move.x * 0.15, y: y)
            let far = min(max(-y / exitPull, 0), 1)
            DiscSound.shared.turn(by: (y - pulled) / (disc.bounds.width / 2), amount: far, .falling)
            pulled = y
            for view in [arrow, cancel] { view.alpha = 1 - far }
        case .ended where y < -exitPull || (y < -30 && pan.velocity(in: self).y < -650):
            remove()
        default:
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0,
                           options: .allowUserInteraction) {
                self.disc.transform = .identity
                for view in [self.arrow, self.cancel] { view.alpha = 1 }
            }
        }
    }

    /// 이만큼 올리고 놓으면 빠진다.
    private var exitPull: CGFloat { disc.bounds.height * 0.42 }

    private func remove() {
        guard stage == .removing else { return }
        leave()
        DiscSound.shared.slideOut()
        DiscSound.shared.release()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        UIView.animate(withDuration: 0.34, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
            self.disc.transform = CGAffineTransform(translationX: 0, y: -self.disc.frame.maxY - self.disc.bounds.height)
                .rotated(by: -0.25)
        } completion: { [weak self] _ in self?.quit() }
    }

    // MARK: - 되감기

    /// 디스크가 혼자 더 되감기는 것을 잠깐 보여주고 처음부터 시작한다.
    private func rewound() {
        guard stage == .rewinding else { return }
        leave()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in self?.restart() }
    }

    private func leave() {
        stage = .leaving
        isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.2) {
            for view in [self.hint, self.cancel, self.arrow] { view.alpha = 0 }
        }
    }
}

private extension UILabel {
    /// 손동작 그림이 앞에 붙은 안내
    func say(_ text: String, symbol: String) {
        let icon = NSTextAttachment()
        icon.image = UIImage(systemName: symbol,
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))?
            .withTintColor(textColor, renderingMode: .alwaysOriginal)
        let line = NSMutableAttributedString(attachment: icon)
        line.append(NSAttributedString(string: "  " + text))
        attributedText = line
        accessibilityLabel = text
    }
}

/// 결과 화면. 디스크가 멈추고 바늘이 들리면, 디스크를 시계 반대 방향으로 돌려 점수를 버블로 띄운다.
/// 한 번 더 돌리면 곡 선택으로 나간다. 디스크가 도는 동안 화면을 누르면 바로 멈춘다.
final class ResultOverlay: Overlay {
    private enum Stage { case spinning, ready, scored, leaving }

    private let disc: ResultDiscView
    /// 디스크와 버블이 놓이는 자리
    private let table = UIView()
    private let header: UIStackView
    private let footer: UIStackView
    private let notices: UIStackView
    private let hint = UILabel()
    private var bubbles: [(view: ScoreBubble, x: CGFloat, y: CGFloat, size: CGFloat)] = []
    private var stage = Stage.spinning
    private let failed: Bool
    private let animated: Bool
    private let quit: () -> Void
    private var shownAt: CFTimeInterval = 0

    /// - Parameters:
    ///   - failed: AP 실패로 도중에 끝났으면 디스크도 짧게 멈춘다.
    ///   - animated: 입력 보정에서 돌아올 때는 연출 없이 점수까지 바로 보여 준다.
    init(chart: Chart, keeper: ScoreKeeper, tag: String = "", notices: [String], wide: Bool = false,
         failed: Bool = false, animated: Bool = true,
         retry: @escaping () -> Void, calibrate: @escaping () -> Void, quit: @escaping () -> Void) {
        disc = ResultDiscView(song: chart.song, keeper: keeper)
        self.failed = failed
        self.animated = animated
        self.quit = quit
        let theme = SongTheme.of(chart.song.id)

        let song = UI.label(chart.title, size: 20, weight: .semibold)
        let level = UI.label("\(chart.level.name) · Lv.\(chart.level.levelText)", size: 13, weight: .bold,
                             color: chart.level.color.pigment)
        var heading = [song, level]
        if !tag.isEmpty {
            // 마스터 기록 도전·채보 모드
            let label = UI.label(size: 11, weight: .heavy, color: keeper.master ? NoteArt.pairGold.pigment : Theme.ink)
            label.attributedText = NSAttributedString(string: tag, attributes: [.kern: 2])
            heading.append(label)
        }
        header = UI.column(heading, spacing: 4)
        self.notices = UI.column(notices.map { notice in
            let label = UI.label(notice, size: 13, weight: .medium, color: theme.accent.pigment)
            label.numberOfLines = wide ? 2 : 1
            return label
        }, spacing: 4)
        let again = UI.button("다시 하기", symbol: "arrow.counterclockwise", style: .secondary, action: retry)
        let calibration = UI.button("입력 보정 \(InputOffset.text)", symbol: "metronome", style: .plain, action: calibrate)
        footer = wide ? UI.column([again, calibration], spacing: 4) : UI.row([again, calibration], spacing: 12)
        super.init(wide: wide)
        content.isHidden = true

        hint.font = UI.font(size: 14, weight: .medium)
        hint.textColor = Theme.ink.withAlphaComponent(0.75)
        hint.textAlignment = .center
        for view in [header, self.notices, footer, hint, table] { addSubview(view) }
        table.addSubview(disc)
        disc.onTurned = { [weak self] in self?.turned() }

        // 자리는 디스크 가운데에서 잰 거리. 세로는 위아래로, 가로는 양옆으로 떠오른다.
        func bubble(_ name: String, _ value: String, _ color: UIColor, _ tall: (CGFloat, CGFloat, CGFloat),
                    _ flat: (CGFloat, CGFloat, CGFloat)) {
            let place = wide ? flat : tall
            let view = ScoreBubble(name: name, value: value, color: color, side: place.2)
            table.addSubview(view)
            bubbles.append((view, place.0, place.1, place.2))
        }
        bubble("SCORE", keeper.scoreText, theme.accent.pigment, (-40, -205, 140), (-185, -85, 130))
        bubble("최대 콤보", "\(keeper.maxCombo)", Theme.ink.mixed(with: theme.top, 0.4), (85, -186, 84), (-205, 48, 86))
        bubble("PERFECT", "\(keeper.perfect)", UIColor(hex: 0x5ee0ff).pigment, (-122, 132, 92), (-122, 116, 82))
        bubble("GOOD", "\(keeper.good)", UIColor(hex: 0xffd166).pigment, (0, 172, 80), (130, 114, 80))
        bubble("MISS", "\(keeper.miss)", UIColor(hex: 0xff5ea8).pigment, (112, 140, 80), (200, 36, 78))
        if keeper.isAllPerfect || keeper.isFullCombo {
            bubble(keeper.isAllPerfect ? "PERFECT" : "COMBO", keeper.isAllPerfect ? "ALL" : "FULL",
                   NoteArt.pairGold.pigment, (152, -112, 74), (165, -86, 82))
        }
        if keeper.bonus > 0, !keeper.master {
            bubble("플라워 보너스", "+\(keeper.bonus.formatted())", UIColor(hex: 0xff8fc0).pigment,
                   (-150, -100, 78), (246, -58, 76))
        }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(stopSpinning)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: safeAreaInsets)
        func height(_ view: UIView, _ width: CGFloat) -> CGFloat {
            guard view.subviews.isEmpty == false else { return 0 }
            return view.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                                verticalFittingPriority: .fittingSizeLevel).height
        }
        // 버블이 차지하는 범위 (디스크 가운데에서 위·아래·옆)
        let up: CGFloat, down: CGFloat, across: CGFloat, discSide: CGFloat
        if wide {
            (up, down, across, discSide) = (155, 162, 290, 200)
            let width = min(area.width * 0.25, 190), left = area.minX + 12
            header.frame = CGRect(x: left, y: area.minY + 24, width: width, height: height(header, width))
            let low = height(footer, width)
            footer.frame = CGRect(x: left, y: area.maxY - 8 - low, width: width, height: low)
            let middle = height(notices, width)
            notices.frame = CGRect(x: left, y: (header.frame.maxY + footer.frame.minY - middle) / 2,
                                   width: width, height: middle)
            let rest = CGRect(x: left + width + 12, y: area.minY + 12, width: area.maxX - left - width - 12,
                              height: area.height - 20)
            hint.frame = CGRect(x: rest.minX, y: rest.maxY - 20, width: rest.width, height: 20)
            table.frame = CGRect(x: rest.minX, y: rest.minY, width: rest.width, height: rest.height - 22)
        } else {
            (up, down, across, discSide) = (278, 216, 201, 224)
            let width = area.width - 48, left = area.minX + 24
            header.frame = CGRect(x: left, y: area.minY + 16, width: width, height: height(header, width))
            let low = height(footer, width)
            footer.frame = CGRect(x: left, y: area.maxY - 4 - low, width: width, height: low)
            hint.frame = CGRect(x: left, y: footer.frame.minY - 38, width: width, height: 20)
            let middle = height(notices, width)
            notices.frame = CGRect(x: left, y: hint.frame.minY - 12 - middle, width: width, height: middle)
            table.frame = CGRect(x: bounds.minX, y: header.frame.maxY + 4, width: bounds.width,
                                 height: notices.frame.minY - header.frame.maxY - 10)
        }
        let scale = min(table.bounds.width / (across * 2), table.bounds.height / (up + down), 1.15)
        let spare = table.bounds.height - (up + down) * scale
        let center = CGPoint(x: table.bounds.midX, y: spare / 2 + up * scale)
        disc.bounds = CGRect(x: 0, y: 0, width: discSide * scale, height: discSide * scale)
        disc.center = center
        for bubble in bubbles {
            bubble.view.bounds = CGRect(x: 0, y: 0, width: bubble.size, height: bubble.size)
            bubble.view.center = CGPoint(x: center.x + bubble.x * scale, y: center.y + bubble.y * scale)
            bubble.view.fit = scale
        }
    }

    override func show(in view: UIView) {
        super.show(in: view)
        layoutIfNeeded()
        guard animated else {
            disc.reveal(animated: false)
            bubbles.forEach { $0.view.pop(from: .zero, delay: nil) }
            awaitExit()
            return
        }
        [header, notices, footer, hint].forEach { $0.alpha = 0 }
        bubbles.forEach { $0.view.hide() }
        // 점수가 뜨기 전에는 디스크가 화면 한가운데에서 크게 돈다.
        disc.transform = CGAffineTransform(translationX: 0, y: table.bounds.midY - disc.center.y)
            .scaledBy(x: 1.35, y: 1.35)
        if UIAccessibility.isReduceMotionEnabled || UIAccessibility.isVoiceOverRunning {
            awaitTurn()
            return
        }
        shownAt = CACurrentMediaTime()
        let stop = failed ? 0.9 : 1.7
        disc.spinDown(duration: stop)
        DispatchQueue.main.asyncAfter(deadline: .now() + stop + 0.1) { [weak self] in self?.awaitTurn() }
    }

    /// 곡 끝에서 두드리던 손가락이 연출을 건너뛰지 않게 처음 잠깐은 무시한다.
    @objc private func stopSpinning() {
        guard CACurrentMediaTime() - shownAt > 0.7 else { return }
        awaitTurn()
    }

    /// 바늘을 들고, 손으로 돌리기를 기다린다.
    private func awaitTurn() {
        guard stage == .spinning else { return }
        stage = .ready
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        disc.liftArm()
        disc.enableTurning(label: "디스크. 돌려서 결과 보기", sound: .rising)
        say("디스크를 시계 반대 방향으로 돌려 결과 보기")
        UIView.animate(withDuration: 0.35, delay: 0.2, options: .allowUserInteraction) {
            for view in [self.header, self.footer] { view.alpha = 1 }
        }
    }

    private func turned() {
        switch stage {
        case .ready: showScore()
        case .scored: leave()
        default: break
        }
    }

    private func showScore() {
        disc.reveal(animated: true)
        UIView.animate(withDuration: 0.6, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0,
                       options: .allowUserInteraction) { self.disc.transform = .identity }
        UIView.animate(withDuration: 0.2) { self.hint.alpha = 0 }
        for (index, bubble) in bubbles.enumerated() {
            // 디스크 가장자리에서 떨어져 나와 부푼다.
            bubble.view.pop(from: CGPoint(x: -bubble.x * 0.55, y: -bubble.y * 0.55), delay: 0.2 + Double(index) * 0.11)
        }
        UIView.animate(withDuration: 0.4, delay: 0.9, options: .allowUserInteraction) { self.notices.alpha = 1 }
        stage = .scored
        // 첫 번째로 돌리던 손이 그대로 나가기까지 이어지지 않게 점수를 본 뒤에 받는다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.awaitExit() }
        UIAccessibility.post(notification: .layoutChanged, argument: bubbles.first?.view)
    }

    private func awaitExit() {
        stage = .scored
        disc.enableTurning(label: "디스크. \(disc.summary). 돌려서 곡 선택으로 나가기", sound: .falling)
        say("한 번 더 돌려 곡 선택으로")
    }

    private func leave() {
        stage = .leaving
        isUserInteractionEnabled = false
        for (index, bubble) in bubbles.enumerated() { bubble.view.burst(delay: Double(index) * 0.04) }
        UIView.animate(withDuration: 0.3) {
            for view in [self.header, self.notices, self.footer, self.hint] { view.alpha = 0 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in self?.quit() }
    }

    private func say(_ text: String) {
        hint.say(text, symbol: "arrow.counterclockwise")
        hint.alpha = 0
        UIView.animate(withDuration: 0.35, delay: 0.1, options: .allowUserInteraction) { self.hint.alpha = 1 }
    }
}
