import AVFoundation
import UIKit

/// 첫 화면. 종이 위에 PACK 1 상자가 놓여 있다.
/// 상자를 누르면 뚜껑이 열리며 상자 안을 위에서 내려다보고,
/// 안에 든 BEGIN 앨범(디스크가 꽂힌 슬리브)을 누르면 곡 선택 화면이 열린다.
/// 앨범을 누르기 전까지는 메인 화면 음악을 먹먹하게(미리듣기와 같은 저역 통과) 튼다.
final class PackBoxViewController: UIViewController {
    private let songs: [Song]
    private let packName = "PACK 1"
    private let albumPack = "BEGIN"
    private var music: PreviewPlayer?
    private var isOpen = false
    private var busy = false

    private let background = PaperView()
    private let stage = UIView()
    // 닫힌 상자 (비스듬히 앞에서 본 모습)
    private let closedBox = UIView()
    private let lid = UIView()
    private let body = UIView()
    // 열린 상자 (위에서 내려다본 모습)
    private let openBox = UIView()
    private let album = UIView()
    private let disc = UIView()
    private let hint = UI.label(size: 12, weight: .semibold, alpha: 0.45)
    private let wordmark = UILabel()
    /// 앱을 켤 때 한 번 나오는 물감 번짐 인트로 (-autoplay, -nointro 면 건너뜀)
    private var intro: IntroView?

    /// 상자에 번지는 물감 색: BEGIN 곡들의 색
    private static let pigments: [UIColor] = [UIColor(hex: 0x6c9bd2), UIColor(hex: 0xe58fa6), UIColor(hex: 0x8fc7b5)]
    private static let kraft = UIColor(hex: 0xe9dccf)
    private static let kraftDeep = UIColor(hex: 0xd8c5b4)

    init(songs: [Song]) {
        self.songs = songs
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    override func viewDidLoad() {
        super.viewDidLoad()
        wordmark.attributedText = NSAttributedString(
            string: "Aquarelle",
            attributes: [.kern: 1, .font: IntroView.wordmarkFont(size: 30), .foregroundColor: Theme.ink])
        wordmark.textAlignment = .center
        hint.textAlignment = .center

        for subview in [background, wordmark, stage, hint] {
            view.addSubview(subview)
            subview.translatesAutoresizingMaskIntoConstraints = false
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: view.topAnchor),
            background.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            wordmark.topAnchor.constraint(equalTo: safe.topAnchor, constant: 28),
            wordmark.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stage.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stage.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 10),
            stage.widthAnchor.constraint(equalToConstant: 320),
            stage.heightAnchor.constraint(equalToConstant: 360),
            hint.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -36),
            hint.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])

        buildClosedBox()
        buildOpenBox()
        showClosed()

        let arguments = ProcessInfo.processInfo.arguments
        if !arguments.contains("-autoplay"), !arguments.contains("-nointro") {
            let intro = IntroView(frame: view.bounds)
            intro.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            intro.onFinish = { [weak self] in
                self?.wordmark.alpha = 1
                self?.intro = nil
            }
            wordmark.alpha = 0
            view.addSubview(intro)
            self.intro = intro
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 화면 확인용: -autoplay 면 바로 곡 선택으로
        if ProcessInfo.processInfo.arguments.contains("-autoplay"), presentedViewController == nil {
            openSongSelect(animated: false)
            return
        }
        if let intro {
            view.layoutIfNeeded()
            intro.wordmarkTarget = wordmark.frame
            intro.play()
        }
        if presentedViewController == nil { playMusic() }
    }

    // MARK: - 닫힌 상자

    private func buildClosedBox() {
        closedBox.frame = CGRect(x: 30, y: 70, width: 260, height: 230)
        stage.addSubview(closedBox)

        body.frame = CGRect(x: 10, y: 50, width: 240, height: 180)
        body.backgroundColor = Self.kraft
        body.layer.cornerRadius = 10
        body.layer.borderWidth = 1
        body.layer.borderColor = Theme.ink.withAlphaComponent(0.12).cgColor
        body.clipsToBounds = true
        body.layer.shadowOpacity = 0
        let wash = UIImageView(image: Self.washImage(size: body.bounds.size, seed: "box"))
        wash.frame = body.bounds
        body.addSubview(wash)
        let name = UI.label(size: 30, weight: .heavy, serif: true)
        name.attributedText = NSAttributedString(string: packName, attributes: [.kern: 1.2])
        let sub = UI.label(size: 11, weight: .bold, alpha: 0.55)
        sub.attributedText = NSAttributedString(string: albumPack, attributes: [.kern: 3])
        let labels = UI.column([name, sub], spacing: 2)
        labels.alignment = .center
        labels.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(labels)
        NSLayoutConstraint.activate([
            labels.centerXAnchor.constraint(equalTo: body.centerXAnchor),
            labels.centerYAnchor.constraint(equalTo: body.centerYAnchor, constant: 8),
        ])

        // 그림자는 상자 바깥에 따로 (body 가 clipsToBounds 라서)
        let shadow = UIView(frame: body.frame)
        shadow.backgroundColor = Self.kraft
        shadow.layer.cornerRadius = 10
        shadow.layer.shadowColor = Theme.ink.cgColor
        shadow.layer.shadowOpacity = 0.14
        shadow.layer.shadowRadius = 18
        shadow.layer.shadowOffset = CGSize(width: 0, height: 12)
        closedBox.addSubview(shadow)
        closedBox.addSubview(body)

        // 뚜껑: 위쪽 모서리를 축으로 뒤로 젖혀진다.
        lid.bounds = CGRect(x: 0, y: 0, width: 256, height: 56)
        lid.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        lid.layer.position = CGPoint(x: 130, y: 0)
        lid.backgroundColor = Self.kraftDeep
        lid.layer.cornerRadius = 10
        lid.layer.borderWidth = 1
        lid.layer.borderColor = Theme.ink.withAlphaComponent(0.14).cgColor
        let band = UIView(frame: CGRect(x: 0, y: 46, width: 256, height: 10))
        band.backgroundColor = Theme.ink.withAlphaComponent(0.06)
        lid.addSubview(band)
        lid.clipsToBounds = true
        closedBox.addSubview(lid)

        closedBox.isAccessibilityElement = true
        closedBox.accessibilityLabel = "\(packName) 상자 열기"
        closedBox.accessibilityTraits = .button
        closedBox.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapBox)))
    }

    // MARK: - 열린 상자 (위에서 본 모습)

    private func buildOpenBox() {
        openBox.frame = CGRect(x: 10, y: 30, width: 300, height: 300)
        openBox.backgroundColor = Self.kraft
        openBox.layer.cornerRadius = 16
        openBox.layer.borderWidth = 1
        openBox.layer.borderColor = Theme.ink.withAlphaComponent(0.12).cgColor
        openBox.layer.shadowColor = Theme.ink.cgColor
        openBox.layer.shadowOpacity = 0.12
        openBox.layer.shadowRadius = 16
        openBox.layer.shadowOffset = CGSize(width: 0, height: 10)
        stage.addSubview(openBox)

        // 상자 바닥: 테두리보다 한 톤 깊고, 안쪽 벽에 그늘이 진다.
        let floor = UIView(frame: openBox.bounds.insetBy(dx: 16, dy: 16))
        floor.backgroundColor = Self.kraftDeep
        floor.layer.cornerRadius = 8
        floor.clipsToBounds = true
        let inner = CAGradientLayer()
        inner.frame = floor.bounds
        inner.type = .radial
        inner.startPoint = CGPoint(x: 0.5, y: 0.5)
        inner.endPoint = CGPoint(x: 1.15, y: 1.15)
        inner.colors = [UIColor.clear.cgColor, Theme.ink.withAlphaComponent(0.16).cgColor]
        floor.layer.addSublayer(inner)
        openBox.addSubview(floor)

        // 앨범에 꽂힌 디스크: 슬리브 오른쪽으로 반쯤 나와 있다.
        let sleeve: CGFloat = 176
        disc.frame = CGRect(x: 0, y: 0, width: sleeve - 8, height: sleeve - 8)
        disc.layer.cornerRadius = disc.bounds.width / 2
        disc.backgroundColor = Theme.ink
        for ring in stride(from: 0.92, through: 0.5, by: -0.14) {
            let groove = CAShapeLayer()
            let r = disc.bounds.width / 2 * ring
            groove.path = UIBezierPath(arcCenter: CGPoint(x: disc.bounds.midX, y: disc.bounds.midY), radius: r,
                                       startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
            groove.fillColor = UIColor.clear.cgColor
            groove.strokeColor = UIColor.white.withAlphaComponent(0.08).cgColor
            groove.lineWidth = 1
            disc.layer.addSublayer(groove)
        }
        let label = UIImageView(image: Self.washImage(size: CGSize(width: 56, height: 56), seed: "label"))
        label.backgroundColor = Watercolor.paper
        label.frame = CGRect(x: 0, y: 0, width: 56, height: 56)
        label.center = CGPoint(x: disc.bounds.midX, y: disc.bounds.midY)
        label.layer.cornerRadius = 28
        label.clipsToBounds = true
        disc.addSubview(label)
        let hole = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        hole.center = label.center
        hole.backgroundColor = Self.kraftDeep
        hole.layer.cornerRadius = 4
        disc.addSubview(hole)

        album.frame = CGRect(x: 0, y: 0, width: sleeve + 60, height: sleeve)
        album.center = CGPoint(x: openBox.bounds.midX - 12, y: openBox.bounds.midY)
        disc.center = CGPoint(x: sleeve / 2 + 52, y: sleeve / 2)
        album.addSubview(disc)

        let cover = UIView(frame: CGRect(x: 0, y: 0, width: sleeve, height: sleeve))
        cover.backgroundColor = .white
        cover.layer.cornerRadius = 6
        cover.layer.borderWidth = 1
        cover.layer.borderColor = Theme.ink.withAlphaComponent(0.12).cgColor
        cover.layer.shadowColor = Theme.ink.cgColor
        cover.layer.shadowOpacity = 0.18
        cover.layer.shadowRadius = 8
        cover.layer.shadowOffset = CGSize(width: 2, height: 6)
        let art = UIImageView(image: Self.washImage(size: cover.bounds.size, seed: "album"))
        art.frame = cover.bounds
        art.layer.cornerRadius = 6
        art.clipsToBounds = true
        cover.addSubview(art)
        let title = UI.label(size: 26, weight: .heavy, serif: true)
        title.attributedText = NSAttributedString(string: albumPack, attributes: [.kern: 1.2])
        let count = songs.filter { song in Pack.all.first { $0.name == albumPack }?.songIDs.contains(song.id) == true }.count
        let caption = UI.label(size: 10, weight: .bold, alpha: 0.55)
        caption.attributedText = NSAttributedString(string: "\(count) SONGS", attributes: [.kern: 2])
        let text = UI.column([title, caption], spacing: 2)
        text.alignment = .leading
        text.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cover.leadingAnchor, constant: 16),
            text.bottomAnchor.constraint(equalTo: cover.bottomAnchor, constant: -14),
        ])
        album.addSubview(cover)
        album.transform = CGAffineTransform(rotationAngle: -0.06)
        openBox.addSubview(album)

        album.isAccessibilityElement = true
        album.accessibilityLabel = "\(albumPack) 앨범 열기"
        album.accessibilityTraits = .button
        album.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapAlbum)))
        // 열린 상자의 빈 곳을 누르면 다시 닫는다.
        let close = UITapGestureRecognizer(target: self, action: #selector(tapOpenBox(_:)))
        openBox.addGestureRecognizer(close)
    }

    private static var washes: [String: UIImage] = [:]
    private static func washImage(size: CGSize, seed: String) -> UIImage {
        let key = "\(seed)-\(size.width)x\(size.height)"
        if let image = washes[key] { return image }
        let image = UIGraphicsImageRenderer(size: size).image { context in
            var random = Watercolor.Random(seed)
            let spots: [CGPoint] = [CGPoint(x: 0.2, y: 0.25), CGPoint(x: 0.85, y: 0.4), CGPoint(x: 0.45, y: 0.95)]
            for (index, spot) in spots.enumerated() {
                Watercolor.blot(center: CGPoint(x: size.width * spot.x, y: size.height * spot.y),
                                radius: max(size.width, size.height) * 0.42, color: pigments[index],
                                in: context.cgContext, random: &random, layers: 10, opacity: 0.045)
            }
        }
        washes[key] = image
        return image
    }

    // MARK: - 상태

    private func showClosed() {
        isOpen = false
        closedBox.isHidden = false
        closedBox.alpha = 1
        closedBox.transform = .identity
        lid.layer.transform = CATransform3DIdentity
        lid.alpha = 1
        openBox.isHidden = true
        hint.text = "상자를 눌러 열기"
    }

    @objc private func tapBox() {
        guard !busy, !isOpen else { return }
        busy = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // 1) 뚜껑이 뒤로 젖혀지며 열린다.
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / 500
        let opened = CATransform3DRotate(CATransform3DTranslate(perspective, 0, -6, 0), .pi * 0.62, 1, 0, 0)
        UIView.animate(withDuration: 0.12, animations: {
            self.closedBox.transform = CGAffineTransform(scaleX: 1.03, y: 0.97)
        }, completion: { _ in
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.2,
                           options: [], animations: {
                self.closedBox.transform = .identity
                self.lid.layer.transform = opened
                self.lid.alpha = 0.0
            }, completion: { _ in
                // 2) 상자 안으로 다가가 위에서 내려다본다.
                self.openBox.isHidden = false
                self.openBox.alpha = 0
                self.openBox.transform = CGAffineTransform(scaleX: 0.72, y: 0.6).translatedBy(x: 0, y: 60)
                UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                               options: [], animations: {
                    self.closedBox.transform = CGAffineTransform(scaleX: 1.35, y: 1.6).translatedBy(x: 0, y: -10)
                    self.closedBox.alpha = 0
                    self.openBox.alpha = 1
                    self.openBox.transform = .identity
                }, completion: { _ in
                    self.closedBox.isHidden = true
                    self.isOpen = true
                    self.busy = false
                    self.hint.text = "앨범을 눌러 꺼내기"
                })
            })
        })
    }

    @objc private func tapOpenBox(_ tap: UITapGestureRecognizer) {
        guard !busy, isOpen, !album.frame.contains(tap.location(in: openBox)) else { return }
        busy = true
        UIView.animate(withDuration: 0.3, animations: {
            self.openBox.alpha = 0
            self.openBox.transform = CGAffineTransform(scaleX: 0.8, y: 0.7)
        }, completion: { _ in
            self.showClosed()
            self.closedBox.alpha = 0
            UIView.animate(withDuration: 0.25) { self.closedBox.alpha = 1 }
            self.busy = false
        })
    }

    @objc private func tapAlbum() {
        guard !busy, isOpen else { return }
        busy = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // 앨범을 집어 들면 디스크가 슬리브에서 조금 더 빠져나온다.
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0,
                       options: [], animations: {
            self.album.transform = CGAffineTransform(rotationAngle: 0).scaledBy(x: 1.08, y: 1.08)
            self.disc.transform = CGAffineTransform(translationX: 34, y: 0).rotated(by: .pi / 3)
        }, completion: { _ in
            self.openSongSelect(animated: true)
        })
    }

    private func openSongSelect(animated: Bool) {
        stopMusic()
        let select = SongSelectViewController(songs: songs, startPack: albumPack)
        select.modalPresentationStyle = .fullScreen
        select.modalTransitionStyle = .crossDissolve
        select.onClose = { [weak self, weak select] in
            select?.dismiss(animated: true) { self?.playMusic() }
        }
        present(select, animated: animated) {
            self.album.transform = CGAffineTransform(rotationAngle: -0.06)
            self.disc.transform = .identity
            self.busy = false
        }
    }

    // MARK: - 메인 화면 음악

    func playMusic() {
        guard music == nil, let url = Bundle.main.url(forResource: "title", withExtension: "mp3") else { return }
        // 곡 전체를 반복한다 (미리듣기처럼 30초씩 자르지 않음).
        let length = (try? AVAudioFile(forReading: url)).map { Double($0.length) / $0.processingFormat.sampleRate }
        guard let player = try? PreviewPlayer(url: url, start: 0, volume: Settings.musicVolume * 0.75,
                                              length: length ?? 600),
              (try? player.play()) != nil else { return }
        music = player
    }

    func stopMusic(fading: Bool = true) {
        music?.stop(fading: fading)
        music = nil
    }

    /// 앱이 뒤로 가면 부른다: 지금 위에 떠 있는 화면에 맞게 소리를 멈춘다.
    func interrupt() {
        stopMusic(fading: false)
        guard let select = presentedViewController as? SongSelectViewController else { return }
        if let game = select.presentedViewController as? GameViewController {
            game.interrupt()
        } else {
            select.stopPreview(fading: false)
        }
    }
}
