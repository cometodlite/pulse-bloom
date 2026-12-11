import AVFoundation
import UIKit

/// 곡 선택 화면. 커버를 좌우로 넘겨 곡을 고르고, 난이도를 고른 뒤 시작한다.
final class SongSelectViewController: UIViewController, UIScrollViewDelegate {
    /// 앱에 들어 있는 모든 곡
    private let allSongs: [Song]
    /// 지금 보이는 곡 (팩 순서). 튜토리얼·개발자 베타 설정에 따라 바뀐다.
    private var songs: [Song] = []
    private var packOf: [String: String] = [:]
    private var selected = 0
    /// 곡마다 마지막으로 고른 난이도
    private var chosen: [String: Int] = [:]
    private var preview: PreviewPlayer?
    private var openedFromLaunchArguments = false

    private let background = GradientView()
    private let carousel = UIScrollView()
    private var covers: [UIView] = []
    private let packLabel = UI.label(size: 11, weight: .heavy, alpha: 0.55, rounded: true)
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
        self.allSongs = songs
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
        loadVisibleSongs()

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
        dots.isUserInteractionEnabled = false

        let panel = UI.column([packLabel, titleLabel, detailLabel, dots, levels, record, play], spacing: 12)
        panel.setCustomSpacing(2, after: packLabel)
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

    /// 보이는 곡 목록을 다시 정하고 커버를 새로 깐다. 고르던 곡이 남아 있으면 그대로 둔다.
    private func loadVisibleSongs() {
        let current = songs.isEmpty ? nil : songs[selected].id
        let visible = Pack.visibleSongs(from: allSongs)
        songs = visible.map(\.song)
        packOf = Dictionary(uniqueKeysWithValues: visible.map { ($0.song.id, $0.pack) })
        selected = songs.firstIndex { $0.id == current } ?? 0
        covers.forEach { $0.removeFromSuperview() }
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
        dots.numberOfPages = songs.count
        carouselSize = .zero      // 다음 레이아웃에서 커버 위치를 다시 잡는다
        view.setNeedsLayout()
    }

    /// 설정에서 튜토리얼·베타 곡을 켜고 끄면, 또는 튜토리얼을 다 끝내고 돌아오면 부른다.
    private func reloadSongs() {
        let before = songs.map(\.id)
        loadVisibleSongs()
        guard songs.map(\.id) != before else { return }
        refresh(animated: false)
        if presentedViewController == nil || presentedViewController is SettingsViewController {
            stopPreview()
            playPreview()
        }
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
        // 게임에서 돌아오면 새 기록을 보여준다. 튜토리얼을 다 끝냈으면 목록에서 빠진다.
        if !songs.isEmpty { reloadSongs() }
        refresh(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 화면 확인용: -autoplay -song want-you -difficulty torment
        if ProcessInfo.processInfo.arguments.contains("-autoplay"), !openedFromLaunchArguments {
            openedFromLaunchArguments = true
            // 숨겨진 곡(베타·튜토리얼)도 실행 인자로는 바로 연다.
            let id = UserDefaults.standard.string(forKey: "song")
            let song = allSongs.first { $0.id == id } ?? songs[selected]
            let name = UserDefaults.standard.string(forKey: "difficulty")
            let level = song.charts.first { $0.difficulty == name } ?? song.charts[0]
            present(GameViewController.make(song: song, level: level, calibrating: false), animated: true)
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
        // 웹과 같은 먹먹한 미리듣기 (700Hz 저역 통과 + 30초 반복)
        guard let player = try? PreviewPlayer(url: url, start: song.preview,
                                              volume: Settings.musicVolume * 0.75),
              (try? player.play()) != nil else { return }
        preview = player
    }

    private func openSettings() {
        let settings = SettingsViewController()
        settings.onMusicVolumeChange = { [weak self] value in self?.preview?.volume = value * 0.75 }
        settings.onSongsChange = { [weak self] in self?.reloadSongs() }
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
        packLabel.text = packOf[song.id].map { "PACK · \($0)" } ?? ""
        packLabel.textColor = SongTheme.of(song.id).accent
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
        present(GameViewController.make(song: song, level: song.charts[levelIndex], calibrating: calibrating),
                animated: true)
    }
}
