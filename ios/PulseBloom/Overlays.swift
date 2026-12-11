import UIKit

/// 게임 화면 위에 덮는 블러 화면의 공통 틀
class Overlay: UIView {
    let content = UIStackView()

    init() {
        super.init(frame: .zero)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        content.axis = .vertical
        content.spacing = 12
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
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -36),
        ])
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

final class PauseOverlay: Overlay {
    init(chart: Chart, resume: @escaping () -> Void, restart: @escaping () -> Void,
         calibrate: @escaping () -> Void, quit: @escaping () -> Void) {
        super.init()
        let title = UI.label("일시정지", size: 34, weight: .bold, rounded: true)
        let song = UI.label("\(chart.title) · \(chart.level.name)", size: 15, alpha: 0.6)
        content.addArrangedSubview(title)
        content.addArrangedSubview(song)
        content.setCustomSpacing(36, after: song)
        content.addArrangedSubview(UI.button("계속하기", symbol: "play.fill", style: .primary, action: resume))
        content.addArrangedSubview(UI.row([
            UI.button("다시", symbol: "arrow.counterclockwise", style: .secondary, action: restart),
            UI.button("나가기", symbol: "xmark", style: .secondary, action: quit),
        ], spacing: 12))
        content.addArrangedSubview(UI.button("입력 보정 \(InputOffset.text)", symbol: "metronome",
                                             style: .plain, action: calibrate))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

final class ResultOverlay: Overlay {
    init(chart: Chart, keeper: ScoreKeeper, notices: [String],
         retry: @escaping () -> Void, calibrate: @escaping () -> Void, quit: @escaping () -> Void) {
        super.init()
        let theme = SongTheme.of(chart.song.id)
        content.spacing = 8

        let song = UI.label(chart.title, size: 19, weight: .semibold)
        let level = UI.label("\(chart.level.name) · Lv.\(chart.level.level)", size: 13, weight: .bold,
                             color: chart.level.color)
        let grade = UI.label(keeper.grade, size: 104, weight: .heavy, color: theme.accent, rounded: true)
        let badge = keeper.isAllPerfect ? "ALL PERFECT" : keeper.isFullCombo ? "FULL COMBO" : ""
        let score = UI.label(keeper.finalScore.formatted(), size: 46, weight: .light, rounded: true)
        [song, level, grade].forEach(content.addArrangedSubview)
        if !badge.isEmpty {
            content.addArrangedSubview(UI.label(badge, size: 14, weight: .heavy, rounded: true))
        }
        content.addArrangedSubview(score)
        let bonus = keeper.bonus > 0 ? ["플라워 보너스 +\(keeper.bonus.formatted())"] : []
        for notice in bonus + notices {
            content.addArrangedSubview(UI.label(notice, size: 14, weight: .medium, color: theme.accent))
        }

        let stats = UI.row([
            stat("PERFECT", "\(keeper.perfect)", UIColor(hex: 0x5ee0ff)),
            stat("GOOD", "\(keeper.good)", UIColor(hex: 0xffd166)),
            stat("MISS", "\(keeper.miss)", UIColor(hex: 0xff5ea8)),
        ], spacing: 8)
        let detail = UI.label(String(format: "정확도 %.2f%%  ·  최대 콤보 %d", keeper.accuracy, keeper.maxCombo),
                              size: 13, alpha: 0.6)
        content.setCustomSpacing(18, after: content.arrangedSubviews.last ?? score)
        content.addArrangedSubview(stats)
        content.addArrangedSubview(detail)
        content.setCustomSpacing(24, after: detail)
        content.addArrangedSubview(UI.button("다시 하기", symbol: "arrow.counterclockwise",
                                             style: .primary, action: retry))
        content.addArrangedSubview(UI.button("곡 선택", symbol: "square.grid.2x2",
                                             style: .secondary, action: quit))
        content.addArrangedSubview(UI.button("입력 보정 \(InputOffset.text)", symbol: "metronome",
                                             style: .plain, action: calibrate))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func stat(_ name: String, _ value: String, _ color: UIColor) -> UIView {
        let box = UI.column([
            UI.label(value, size: 24, weight: .semibold, rounded: true),
            UI.label(name, size: 11, weight: .bold, color: color),
        ], spacing: 2)
        box.isLayoutMarginsRelativeArrangement = true
        box.directionalLayoutMargins = .init(top: 10, leading: 4, bottom: 10, trailing: 4)
        box.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        box.layer.cornerRadius = 14
        return box
    }
}
