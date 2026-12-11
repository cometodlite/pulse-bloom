import AVFoundation
import UIKit

/// 곡 선택 화면. 커버를 좌우로 넘겨 곡을 고르고, 난이도를 고른 뒤 시작한다.
final class SongSelectViewController: UIViewController, UIScrollViewDelegate {
    private let songs: [Song]
    private var selected = 0
    /// 곡마다 마지막으로 고른 난이도
    private var chosen: [String: Int] = [:]
    private var preview: AVAudioPlayer?
    private var openedFromLaunchArguments = false

    private let background = GradientView()
    private let carousel = UIScrollView()
    private var covers: [UIView] = []
    private let titleLabel = UI.label(size: 26, weight: .bold, rounded: true)
    private let detailLabel = UI.label(size: 13, alpha: 0.6)
    private let levels = UIStackView()
    private let gradeLabel = UI.label(size: 30, weight: .heavy, rounded: true)
    private let scoreLabel = UI.label(size: 20, weight: .medium, rounded: true)
    private let recordCaption = UI.label(size: 11, weight: .semibold, alpha: 0.5)
    private let dots = UIPageControl()
    private let coverSide: CGFloat = 248
    /// 마지막으로 커버를 배치한 크기. 스크롤 중에 위치를 되돌리지 않기 위해 기억한다.
    private var carouselSize = CGSize.zero

    init(songs: [Song]) {
        self.songs = songs
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()

        let wordmark = UILabel()
        wordmark.attributedText = NSAttributedString(
            string: "PULSE BLOOM",
            attributes: [.kern: 4, .font: UI.font(size: 15, weight: .heavy, rounded: true),
                         .foregroundColor: UIColor.white])
        var gear = UIButton.Configuration.filled()
        gear.image = UIImage(systemName: "metronome")
        gear.baseBackgroundColor = UIColor.white.withAlphaComponent(0.12)
        gear.baseForegroundColor = .white
        gear.cornerStyle = .capsule
        let calibrate = UIButton(configuration: gear, primaryAction: UIAction { [weak self] _ in
            self?.openGame(calibrating: true)
        })
        calibrate.accessibilityLabel = "입력 보정"
        gear.image = UIImage(systemName: "gearshape.fill")
        let settings = UIButton(configuration: gear, primaryAction: UIAction { [weak self] _ in
            self?.openSettings()
        })
        settings.accessibilityLabel = "설정"
        let header = UIStackView(arrangedSubviews: [wordmark, UIView(), calibrate, settings])
        header.alignment = .center
        header.spacing = 10

        carousel.isPagingEnabled = true
        carousel.showsHorizontalScrollIndicator = false
        carousel.delegate = self
        covers = songs.map { song in
            let image = UIImageView(image: BloomArt.cover(for: song, side: coverSide))
            image.layer.cornerRadius = coverSide / 2
            image.clipsToBounds = true
            let holder = UIView()
            holder.layer.shadowColor = SongTheme.of(song.id).accent.cgColor
            holder.layer.shadowOpacity = 0.55
            holder.layer.shadowRadius = 28
            holder.layer.shadowOffset = .zero
            holder.addSubview(image)
            image.frame = CGRect(x: 0, y: 0, width: coverSide, height: coverSide)
            carousel.addSubview(holder)
            return holder
        }

        levels.spacing = 8
        levels.distribution = .fillEqually

        gradeLabel.setContentHuggingPriority(.required, for: .horizontal)
        scoreLabel.textAlignment = .right
        recordCaption.textAlignment = .right
        let record = UIStackView(arrangedSubviews: [
            gradeLabel, UIView(), UI.column([recordCaption, scoreLabel], spacing: 2),
        ])
        record.alignment = .center
        record.isLayoutMarginsRelativeArrangement = true
        record.directionalLayoutMargins = .init(top: 10, leading: 20, bottom: 10, trailing: 20)
        record.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        record.layer.cornerRadius = 18

        let play = UI.button("시작", symbol: "play.fill", style: .primary) { [weak self] in
            self?.openGame(calibrating: false)
        }
        dots.numberOfPages = songs.count
        dots.isUserInteractionEnabled = false

        let panel = UI.column([titleLabel, detailLabel, dots, levels, record, play], spacing: 12)
        panel.setCustomSpacing(4, after: titleLabel)
        panel.setCustomSpacing(6, after: detailLabel)

        for subview in [background, header, carousel, panel] {
            view.addSubview(subview)
            subview.translatesAutoresizingMaskIntoConstraints = false
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: view.topAnchor),
            background.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
            header.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
            calibrate.widthAnchor.constraint(equalToConstant: 42),
            calibrate.heightAnchor.constraint(equalToConstant: 42),
            settings.widthAnchor.constraint(equalToConstant: 42),
            settings.heightAnchor.constraint(equalToConstant: 42),
            carousel.topAnchor.constraint(equalTo: header.bottomAnchor),
            carousel.bottomAnchor.constraint(equalTo: panel.topAnchor, constant: -4),
            carousel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            carousel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
            panel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),
            panel.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
            levels.heightAnchor.constraint(equalToConstant: 56),
        ])
        refresh(animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard carousel.bounds.size != carouselSize else { return }
        carouselSize = carousel.bounds.size
        let width = carousel.bounds.width
        let height = carousel.bounds.height
        let side = min(coverSide, height - 40)
        for (index, cover) in covers.enumerated() {
            cover.transform = .identity
            cover.frame = CGRect(x: CGFloat(index) * width + (width - coverSide) / 2,
                                 y: (height - coverSide) / 2, width: coverSide, height: coverSide)
            let scale = side / coverSide
            cover.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        carousel.contentSize = CGSize(width: width * CGFloat(songs.count), height: height)
        carousel.contentOffset.x = CGFloat(selected) * width
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 게임에서 돌아오면 새 기록을 보여준다.
        refresh(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 화면 확인용: -autoplay -song want-you -difficulty torment
        if ProcessInfo.processInfo.arguments.contains("-autoplay"), !openedFromLaunchArguments {
            openedFromLaunchArguments = true
            let id = UserDefaults.standard.string(forKey: "song")
            selected = songs.firstIndex { $0.id == id } ?? 0
            let name = UserDefaults.standard.string(forKey: "difficulty")
            chosen[songs[selected].id] = songs[selected].charts.firstIndex { $0.difficulty == name } ?? 0
            openGame(calibrating: false)
            return
        }
        playPreview()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.isDragging || scrollView.isDecelerating, scrollView.bounds.width > 0 else { return }
        let page = Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded())
        let index = min(max(page, 0), songs.count - 1)
        if index != selected {
            selected = index
            UISelectionFeedbackGenerator().selectionChanged()
            refresh(animated: true)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { playPreview() }

    func stopPreview() {
        preview?.stop()
        preview = nil
    }

    private func playPreview() {
        let song = songs[selected]
        guard let url = Bundle.main.url(forResource: song.id, withExtension: "mp3") else { return }
        if preview?.url == url, preview?.isPlaying == true { return }
        stopPreview()
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player.currentTime = song.preview
        player.numberOfLoops = -1
        player.volume = 0
        player.play()
        player.setVolume(Settings.musicVolume * 0.75, fadeDuration: 0.6)
        preview = player
    }

    private func openSettings() {
        let settings = SettingsViewController()
        settings.onMusicVolumeChange = { [weak self] value in self?.preview?.volume = value * 0.75 }
        if let sheet = settings.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(settings, animated: true)
    }

    private var levelIndex: Int {
        let song = songs[selected]
        return min(chosen[song.id] ?? 0, song.charts.count - 1)
    }

    private func refresh(animated: Bool) {
        let song = songs[selected]
        background.apply(SongTheme.of(song.id), animated: animated)
        titleLabel.text = song.title
        let length = String(format: "%d:%02d", Int(song.duration) / 60, Int(song.duration) % 60)
        detailLabel.text = [song.subtitle, "\(Int(song.bpm.rounded())) BPM", length]
            .filter { !$0.isEmpty }.joined(separator: "  ·  ")
        dots.currentPage = selected

        levels.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, level) in song.charts.enumerated() {
            levels.addArrangedSubview(levelButton(level, index: index))
        }

        let level = song.charts[levelIndex]
        let best = Records().best(song: song.id, difficulty: level.difficulty)
        gradeLabel.text = best?.grade ?? "–"
        gradeLabel.textColor = best == nil ? UIColor.white.withAlphaComponent(0.35)
                                           : SongTheme.of(song.id).accent
        recordCaption.text = best?.fullCombo == true ? "최고 기록 · FULL COMBO" : "최고 기록"
        scoreLabel.text = best.map { $0.score.formatted() } ?? "아직 없음"
    }

    private func levelButton(_ level: Difficulty, index: Int) -> UIButton {
        let isSelected = index == levelIndex
        var config = UIButton.Configuration.filled()
        config.title = "\(level.level)"
        config.subtitle = level.name
        config.titleAlignment = .center
        config.baseBackgroundColor = isSelected ? level.color : UIColor.white.withAlphaComponent(0.08)
        config.baseForegroundColor = isSelected ? Theme.ink : level.color
        config.background.cornerRadius = 16
        config.cornerStyle = .fixed
        config.titleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = UI.font(size: 20, weight: .heavy, rounded: true)
            return attributes
        }
        config.subtitleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = UI.font(size: 10, weight: .bold, rounded: true)
            return attributes
        }
        return UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            chosen[songs[selected].id] = index
            UISelectionFeedbackGenerator().selectionChanged()
            refresh(animated: false)
        })
    }

    private func openGame(calibrating: Bool) {
        stopPreview()
        let song = songs[selected]
        let game = GameViewController(chart: Chart(song: song, level: song.charts[levelIndex]),
                                      startsInCalibration: calibrating)
        game.modalPresentationStyle = .fullScreen
        game.modalTransitionStyle = .crossDissolve
        present(game, animated: true)
    }
}
