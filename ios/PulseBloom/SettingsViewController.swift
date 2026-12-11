import UIKit

/// 소리, 프레임, 채보 크기 설정. 곡 선택 화면에서 시트로 연다.
final class SettingsViewController: UIViewController {
    /// 음악 볼륨이 바뀌면 곡 선택 화면의 미리듣기에도 바로 반영한다.
    var onMusicVolumeChange: (Float) -> Void = { _ in }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(hex: 0x16102a)
        overrideUserInterfaceStyle = .dark

        let title = UI.label("설정", size: 24, weight: .bold, rounded: true)
        title.textAlignment = .left

        // 효과음
        let effectSlider = slider(Settings.effectVolume) { Settings.effectVolume = $0 }
        effectSlider.isEnabled = Settings.hitSound
        let hitSwitch = UISwitch()
        hitSwitch.isOn = Settings.hitSound
        hitSwitch.onTintColor = UIColor(hex: 0xb9a2ff)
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
        autoSwitch.onTintColor = UIColor(hex: 0xb9a2ff)
        autoSwitch.addAction(UIAction { _ in Settings.autoplay = autoSwitch.isOn }, for: .valueChanged)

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

        // 채보 크기
        let sizes = UISegmentedControl(items: Settings.NoteSize.allCases.map(\.title))
        sizes.selectedSegmentIndex = Settings.noteSize.rawValue
        sizes.addAction(UIAction { _ in
            Settings.noteSize = Settings.NoteSize(rawValue: sizes.selectedSegmentIndex) ?? .medium
        }, for: .valueChanged)

        let stack = UI.column([
            title,
            section("효과음", [row("터치 효과음", hitSwitch), row("효과음 크기", effectSlider)]),
            section("음악", [row("음악 크기", musicSlider)]),
            section("플레이", [row("자동 플레이", autoSwitch),
                             note("켜면 노트를 자동으로 칩니다. 채보 구경용이라 기록은 저장되지 않아요")]),
            section("프레임", [frames,
                              note("이 기기의 화면은 최대 \(maximum)fps · 무제한은 화면 최대치로 그립니다")]),
            section("채보 크기", [sizes]),
        ], spacing: 22)
        stack.alignment = .fill

        let done = UI.button("완료", style: .primary) { [weak self] in self?.dismiss(animated: true) }

        let scroll = UIScrollView()
        for subview in [scroll, done] {
            view.addSubview(subview)
            subview.translatesAutoresizingMaskIntoConstraints = false
        }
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

    private func slider(_ value: Float, changed: @escaping (Float) -> Void) -> UISlider {
        let slider = UISlider()
        slider.value = value
        slider.minimumTrackTintColor = UIColor(hex: 0xb9a2ff)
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

    private func note(_ text: String) -> UILabel {
        let label = UI.label(text, size: 12, alpha: 0.5)
        label.textAlignment = .left
        label.numberOfLines = 0
        return label
    }

    private func section(_ title: String, _ items: [UIView]) -> UIView {
        let header = UI.label(title.uppercased(), size: 12, weight: .bold, alpha: 0.5)
        header.textAlignment = .left
        let body = UI.column(items, spacing: 12)
        body.isLayoutMarginsRelativeArrangement = true
        body.directionalLayoutMargins = .init(top: 14, leading: 16, bottom: 14, trailing: 16)
        body.backgroundColor = UIColor.white.withAlphaComponent(0.07)
        body.layer.cornerRadius = 16
        return UI.column([header, body], spacing: 8)
    }
}
