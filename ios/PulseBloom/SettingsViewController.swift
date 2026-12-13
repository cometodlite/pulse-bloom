import UIKit

/// 소리, 프레임, 채보 크기 설정. 곡 선택 화면에서 시트로 연다.
final class SettingsViewController: UIViewController {
    /// 음악 볼륨이 바뀌면 곡 선택 화면의 미리듣기에도 바로 반영한다.
    var onMusicVolumeChange: (Float) -> Void = { _ in }
    /// 보이는 곡이 바뀌면 (튜토리얼·개발자 베타) 곡 선택 화면을 다시 그린다.
    var onSongsChange: () -> Void = {}
    private let betaStatus = UI.label(size: 12, alpha: 0.5)

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        let paper = PaperView()
        paper.frame = view.bounds
        paper.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(paper)

        let title = UI.label("설정", size: 24, weight: .bold, serif: true)
        title.textAlignment = .left

        // 효과음
        let effectSlider = slider(Settings.effectVolume) { Settings.effectVolume = $0 }
        effectSlider.isEnabled = Settings.hitSound
        let hitSwitch = UISwitch()
        hitSwitch.isOn = Settings.hitSound
        hitSwitch.onTintColor = Self.violet
        hitSwitch.addAction(UIAction { _ in
            Settings.hitSound = hitSwitch.isOn
            effectSlider.isEnabled = hitSwitch.isOn
        }, for: .valueChanged)

        let musicSlider = slider(Settings.musicVolume) { [weak self] value in
            Settings.musicVolume = value
            self?.onMusicVolumeChange(value)
        }

        // 자동 플레이
        let autoSwitch = UISwitch()
        autoSwitch.isOn = Settings.autoplay
        autoSwitch.onTintColor = Self.violet
        autoSwitch.addAction(UIAction { _ in Settings.autoplay = autoSwitch.isOn }, for: .valueChanged)

        // 곡 목록
        let tutorialSwitch = UISwitch()
        tutorialSwitch.isOn = Settings.showTutorial
        tutorialSwitch.onTintColor = Self.violet
        tutorialSwitch.addAction(UIAction { [weak self] _ in
            Settings.showTutorial = tutorialSwitch.isOn
            self?.onSongsChange()
        }, for: .valueChanged)

        // 개발자 베타
        let codeField = UITextField()
        codeField.placeholder = "코드"
        codeField.keyboardType = .numberPad
        codeField.textColor = Theme.ink
        codeField.backgroundColor = Theme.ink.withAlphaComponent(0.05)
        codeField.layer.cornerRadius = 12
        codeField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        codeField.leftViewMode = .always
        codeField.heightAnchor.constraint(equalToConstant: 40).isActive = true
        var enter = UIButton.Configuration.filled()
        enter.title = "확인"
        enter.baseBackgroundColor = Theme.ink
        enter.baseForegroundColor = Watercolor.paper
        enter.cornerStyle = .capsule
        let submit = { [weak self] in
            guard let self else { return }
            if Settings.unlockDeveloperBeta(code: codeField.text ?? "") {
                codeField.text = ""
                codeField.resignFirstResponder()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onSongsChange()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                betaStatus.text = "코드가 맞지 않아요"
                betaStatus.textColor = UIColor(hex: 0xff7c93).pigment
                return
            }
            updateBetaStatus()
        }
        let enterButton = UIButton(configuration: enter, primaryAction: UIAction { _ in submit() })
        // 숫자 키패드에는 완료 키가 없어서, 키패드 위에 닫기·확인 막대를 붙인다
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.items = [
            UIBarButtonItem(title: "닫기", primaryAction: UIAction { _ in codeField.resignFirstResponder() }),
            UIBarButtonItem(systemItem: .flexibleSpace),
            UIBarButtonItem(title: "확인", primaryAction: UIAction { _ in submit() }),
        ]
        bar.sizeToFit()
        codeField.inputAccessoryView = bar
        codeField.addAction(UIAction { [weak self] _ in self?.revealCodeField() }, for: .editingDidBegin)
        let codeRow = UIStackView(arrangedSubviews: [codeField, enterButton])
        codeRow.spacing = 10
        let lockButton = UI.button("베타 기능 다시 숨기기", style: .secondary) { [weak self] in
            Settings.developerBeta = false
            self?.onSongsChange()
            self?.updateBetaStatus()
        }
        betaStatus.textAlignment = .left
        betaStatus.numberOfLines = 0
        self.codeRow = codeRow
        self.lockButton = lockButton
        updateBetaStatus()

        // 프레임
        let rates = Settings.frameRates
        let maximum = UIScreen.main.maximumFramesPerSecond
        let frames = UISegmentedControl(items: rates.map { $0 == 0 ? "무제한" : "\($0)" })
        frames.selectedSegmentIndex = rates.firstIndex(of: Settings.frameRate) ?? rates.count - 1
        for (index, rate) in rates.enumerated() where rate > maximum {
            frames.setEnabled(false, forSegmentAt: index)
        }
        frames.addAction(UIAction { _ in
            Settings.frameRate = rates[frames.selectedSegmentIndex]
        }, for: .valueChanged)

        // 노트 속도
        let speedValue = UI.label(size: 16, weight: .semibold)
        let speedStepper = UIStepper()
        speedStepper.minimumValue = Settings.noteSpeeds.lowerBound
        speedStepper.maximumValue = Settings.noteSpeeds.upperBound
        speedStepper.stepValue = Settings.noteSpeedStep
        speedStepper.value = Settings.noteSpeed
        speedStepper.accessibilityLabel = "노트 속도"
        let showSpeed = {
            speedValue.text = String(format: "%.1f배", Settings.noteSpeed)
            speedStepper.accessibilityValue = speedValue.text
        }
        showSpeed()
        speedStepper.addAction(UIAction { _ in
            Settings.noteSpeed = speedStepper.value
            showSpeed()
        }, for: .valueChanged)
        speedValue.setContentHuggingPriority(.required, for: .horizontal)
        let speedControl = UIStackView(arrangedSubviews: [speedValue, speedStepper])
        speedControl.alignment = .center
        speedControl.spacing = 12
        speedControl.setContentHuggingPriority(.required, for: .horizontal)

        // 채보 크기
        let sizes = UISegmentedControl(items: Settings.NoteSize.allCases.map(\.title))
        sizes.selectedSegmentIndex = Settings.noteSize.rawValue
        sizes.addAction(UIAction { _ in
            Settings.noteSize = Settings.NoteSize(rawValue: sizes.selectedSegmentIndex) ?? .medium
        }, for: .valueChanged)

        // 카메라 연출
        let camera = UISegmentedControl(items: Settings.CameraMotion.allCases.map(\.title))
        camera.selectedSegmentIndex = Settings.cameraMotion.rawValue
        camera.addAction(UIAction { _ in
            Settings.cameraMotion = Settings.CameraMotion(rawValue: camera.selectedSegmentIndex) ?? .full
        }, for: .valueChanged)

        let stack = UI.column([
            title,
            section("효과음", [row("터치 효과음", hitSwitch), row("효과음 크기", effectSlider)]),
            section("음악", [row("음악 크기", musicSlider)]),
            section("곡 목록", [row("튜토리얼 보이기", tutorialSwitch),
                               note("튜토리얼은 두 난이도를 다 하면 자동으로 숨겨져요")]),
            section("플레이", [row("자동 플레이", autoSwitch),
                             note("켜면 노트를 자동으로 칩니다. 채보 구경용이라 기록은 저장되지 않아요")]),
            section("프레임", [frames,
                              note("이 기기의 화면은 최대 \(maximum)fps · 무제한은 화면 최대치로 그립니다")]),
            section("노트 속도", [row("내려오는 속도", speedControl),
                               note("1.0배가 채보의 원래 속도예요. 음악과 판정은 바뀌지 않아요")]),
            section("채보 크기", [sizes]),
            section("카메라 연출", [camera,
                                note("채보에 따라 화면이 기울거나 줌인돼요. 어지러우면 약하게나 끄기로 바꾸세요")]),
            section("개발자 베타", [codeRow, lockButton, betaStatus]),
            section("크레딧", Self.credits.map { credit($0.name, $0.role) }),
            section("앱 정보", [credit("버전", Self.version)]),
        ], spacing: 22)
        stack.alignment = .fill

        let done = UI.button("완료", style: .primary) { [weak self] in self?.dismiss(animated: true) }

        let scroll = UIScrollView()
        for subview in [scroll, done] {
            view.addSubview(subview)
            subview.translatesAutoresizingMaskIntoConstraints = false
        }
        // 키패드가 올라오면 가려지는 만큼 스크롤 여백을 늘려 코드 칸·확인 버튼이 보이게
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification,
                                               object: nil, queue: .main) { [weak self] note in
            guard let self, let scroll = self.scroll,
                  let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            self.keyboardTop = end.minY
            let keyboard = scroll.convert(end, from: nil)
            let overlap = max(0, scroll.bounds.maxY - keyboard.minY)
            scroll.contentInset.bottom = overlap
            scroll.verticalScrollIndicatorInsets.bottom = overlap
            if overlap > 0 { self.revealCodeField() }
        }
        scroll.keyboardDismissMode = .interactive
        self.scroll = scroll
        scroll.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor, constant: 24),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: done.topAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -24),
            done.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
            done.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),
            done.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
        ])
    }

    private var codeRow: UIView?
    private weak var scroll: UIScrollView?
    private var keyboardTop = CGFloat.greatestFiniteMagnitude

    /// 키패드가 다 올라온 뒤 코드 칸이 보이도록 스크롤
    private func revealCodeField() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let scroll, let row = codeRow?.superview,
                  codeRow?.isHidden == false, scroll.contentInset.bottom > 0 else { return }
            // 코드 칸 아래 끝이 키패드(위 막대 포함)보다 24pt 위에 오도록 올린다
            let bottom = row.convert(row.bounds, to: nil).maxY
            let push = bottom + 24 - keyboardTop
            guard push > 0 else { return }
            let maxY = scroll.contentSize.height + scroll.contentInset.bottom - scroll.bounds.height
            let y = min(scroll.contentOffset.y + push, max(maxY, scroll.contentOffset.y))
            scroll.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        }
    }
    private var lockButton: UIView?

    private func updateBetaStatus() {
        let on = Settings.developerBeta
        codeRow?.isHidden = on
        lockButton?.isHidden = !on
        betaStatus.textColor = Theme.ink.withAlphaComponent(0.5)
        betaStatus.text = on ? "베타 기능이 열렸어요 · 곡 선택 화면의 FLOWING 모드"
                             : "코드를 넣으면 다듬는 중인 기능을 미리 써 볼 수 있어요"
    }

    private func slider(_ value: Float, changed: @escaping (Float) -> Void) -> UISlider {
        let slider = UISlider()
        slider.value = value
        slider.minimumTrackTintColor = Self.violet
        slider.addAction(UIAction { _ in changed(slider.value) }, for: .valueChanged)
        slider.widthAnchor.constraint(equalToConstant: 170).isActive = true
        return slider
    }

    private func row(_ title: String, _ control: UIView) -> UIView {
        let label = UI.label(title, size: 16, weight: .medium)
        label.textAlignment = .left
        let row = UIStackView(arrangedSubviews: [label, control])
        row.alignment = .center
        row.spacing = 12
        return row
    }

    /// 스위치·슬라이더에 쓰는 보랏빛 물감
    private static let violet = UIColor(hex: 0x8a6fc9)

    /// 예: "0.6 (빌드 2)". 프로젝트 설정의 버전을 그대로 읽는다.
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (빌드 \(build))"
    }()

    /// 만든 사람들
    static let credits: [(name: String, role: String)] = [
        ("Luna-1o", "앱·웹 개발자 & 곡 제공자"),
        ("laikai", "웹 개발자"),
        ("Redo", "일러스트레이터"),
        ("InStar", "채보가 · 곡 제공자"),
    ]

    private func credit(_ name: String, _ role: String) -> UIView {
        let who = UI.label(name, size: 16, weight: .semibold)
        who.textAlignment = .left
        let what = UI.label(role, size: 13, alpha: 0.55)
        what.textAlignment = .right
        let row = UIStackView(arrangedSubviews: [who, what])
        row.alignment = .firstBaseline
        row.distribution = .equalSpacing
        return row
    }

    private func note(_ text: String) -> UILabel {
        let label = UI.label(text, size: 12, alpha: 0.5)
        label.textAlignment = .left
        label.numberOfLines = 0
        return label
    }

    private func section(_ title: String, _ items: [UIView]) -> UIView {
        let header = UI.label(size: 11, weight: .bold, alpha: 0.6)
        header.attributedText = NSAttributedString(string: title.uppercased(), attributes: [.kern: 1.2])
        header.textAlignment = .left
        let body = UI.column(items, spacing: 12)
        body.isLayoutMarginsRelativeArrangement = true
        body.directionalLayoutMargins = .init(top: 14, leading: 16, bottom: 14, trailing: 16)
        body.backgroundColor = .white
        body.layer.cornerRadius = 16
        body.layer.borderWidth = 1
        body.layer.borderColor = Theme.ink.withAlphaComponent(0.12).cgColor
        return UI.column([header, body], spacing: 8)
    }
}
