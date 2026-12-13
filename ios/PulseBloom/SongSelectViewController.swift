import AVFoundation
import UIKit

/// 곡 선택 화면. 팩마다 디스크가 하나씩 있다.
/// 디스크를 꾹 누른 채 돌려 곡을 고르고, 좌우로 넘겨 다음 디스크(팩)로 간다.
/// 개발자 베타에서는 위아래로 넘겨 모드(레이닝·플로잉)를 바꾼다.
final class SongSelectViewController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    /// 앱에 들어 있는 모든 곡
    private let allSongs: [Song]
    /// 지금 보이는 팩과 그 곡들. 튜토리얼·개발자 베타 설정에 따라 바뀐다.
    private var packs: [(name: String, songs: [Song])] = []
    private var packIndex = 0
    /// 팩마다 디스크에서 고른 곡
    private var songIndex: [String: Int] = [:]
    private var mode: GameMode = .raining
    /// 곡마다 마지막으로 고른 난이도
    private var chosen: [String: Int] = [:]
    private lazy var preview = DiscPlayer(volume: Settings.musicVolume * 0.75)
    private var openedFromLaunchArguments = false

    private let background = PaperView()
    private let carousel = UIScrollView()
    private var discs: [DiscView] = []
    private let modeLabel = UI.label(size: 12, weight: .heavy, serif: true)
    private let modeHint = UI.label(size: 10, weight: .semibold, alpha: 0.45)
    private let packLabel = UI.label(size: 11, weight: .bold, alpha: 0.6)
    private let titleLabel = UI.label(size: 27, weight: .bold, serif: true)
    private let detailLabel = UI.label(size: 13, alpha: 0.6)
    private let levels = UIStackView()
    private let gradeLabel = UI.label(size: 30, weight: .heavy, serif: true)
    private let scoreLabel = UI.label(size: 19, weight: .bold)
    private let recordCaption = UI.label(size: 11, weight: .bold, alpha: 0.55)
    private let dots = UIPageControl()
    private let modifierRow = UIStackView()
    private let levelHint = UI.label(size: 10, weight: .semibold, alpha: 0.45)
    private var playButton: UIButton?
    /// 곡마다 마스터 기록 도전 중인지. TORMENT·SPECIAL 칸을 꾹 누르면 켜진다.
    private var master: [String: Bool] = [:]
    /// 마지막으로 디스크를 배치한 크기. 스크롤 중에 위치를 되돌리지 않기 위해 기억한다.
    private var carouselSize = CGSize.zero

    /// 상자에서 꺼낸 앨범(팩). 처음 열 때 이 디스크를 보여준다.
    private let startPack: String?
    /// 상자 화면으로 돌아가기
    var onClose: (() -> Void)?

    init(songs: [Song], startPack: String? = nil) {
        self.allSongs = songs
        self.startPack = startPack
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    private var songs: [Song] { packs.isEmpty ? [] : packs[packIndex].songs }
    private var selected: Int {
        guard !packs.isEmpty else { return 0 }
        return min(songIndex[packs[packIndex].name] ?? 0, songs.count - 1)
    }
    private var currentSong: Song { songs[selected] }

    override func viewDidLoad() {
        super.viewDidLoad()

        let wordmark = UILabel()
        let italic = UI.font(size: 24, weight: .semibold, serif: true).fontDescriptor
            .withSymbolicTraits([.traitItalic, .traitBold]).map { UIFont(descriptor: $0, size: 24) }
        wordmark.attributedText = NSAttributedString(
            string: "Aquarelle",
            attributes: [.kern: 1, .font: italic ?? UI.font(size: 24, weight: .semibold, serif: true),
                         .foregroundColor: Theme.ink])
        var gear = UIButton.Configuration.filled()
        gear.image = UIImage(systemName: "metronome")
        gear.baseBackgroundColor = Theme.ink.withAlphaComponent(0.07)
        gear.baseForegroundColor = Theme.ink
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
        var back = UIButton.Configuration.plain()
        back.image = UIImage(systemName: "chevron.left")
        back.preferredSymbolConfigurationForImage = .init(pointSize: 17, weight: .semibold)
        back.baseForegroundColor = Theme.ink
        back.contentInsets = .init(top: 8, leading: 0, bottom: 8, trailing: 4)
        let close = UIButton(configuration: back, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            switch entry {
            case .choosing:
                stopPreview()
                onClose?()
            case .armed: gather()
            case .gathering, .launching: break
            }
        })
        closeButton = close
        close.accessibilityLabel = "상자로 돌아가기"
        close.isHidden = onClose == nil
        close.translatesAutoresizingMaskIntoConstraints = false
        close.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        close.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        let header = UIStackView(arrangedSubviews: [close, wordmark, UIView(), calibrate, settings])
        header.setCustomSpacing(4, after: close)
        header.alignment = .center
        header.spacing = 10

        carousel.isPagingEnabled = true
        carousel.showsHorizontalScrollIndicator = false
        carousel.showsVerticalScrollIndicator = false
        carousel.alwaysBounceVertical = false
        carousel.clipsToBounds = false      // 디스크를 화면 가운데로 내릴 때 그림자가 잘리지 않게
        carousel.delegate = self
        mode = Settings.developerBeta ? (GameMode(rawValue: UserDefaults.standard.string(forKey: "gameMode") ?? "") ?? .raining) : .raining
        if mode == .crowning { mode = .raining }
        loadVisibleSongs()

        // 위아래로 넘겨 모드 바꾸기 (개발자 베타)
        for direction in [UISwipeGestureRecognizer.Direction.up, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipeMode(_:)))
            swipe.direction = direction
            swipe.delegate = self
            view.addGestureRecognizer(swipe)
        }
        modeHint.text = "위아래로 넘겨 모드 바꾸기"
        let modeBox = UI.column([modeLabel, modeHint], spacing: 1)
        modeBox.alignment = .center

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
        record.backgroundColor = Theme.ink.withAlphaComponent(0.05)
        record.layer.cornerRadius = 16

        // 바탕은 차분하게: 먹색 캡슐 버튼 하나. 수채화는 디스크와 고른 난이도에만 쓴다.
        var start = UIButton.Configuration.filled()
        start.title = "시작"
        start.image = UIImage(systemName: "play.fill")
        start.imagePadding = 8
        start.preferredSymbolConfigurationForImage = .init(pointSize: 14, weight: .bold)
        start.cornerStyle = .capsule
        start.baseBackgroundColor = Theme.ink
        start.baseForegroundColor = Watercolor.paper
        start.titleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = UI.font(size: 17, weight: .bold)
            attributes.uiKit.kern = 2
            return attributes
        }
        let play = UIButton(configuration: start, primaryAction: UIAction { [weak self] _ in
            self?.scatter()
        })
        play.heightAnchor.constraint(equalToConstant: 58).isActive = true
        playButton = play

        modifierRow.spacing = 6
        modifierRow.distribution = .fillEqually
        for modifier in Modifier.allCases {
            modifierRow.addArrangedSubview(modifierChip(modifier))
        }
        levelHint.textAlignment = .center
        dots.isUserInteractionEnabled = false
        dots.pageIndicatorTintColor = Theme.ink.withAlphaComponent(0.18)
        dots.currentPageIndicatorTintColor = Theme.ink.withAlphaComponent(0.7)

        let panel = UI.column([packLabel, titleLabel, detailLabel, dots, levels, levelHint, modifierRow, record, play],
                              spacing: 14)
        self.modeBox = modeBox
        dusty = [wordmark, calibrate, settings, modeBox, panel]
        DustView.prepare()
        panel.setCustomSpacing(4, after: packLabel)
        panel.setCustomSpacing(4, after: titleLabel)
        panel.setCustomSpacing(8, after: detailLabel)
        panel.setCustomSpacing(18, after: record)
        panel.setCustomSpacing(6, after: levels)

        for subview in [background, header, carousel, modeBox, panel] {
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
            modeBox.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            modeBox.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            carousel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 30),
            carousel.bottomAnchor.constraint(equalTo: panel.topAnchor, constant: -4),
            carousel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            carousel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
            panel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),
            panel.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
            levels.heightAnchor.constraint(equalToConstant: 60),
        ])
        var hint = UIButton.Configuration.plain()
        hint.title = "디스크를 시계 방향으로 돌려 시작"
        hint.image = UIImage(systemName: "arrow.clockwise")
        hint.imagePadding = 8
        hint.preferredSymbolConfigurationForImage = .init(pointSize: 14, weight: .semibold)
        hint.baseForegroundColor = Theme.ink.withAlphaComponent(0.7)
        hint.titleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = UI.font(size: 15, weight: .semibold)
            return attributes
        }
        turnHint.configuration = hint
        turnHint.isUserInteractionEnabled = false
        turnHint.accessibilityTraits = .staticText
        turnHint.alpha = 0
        view.addSubview(turnHint)
        turnHint.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            turnHint.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            turnHint.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -72),
        ])
        refresh(animated: false)
    }

    /// 게임으로 들어가는 단계. `armed`는 디스크와 뒤로 가기만 남고 바늘이 내려온 상태
    private enum Entry { case choosing, armed, gathering, launching }
    private var entry = Entry.choosing
    /// 시작을 누르면 먼지처럼 흩어지는 뷰들
    private var dusty: [UIView] = []
    private var dust: DustView?
    private let turnHint = UIButton()
    private weak var closeButton: UIButton?

    private var modeBox: UIView?
    /// 디스크를 돌리는 중에는 위아래 넘기기를 모드 전환으로 보지 않는다.
    private var spinning = false

    /// 보이는 팩을 다시 정하고 디스크를 새로 깐다. 보던 팩이 남아 있으면 그대로 둔다.
    private func loadVisibleSongs() {
        let current = packs.isEmpty ? nil : packs[packIndex].name
        packs = Pack.all.filter { $0.isVisible() }.map { pack in
            (pack.name, pack.songIDs.compactMap { id in allSongs.first { $0.id == id } })
        }.filter { !$0.songs.isEmpty }
        packIndex = packs.firstIndex { $0.name == (current ?? startPack) } ?? 0
        discs.forEach { $0.removeFromSuperview() }
        discs = packs.enumerated().map { index, pack in
            let disc = DiscView(packName: pack.name, songs: pack.songs, selected: songIndex[pack.name] ?? 0)
            disc.onSelect = { [weak self] song in
                guard let self else { return }
                songIndex[pack.name] = song
                guard index == packIndex else { return }
                refresh(animated: true)
                // 돌리는 중에는 손을 떼기 전에도 다음 곡으로 이어진다.
                if spinning { playPreview() }
            }
            disc.onTurn = { [weak self] angle, duration in
                self?.preview.turn(by: angle, over: duration)
            }
            disc.onSettle = { [weak self] _ in
                guard let self, index == packIndex else { return }
                playPreview()
            }
            disc.onSpinningChange = { [weak self] spinning in
                self?.carousel.isScrollEnabled = !spinning
                self?.spinning = spinning
                self?.preview.hold(spinning)
            }
            disc.onLaunch = { [weak self] in self?.launch() }
            // 돌릴수록 미리듣기가 물러나고 디스크 소리가 앞으로 나온다.
            disc.onLaunchTurn = { [weak self] amount in
                self?.preview.volume = Settings.musicVolume * 0.75 * Float(1 - 0.65 * amount)
            }
            carousel.addSubview(disc)
            return disc
        }
        dots.numberOfPages = packs.count
        dots.isHidden = packs.count < 2
        // 베타가 꺼지면 플로잉도 끈다.
        if !Settings.developerBeta { mode = .raining }
        carouselSize = .zero      // 다음 레이아웃에서 디스크 위치를 다시 잡는다
        view.setNeedsLayout()
    }

    /// 설정에서 튜토리얼·베타 곡을 켜고 끄면, 또는 튜토리얼을 다 끝내고 돌아오면 부른다.
    private func reloadSongs() {
        let before = packs.flatMap { $0.songs.map(\.id) }
        let modeBefore = mode
        loadVisibleSongs()
        guard packs.flatMap({ $0.songs.map(\.id) }) != before || mode != modeBefore else { return }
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
        for (index, disc) in discs.enumerated() {
            disc.transform = .identity
            disc.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: height)
        }
        carousel.contentSize = CGSize(width: width * CGFloat(packs.count), height: height)
        carousel.contentOffset = CGPoint(x: CGFloat(packIndex) * width, y: 0)
        fadeDiscs()
    }

    /// 넘기는 중인 디스크는 작고 흐리게
    private func fadeDiscs() {
        let width = carousel.bounds.width
        guard width > 0 else { return }
        for (index, disc) in discs.enumerated() {
            let distance = min(abs(carousel.contentOffset.x - CGFloat(index) * width) / width, 1)
            let scale = 1 - 0.18 * distance
            disc.transform = CGAffineTransform(scaleX: scale, y: scale)
            disc.alpha = 1 - 0.6 * distance
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        resetEntry()
        // 게임에서 돌아오면 새 기록을 보여준다. 튜토리얼을 다 끝냈으면 목록에서 빠진다.
        if !songs.isEmpty { reloadSongs() }
        refresh(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 화면 확인용: -autoplay -song dear-to-my-love -difficulty torment
        if ProcessInfo.processInfo.arguments.contains("-autoplay"), !openedFromLaunchArguments {
            openedFromLaunchArguments = true
            // 숨겨진 곡(베타·튜토리얼)도 실행 인자로는 바로 연다.
            let id = UserDefaults.standard.string(forKey: "song")
            let song = allSongs.first { $0.id == id } ?? currentSong
            let name = UserDefaults.standard.string(forKey: "difficulty")
            let level = song.charts.first { $0.difficulty == name } ?? song.charts[0]
            let options = PlayOptions(master: UserDefaults.standard.bool(forKey: "master") && PlayOptions.canMaster(level),
                                      modifiers: Settings.modifiers)
            present(GameViewController.make(song: song, level: level, calibrating: false, options: options),
                    animated: true)
            return
        }
        playPreview()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.contentOffset.y != 0 { scrollView.contentOffset.y = 0 }
        fadeDiscs()
        guard scrollView.isDragging || scrollView.isDecelerating, scrollView.bounds.width > 0 else { return }
        let page = Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded())
        let index = min(max(page, 0), packs.count - 1)
        if index != packIndex {
            packIndex = index
            UISelectionFeedbackGenerator().selectionChanged()
            refresh(animated: true)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { playPreview() }

    /// 앱이 뒤로 갈 때만 `fading: false`로 바로 끊는다.
    func stopPreview(fading: Bool = true) {
        preview.stop(fading: fading)
    }

    private func playPreview() {
        guard !packs.isEmpty else { return }
        let song = currentSong
        guard let url = Self.audio(of: song) else { return }
        preview.play(url, start: song.preview)
        preview.prepare(packs[packIndex].songs.compactMap { song in
            Self.audio(of: song).map { ($0, song.preview) }
        })
    }

    private static func audio(of song: Song) -> URL? {
        Bundle.main.url(forResource: song.id, withExtension: "mp3")
    }

    private func openSettings() {
        let settings = SettingsViewController()
        settings.onMusicVolumeChange = { [weak self] value in self?.preview.volume = value * 0.75 }
        settings.onSongsChange = { [weak self] in self?.reloadSongs() }
        if let sheet = settings.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(settings, animated: true)
    }

    private var levelIndex: Int {
        let song = currentSong
        return min(chosen[song.id] ?? 0, song.charts.count - 1)
    }

    private func refresh(animated: Bool) {
        guard !packs.isEmpty else { return }
        let song = currentSong
        // 바탕은 곡과 상관없이 맑은 종이. 곡 색은 디스크에만 번진다.
        let name = NSAttributedString(string: packs[packIndex].name.uppercased(), attributes: [.kern: 3])
        packLabel.attributedText = name
        modeBox?.isHidden = !Settings.developerBeta
        modeLabel.text = "▲  \(mode.title)  ▼"
        modeLabel.textColor = mode == .flowing ? UIColor(hex: 0x2a8fa8) : Theme.ink
        titleLabel.text = song.title
        let length = String(format: "%d:%02d", Int(song.duration) / 60, Int(song.duration) % 60)
        detailLabel.text = [song.subtitle, "\(Int(song.bpm.rounded())) BPM", length]
            .filter { !$0.isEmpty }.joined(separator: "  ·  ")
        dots.currentPage = packIndex

        let crowded = song.charts.count >= 5
        levels.spacing = crowded ? 6 : 8
        levels.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, level) in song.charts.enumerated() {
            levels.addArrangedSubview(levelButton(level, index: index, crowded: crowded))
        }

        let level = song.charts[levelIndex]
        let options = playOptions
        let best = Records().best(song: song.id,
                                  difficulty: options.recordKey(mode: mode, difficulty: level.difficulty))
        gradeLabel.text = best?.grade ?? "–"
        gradeLabel.textColor = best == nil ? Theme.ink.withAlphaComponent(0.3)
                                           : options.master ? NoteArt.pairGold.pigment
                                           : SongTheme.of(song.id).accent.pigment
        let caption = options.master ? "마스터 기록" : "최고 기록"
        recordCaption.text = best?.fullCombo == true ? "\(caption) · FULL COMBO" : caption
        scoreLabel.text = best.map {
            options.master ? String(format: "%.2f", Double($0.score) / 100) : $0.score.formatted()
        } ?? "아직 없음"
        levelHint.text = options.master ? "마스터 기록 도전 중 · 판정이 더 까다로워요"
            : song.charts.contains(where: PlayOptions.canMaster) ? "TORMENT · SPECIAL 칸을 꾹 눌러 마스터 기록에 도전" : " "
        levelHint.textColor = options.master ? NoteArt.pairGold.pigment : Theme.ink
        playButton?.configuration?.title = options.master ? "마스터 도전" : "시작"
        for case let chip as UIButton in modifierRow.arrangedSubviews { chip.setNeedsUpdateConfiguration() }
    }

    /// 난이도 칸. 안 고른 칸은 흰 카드, 고른 칸은 먹색 위에 그 난이도 색 물감이 아래에서 번진다.
    private func levelButton(_ level: Difficulty, index: Int, crowded: Bool) -> UIButton {
        let isSelected = index == levelIndex
        var config = UIButton.Configuration.filled()
        config.title = level.levelText
        config.subtitle = isSelected && master[currentSong.id] == true ? "MASTER" : level.name
        config.titleAlignment = .center
        config.titlePadding = 1
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: crowded ? 2 : 6,
                                                       bottom: 6, trailing: crowded ? 2 : 6)
        config.background.cornerRadius = 14
        if isSelected {
            config.background.backgroundColor = Theme.ink
            config.background.image = Self.glow(level.color)
            config.background.imageContentMode = .scaleToFill
            config.background.strokeWidth = 0
        } else {
            config.background.backgroundColor = .white
            config.background.strokeColor = Theme.ink.withAlphaComponent(0.12)
            config.background.strokeWidth = 1
        }
        config.baseForegroundColor = isSelected ? .white : Theme.ink
        let nameColor = isSelected ? level.color.mixed(with: .white, 0.45) : level.color.pigment
        config.titleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = UI.font(size: crowded ? 18 : 20, weight: .black)
            return attributes
        }
        config.subtitleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = UI.font(size: crowded ? 8.5 : 10, weight: .bold)
            attributes.foregroundColor = nameColor
            attributes.uiKit.kern = crowded ? 0.3 : 1
            return attributes
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            chosen[currentSong.id] = index
            master[currentSong.id] = false
            UISelectionFeedbackGenerator().selectionChanged()
            refresh(animated: false)
        })
        if PlayOptions.canMaster(level) {
            button.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(holdLevel(_:))))
            button.tag = index
        }
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.subtitleLabel?.adjustsFontSizeToFitWidth = true
        button.subtitleLabel?.minimumScaleFactor = 0.65
        button.accessibilityLabel = "\(level.name) \(level.levelText)"
        button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        return button
    }

    /// 고른 난이도 칸 아래쪽에 번지는 물감
    private static var glows: [UIColor: UIImage] = [:]
    private static func glow(_ color: UIColor) -> UIImage {
        if let image = glows[color] { return image }
        let size = CGSize(width: 90, height: 64)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            var random = Watercolor.Random("glow")
            Watercolor.blot(center: CGPoint(x: size.width * 0.5, y: size.height * 1.22), radius: size.width * 0.5,
                            color: color, in: context.cgContext, random: &random, layers: 12, opacity: 0.05, edge: false)
        }
        .blurred(radius: 9)
        glows[color] = image
        return image
    }

    private func openGame(calibrating: Bool) {
        stopPreview()
        let song = currentSong
        present(GameViewController.make(song: song, level: song.charts[levelIndex], calibrating: calibrating,
                                        mode: mode, options: playOptions),
                animated: true)
    }

    // MARK: - 축음기 진입

    /// 디스크와 뒤로 가기만 남기고 화면을 먼지처럼 흩는다. 이제 디스크를 돌리면 게임이 시작된다.
    private func scatter() {
        guard entry == .choosing, !spinning, !carousel.isDragging, !carousel.isDecelerating,
              discs.indices.contains(packIndex) else { return }
        entry = .armed
        carousel.isScrollEnabled = false
        closeButton?.accessibilityLabel = "곡 선택으로 돌아가기"
        let disc = discs[packIndex]
        if !UIAccessibility.isReduceMotionEnabled {
            let theme = SongTheme.of(currentSong.id)
            let middle = disc.convert(CGPoint(x: disc.bounds.midX, y: disc.bounds.midY), to: view)
            dust = DustView(of: dusty, in: view, around: middle, tints: [theme.accent.pigment, theme.top])
        }
        if let dust {
            view.insertSubview(dust, aboveSubview: carousel)
            dusty.forEach { $0.alpha = 0 }
            dust.scatter()
        }
        // 빈 화면 한가운데 쪽으로 디스크를 내린다.
        let shift = view.bounds.height * 0.46 - disc.convert(CGPoint(x: 0, y: disc.bounds.midY), to: view).y
        UIView.animate(withDuration: 0.8, delay: 0, options: .curveEaseInOut) {
            self.dusty.forEach { $0.alpha = 0 }
            self.carousel.transform = CGAffineTransform(translationX: 0, y: max(shift, 0))
        }
        UIView.animate(withDuration: 0.5, delay: 1.5) { self.turnHint.alpha = 1 }
        disc.arm()
        UIAccessibility.post(notification: .screenChanged, argument: disc)
    }

    /// 뒤로 가기: 흩어진 화면을 다시 모은다.
    private func gather() {
        entry = .gathering
        discs[packIndex].disarm()
        UIView.animate(withDuration: 0.6, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.turnHint.alpha = 0
            self.carousel.transform = .identity
            if self.dust == nil { self.dusty.forEach { $0.alpha = 1 } }
        } completion: { _ in
            if self.dust == nil { self.finishGathering() }
        }
        dust?.gather { [weak self] in self?.finishGathering() }
    }

    private func finishGathering() {
        guard entry == .gathering else { return }
        resetEntry()
        UIAccessibility.post(notification: .screenChanged, argument: playButton)
    }

    private func launch() {
        guard entry == .armed else { return }
        entry = .launching
        stopPreview()
        UIView.animate(withDuration: 0.3, delay: 0, options: .beginFromCurrentState) {
            self.turnHint.alpha = 0
            self.closeButton?.alpha = 0
        }
        // 디스크가 도는 것을 잠깐 보여주고 넘어간다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, entry == .launching, presentedViewController == nil else { return }
            openGame(calibrating: false)
        }
    }

    /// 곡을 고르는 평소 화면으로 바로 되돌린다.
    private func resetEntry() {
        guard entry != .choosing else { return }
        entry = .choosing
        preview.volume = Settings.musicVolume * 0.75
        dust?.removeFromSuperview()
        dust = nil
        dusty.forEach { $0.alpha = 1 }
        closeButton?.alpha = 1
        closeButton?.accessibilityLabel = "상자로 돌아가기"
        turnHint.alpha = 0
        carousel.transform = .identity
        carousel.isScrollEnabled = true
        discs.forEach { $0.disarm() }
    }

    // MARK: - 마스터 기록 · 채보 모드

    private var playOptions: PlayOptions {
        let song = currentSong
        let canMaster = PlayOptions.canMaster(song.charts[levelIndex])
        return PlayOptions(master: canMaster && master[song.id] == true, modifiers: Settings.modifiers)
    }

    /// TORMENT·SPECIAL 칸을 꾹 누르면 마스터 기록 도전. 다시 꾹 누르면 꺼진다.
    @objc private func holdLevel(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, let button = press.view else { return }
        let song = currentSong
        let wasMaster = chosen[song.id] == button.tag && master[song.id] == true
        chosen[song.id] = button.tag
        master[song.id] = !wasMaster
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        refresh(animated: false)
    }

    private func modifierChip(_ modifier: Modifier) -> UIButton {
        let chip = UIButton(configuration: .plain())
        chip.configurationUpdateHandler = { button in
            let on = Settings.modifiers.contains(modifier)
            var config = UIButton.Configuration.filled()
            config.title = modifier.title
            config.contentInsets = .init(top: 7, leading: 2, bottom: 7, trailing: 2)
            config.background.cornerRadius = 11
            config.background.backgroundColor = on ? Theme.ink : .white
            config.background.strokeColor = Theme.ink.withAlphaComponent(on ? 0 : 0.12)
            config.background.strokeWidth = 1
            config.baseForegroundColor = on ? Watercolor.paper : Theme.ink.withAlphaComponent(0.6)
            config.titleTextAttributesTransformer = .init { attributes in
                var attributes = attributes
                attributes.font = UI.font(size: 11, weight: .bold)
                return attributes
            }
            button.configuration = config
            button.accessibilityTraits = on ? [.button, .selected] : .button
        }
        chip.titleLabel?.adjustsFontSizeToFitWidth = true
        chip.addAction(UIAction { [weak self] _ in
            var set = Settings.modifiers
            if set.contains(modifier) {
                set.remove(modifier)
            } else {
                set.insert(modifier)
                // 페이드인과 페이드아웃은 같이 켜면 노트가 아예 안 보인다.
                if modifier == .fadeIn { set.remove(.fadeOut) }
                if modifier == .fadeOut { set.remove(.fadeIn) }
            }
            Settings.modifiers = set
            UISelectionFeedbackGenerator().selectionChanged()
            self?.refresh(animated: false)
        }, for: .primaryActionTriggered)
        chip.accessibilityLabel = "\(modifier.title) 모드"
        return chip
    }

    // MARK: - 모드 (개발자 베타)

    @objc private func swipeMode(_ swipe: UISwipeGestureRecognizer) {
        guard Settings.developerBeta, presentedViewController == nil, !spinning, entry == .choosing else { return }
        let modes: [GameMode] = [.raining, .flowing]
        let index = modes.firstIndex(of: mode) ?? 0
        let step = swipe.direction == .up ? 1 : -1
        mode = modes[(index + step + modes.count) % modes.count]
        UserDefaults.standard.set(mode.rawValue, forKey: "gameMode")
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        // 넘긴 방향으로 글자가 빠져나가고 새 모드가 들어온다.
        let offset: CGFloat = swipe.direction == .up ? -14 : 14
        UIView.animate(withDuration: 0.12, animations: {
            self.modeLabel.transform = CGAffineTransform(translationX: 0, y: offset)
            self.modeLabel.alpha = 0
        }, completion: { _ in
            self.refresh(animated: true)
            self.modeLabel.transform = CGAffineTransform(translationX: 0, y: -offset)
            UIView.animate(withDuration: 0.18) {
                self.modeLabel.transform = .identity
                self.modeLabel.alpha = 1
            }
        })
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !spinning && carousel.isScrollEnabled
    }
}
