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

final class PauseOverlay: Overlay {
    init(chart: Chart, wide: Bool = false, resume: @escaping () -> Void, restart: @escaping () -> Void,
         calibrate: @escaping () -> Void, quit: @escaping () -> Void) {
        super.init(wide: wide)
        let title = UI.label("일시정지", size: 34, weight: .bold, serif: true)
        let song = UI.label("\(chart.title) · \(chart.level.name) \(chart.level.levelText)", size: 15, alpha: 0.6)
        content.addArrangedSubview(title)
        content.addArrangedSubview(song)
        content.setCustomSpacing(wide ? 20 : 36, after: song)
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
    init(chart: Chart, keeper: ScoreKeeper, tag: String = "", notices: [String], wide: Bool = false,
         retry: @escaping () -> Void, calibrate: @escaping () -> Void, quit: @escaping () -> Void) {
        super.init(wide: wide)
        let theme = SongTheme.of(chart.song.id)
        // 세로 화면은 한 줄로, 가로 화면은 왼쪽(점수)·오른쪽(통계·버튼) 두 칸으로 놓는다.
        let content = UIStackView()
        content.axis = .vertical
        content.spacing = 8
        let actions = UIStackView()
        actions.axis = .vertical
        actions.spacing = 8

        let song = UI.label(chart.title, size: 19, weight: .semibold)
        let level = UI.label("\(chart.level.name) · Lv.\(chart.level.levelText)", size: 13, weight: .bold,
                             color: chart.level.color.pigment)
        let grade = UI.label(keeper.grade, size: wide ? 80 : 104, weight: .heavy, color: theme.accent.pigment, serif: true)
        let badge = keeper.isAllPerfect ? "ALL PERFECT" : keeper.isFullCombo ? "FULL COMBO" : ""
        let score = UI.label(keeper.scoreText, size: wide ? 38 : 46, weight: .light, serif: true)
        [song, level].forEach(content.addArrangedSubview)
        if !tag.isEmpty {
            // 마스터 기록 도전·채보 모드
            let label = UI.label(size: 11, weight: .heavy, color: keeper.master ? NoteArt.pairGold.pigment : Theme.ink)
            label.attributedText = NSAttributedString(string: tag, attributes: [.kern: 2])
            content.addArrangedSubview(label)
        }
        content.addArrangedSubview(grade)
        if !badge.isEmpty {
            let label = UI.label(size: 13, weight: .heavy)
            label.attributedText = NSAttributedString(string: badge, attributes: [.kern: 3])
            content.addArrangedSubview(label)
        }
        content.addArrangedSubview(score)
        let bonus = keeper.bonus > 0 && !keeper.master ? ["플라워 보너스 +\(keeper.bonus.formatted())"] : []
        for notice in bonus + notices {
            content.addArrangedSubview(UI.label(notice, size: 14, weight: .medium, color: theme.accent.pigment))
        }

        let stats = UI.row([
            stat("PERFECT", "\(keeper.perfect)", UIColor(hex: 0x5ee0ff).pigment),
            stat("GOOD", "\(keeper.good)", UIColor(hex: 0xffd166).pigment),
            stat("MISS", "\(keeper.miss)", UIColor(hex: 0xff5ea8).pigment),
        ], spacing: 8)
        let detail = UI.label(String(format: "정확도 %.2f%%  ·  최대 콤보 %d", keeper.accuracy, keeper.maxCombo),
                              size: 13, alpha: 0.6)
        actions.addArrangedSubview(stats)
        actions.addArrangedSubview(detail)
        actions.setCustomSpacing(wide ? 16 : 24, after: detail)
        actions.addArrangedSubview(UI.button("다시 하기", symbol: "arrow.counterclockwise",
                                             style: .primary, action: retry))
        actions.addArrangedSubview(UI.button("곡 선택", symbol: "square.grid.2x2",
                                             style: .secondary, action: quit))
        actions.addArrangedSubview(UI.button("입력 보정 \(InputOffset.text)", symbol: "metronome",
                                             style: .plain, action: calibrate))
        if wide {
            self.content.axis = .horizontal
            self.content.spacing = 32
            self.content.alignment = .center
            self.content.distribution = .fillEqually
        } else {
            self.content.spacing = 18
        }
        self.content.addArrangedSubview(content)
        self.content.addArrangedSubview(actions)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func stat(_ name: String, _ value: String, _ color: UIColor) -> UIView {
        let box = UI.column([
            UI.label(value, size: 24, weight: .semibold, serif: true),
            UI.label(name, size: 11, weight: .bold, color: color),
        ], spacing: 2)
        box.isLayoutMarginsRelativeArrangement = true
        box.directionalLayoutMargins = .init(top: 10, leading: 4, bottom: 10, trailing: 4)
        box.backgroundColor = .white
        box.layer.cornerRadius = 14
        box.layer.borderWidth = 1
        box.layer.borderColor = Theme.ink.withAlphaComponent(0.12).cgColor
        return box
    }
}
