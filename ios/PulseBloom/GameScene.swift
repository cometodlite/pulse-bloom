import AVFoundation
import SpriteKit
import UIKit

final class GameScene: SKScene {
    private enum Phase { case idle, playing, paused, result, calibrating }

    private struct MenuButton {
        let node: SKNode
        let action: () -> Void
    }

    private final class LiveNote {
        enum State { case waiting, visible, held, done }
        let note: Note
        /// 크라우닝 모드에는 특수 노트가 없어서 탭으로 바꿔 친다.
        let kind: Note.Kind
        let color: UIColor
        /// 같은 시각에 나오는 짝 (투클릭·투홀드)
        var partner: Note?
        /// 계단 탭에서 바로 다음 칸 (탭스테어홀드·스테어 홀드 첫 칸 포함)
        var nextStair: Note?
        /// 스테어 홀드에서 이 계단을 감싸고 있는 홀드
        weak var parentHold: LiveNote?
        /// 홀드 꼬리 판정 (홀드가 끝난 뒤에만 있다)
        var tailJudgement: Judgement?
        /// 홀드와 첫 계단 칸 사이의 연결 띠 (홀드를 잡으면 숨긴다)
        var stairBand: SKShapeNode?
        /// 다음 계단까지의 띠·짝과 잇는 선. 궤적이 휠 때 매 프레임 다시 그린다.
        var band: SKShapeNode?
        var link: SKShapeNode?
        /// 궤적이 휘는 동안 곧은 bar 대신 쓰는 홀드 꼬리
        var curve: SKShapeNode?
        /// 지금 휜 모양으로 그려져 있는지 (연출이 끝나면 한 번 곧게 되돌린다)
        var bent = false
        /// 인피니트 플라워를 두드린 횟수
        var taps = 0
        var countLabel: SKLabelNode?
        /// 몇 번째 선인지 (왼쪽부터 0)
        var lane = 0
        var state = State.waiting
        var node: SKNode?
        /// 크라우닝 모드 홀드의 남은 시간 호
        var tail: SKShapeNode?
        /// 레이닝 모드 홀드 꼬리. 매 프레임 크기만 바꾸면 되도록 늘어나는 스프라이트로 그린다.
        var bar: SKSpriteNode?
        var touch: AnyHashable?
        var lastTick = 0.0
        /// 크라우닝 모드에서 좁혀지는 링
        var approachCircle: SKShapeNode?
        let number: Int
        init(note: Note, kind: Note.Kind, color: UIColor, number: Int) {
            self.note = note
            self.kind = kind
            self.color = color
            self.number = number
        }
    }

    /// 화면에 닿아 있는 손가락 하나
    private struct Finger {
        /// 스와이프 거리를 재기 시작한 위치
        var origin: CGPoint
        /// 지금 손가락 위치 (플로잉의 흐름 노트 판정에 쓴다)
        var at: CGPoint
        var holding = false
        var swiped = false
    }

    private static let colors: [UIColor] = [
        UIColor(hex: 0xff5ea8), UIColor(hex: 0x5ee0ff), UIColor(hex: 0xb07cff),
        UIColor(hex: 0xffd166), UIColor(hex: 0x5effa0),
    ]

    /// 곡 선택 화면으로 돌아가기
    var onExit: () -> Void = {}
    private let chart: Chart
    private let safeTop: CGFloat
    /// 가로 화면에서 노치·둥근 모서리를 피할 좌우 여백
    private let safeSides: (left: CGFloat, right: CGFloat)
    private var player: SongPlayer?
    private var phase = Phase.idle
    private var notes: [LiveNote] = []
    /// 아직 안 끝난 첫 노트의 번호. 지나간 노트는 매 프레임 다시 훑지 않는다.
    private var head = 0
    /// 화면에 나온 노트 수 (채보는 시간순이라 이 앞까지만 보이거나 눌려 있다)
    private var spawned = 0
    /// 화면에 나와 있고 아직 안 끝났을 수 있는 노트
    private var onScreen: ArraySlice<LiveNote> { notes[head..<max(head, spawned)] }
    /// 점수판은 프레임마다 한 번만 고친다 (글자를 바꿀 때마다 텍스처를 새로 그리기 때문).
    private var hudDirty = false
    /// 프레임 시각이 실제 시각보다 앞선 정도의 평균 (초)
    private var clockLead = Double.nan
    private var fingers: [AnyHashable: Finger] = [:]
    /// 오토플레이가 인피니트 플라워를 마지막으로 두드린 시각
    private var autoFlowerTap = 0.0
    private var keeper: ScoreKeeper
    private var buttons: [MenuButton] = []
    private var pausedPosition = 0.0
    /// 이번 곡에서 맞힌 노트들의 타이밍 오차(초). 자동 보정에 쓴다.
    private var hitErrors: [Double] = []
    /// 누르고 있던 손가락으로 저절로 처리된 계단의 시각. 그 계단을 노리고 누른 터치를 알아보는 데 쓴다.
    private var slidStairs: [Double] = []
    private var autoCalibrationMessage: String?
    /// 결과 화면의 최고 기록 안내. 오토플레이면 nil.
    private var recordMessage: String?
    private var tutorialMessage: String?
    private var calibration: Calibration?
    /// 보정 화면을 닫으면 돌아갈 곳
    private var phaseBeforeCalibration = Phase.idle
    private let startsInCalibration: Bool
    private var overlay: Overlay?
    private let theme: SongTheme
    private let mode: GameMode
    private let judgeLine = SKSpriteNode()
    private let scanLine = SKSpriteNode()
    /// 자동 플레이 (설정 또는 `-autoplay` 실행 인자): 모든 노트를 정확히 친다. 기록은 저장하지 않는다.
    private let autoplay = Settings.autoplay || ProcessInfo.processInfo.arguments.contains("-autoplay")

    private let playLayer = SKNode()
    /// 노트를 쳤을 때의 이펙트. 노트보다 아래에 그린다.
    private lazy var effects = NoteEffects(radius: radius, theme: theme.accent, sparse: chart.approach < 1, flat: mode == .flowing)
    private var lastFrame = 0.0
    /// 금빛 선을 이으려고 기억해 두는, 짝이 있는 노트를 마지막으로 친 시각과 자리
    private var lastPairHit: (time: Double, point: CGPoint)?
    /// 홀드를 놓치면 미스가 머리·꼬리로 두 번 나므로, 이펙트는 한 번만 보여준다.
    private weak var lastMissed: LiveNote?
    /// 카메라 무대: 판정선·선·링·노트를 담고, 박자·하이라이트에 맞춰 기울고 줌인된다.
    /// 점수·콤보·일시정지 같은 HUD는 무대 밖(장면)에 두어 제자리에 있다.
    /// stage는 회전 중심에 놓이고, stageInner가 그만큼 되돌려서 안쪽 좌표는 화면 좌표와 같다.
    private let stage = SKNode()
    private let stageInner = SKNode()
    private let menuLayer = SKNode()
    private let scoreLabel = GameScene.label("", size: 26, font: "AvenirNext-Medium")
    private let accuracyLabel = GameScene.label("", size: 12, color: UIColor.white.withAlphaComponent(0.6),
                                                font: "AvenirNext-Medium")
    private let comboLabel = GameScene.label("", size: 64, font: "AvenirNext-UltraLight")
    private let comboCaption = GameScene.label("", size: 11, color: UIColor.white.withAlphaComponent(0.55),
                                               font: "AvenirNext-Bold")
    private let judgeLabel = GameScene.label("", size: 20, font: "AvenirNext-Heavy")
    /// 다음 노트들을 잇는 선. 노트가 이 선을 타고 내려오는 것처럼 보인다.
    /// 레이닝 모드의 선. 기본은 왼쪽·오른쪽 2개이고, 채보에 따라 1개로 합쳐지거나 3·4개로 나뉜다.
    /// 크라우닝 모드는 0번 선만 쓴다.
    private static let maxLines = 4
    private let lines = (0..<GameScene.maxLines).map { _ in SKShapeNode() }
    private let glows = (0..<GameScene.maxLines).map { _ in SKShapeNode() }
    private var guideLine: SKShapeNode { lines[0] }
    /// 판정선 위에서 다음 노트의 위치로 미리 이동하는 링
    private let rings = (0..<GameScene.maxLines).map { _ in SKShapeNode() }
    /// 궤적 연출을 넣기 전 링의 가로 위치
    private var ringX = [CGFloat](repeating: 0, count: GameScene.maxLines)
    /// 하이라이트에서 선에서 갈라져 나갔다 다시 합쳐지는 가지
    private let branches = (0..<GameScene.maxLines).map { _ in SKShapeNode() }
    private var warp = Warp()
    private let progressBar = SKSpriteNode(color: .white, size: CGSize(width: 0, height: 3))
    private let captionLabel = GameScene.label("", size: 14, color: UIColor.white.withAlphaComponent(0.75))
    private let pauseButton = SKShapeNode(circleOfRadius: 20)
    private let calibrationStatus = GameScene.label("", size: 17)
    /// 판정선 아래에 깔리는 은은한 빛
    private let beatGlow = SKSpriteNode()
    /// 판정선을 감싸는 곡 색 빛. 콤보·판정선 이동에 따라 굵어지고 밝아진다.
    private let lineHalo = SKSpriteNode()
    /// 판정선 위에 흐르는 음악의 파동. 판정선이 보이지 않는 판에서는 만들지 않는다.
    private lazy var musicWave: MusicWave? = {
        guard mode != .crowning, mode == .flowing || !options.has(.ap), !lite else { return nil }
        return MusicWave(width: size.width * 1.15, height: 22, color: theme.accent.mixed(with: .white, 0.45))
    }()
    private var lastWaveTime = 0.0
    /// 콤보 달성·미스 때 판정선 전체가 번쩍이는 빛
    private let lineFlare = SKSpriteNode()
    private var lastLineY: CGFloat = 0
    private var lastMilestone = 0
    /// RORRE 음원 변조 타임라인 및 글리치 연출 노드
    private lazy var audioTimeline = chart.audioTimeline
    private var lastAudioMarker = -1
    private let glitchLabel = GameScene.label("", size: 15, color: UIColor(hex: 0xff3864), font: "AvenirNext-Heavy")
    private let glitchFlash = SKSpriteNode(color: UIColor(hex: 0xff3864), size: .zero)
    private var tapTexture = SKTexture()
    private var holdTexture = SKTexture()

    /// 판정선 높이. 채보의 moveLine 기믹이 있으면 매 프레임 바뀐다.
    private var lineY: CGFloat = 0
    /// 기믹이 없을 때의 판정선 높이. 노트가 떨어지는 속도는 이 높이로 정한다.
    private var baseLineY: CGFloat { size.height * (mode == .flowing ? 0.2 : CGFloat(Chart.baseLineHeight)) }
    /// 마스터 기록 도전·채보 모드
    private let options: PlayOptions
    /// AP 모드에서 퍼펙트가 아닌 판정이 나왔다. 그 프레임이 끝나면 게임을 멈춘다.
    private var apFailed = false
    /// 이번 프레임의 페이드 (채보 모드 또는 채보 기믹)
    private var fading: (in: Bool, out: Bool) = (false, false)
    /// 이번 프레임에 선·링을 숨기는지 (hideTrack 기믹), 선만 숨기는지 (페이드 중)
    private var trackHidden = false
    private var linesHidden = false
    /// 플로잉 노트(건반)의 너비
    private var keyWidth: CGFloat { radius * 3.6 }
    /// 노트 반지름. 설정의 채보 크기(작게/평균/크게)를 곱한다.
    private let noteScale = Settings.noteSize.scale
    private var radius: CGFloat { max(22, min(size.width, size.height) * 0.062) * noteScale }

    init(size: CGSize, safeArea: UIEdgeInsets, chart: Chart, mode: GameMode, startsInCalibration: Bool,
         options: PlayOptions = .none) {
        self.chart = chart
        self.mode = mode
        self.options = options
        self.startsInCalibration = startsInCalibration
        self.theme = SongTheme.of(chart.song.id)
        self.safeTop = safeArea.top
        self.safeSides = (safeArea.left, safeArea.right)
        self.keeper = ScoreKeeper(notes: chart.notes, master: options.master)
        super.init(size: size)
        backgroundColor = theme.bottom
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didMove(to view: SKView) {
        lineY = baseLineY
        buildScene()
        // 이어폰을 뽑거나 연결하면 지연이 달라지므로 멈춘다.
        NotificationCenter.default.addObserver(self, selector: #selector(audioRouteChanged(_:)),
                                               name: AVAudioSession.routeChangeNotification, object: nil)
        do {
            player = try SongPlayer(resource: chart.audio, timeline: audioTimeline,
                                    duration: chart.duration,
                                    cacheName: "\(chart.song.id)-\(chart.level.difficulty)")
        } catch {
            showMenu([("오디오를 불러올 수 없습니다", 18, .white)],
                     buttons: [("곡 선택", { [unowned self] in onExit() })])
            return
        }
        if let player { musicWave?.load(player.audioURL) }
        if startsInCalibration {
            openCalibration()
        } else {
            startGame()
        }
    }

    private func buildScene() {
        let background = SKSpriteNode(texture: GameScene.gradient(size: size, theme: theme, seed: chart.song.id))
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        background.zPosition = -10
        addChild(background)
        if !lite { addDriftingLights() }
        addChild(stage)
        stage.addChild(stageInner)

        beatGlow.texture = GameScene.glowTexture
        beatGlow.size = CGSize(width: size.width * 1.6, height: 180)
        beatGlow.color = theme.accent
        beatGlow.colorBlendFactor = 1
        beatGlow.alpha = 0.2
        beatGlow.position = CGPoint(x: size.width / 2, y: lineY)
        beatGlow.zPosition = -3
        stageInner.addChild(beatGlow)

        judgeLine.texture = GameScene.fadedLineTexture
        judgeLine.size = CGSize(width: size.width, height: 2)
        judgeLine.position = CGPoint(x: size.width / 2, y: lineY)
        judgeLine.zPosition = -2
        judgeLine.isHidden = mode == .crowning
        stageInner.addChild(judgeLine)
        for (node, z) in [(lineHalo, CGFloat(-2.5)), (lineFlare, CGFloat(-2.4))] {
            node.texture = GameScene.fadedLineTexture
            node.size = CGSize(width: size.width, height: 12)
            node.position = CGPoint(x: size.width / 2, y: lineY)
            node.color = theme.accent
            node.colorBlendFactor = 1
            node.blendMode = .add
            node.zPosition = z
            node.isHidden = judgeLine.isHidden
            stageInner.addChild(node)
        }
        lineFlare.alpha = 0
        if let musicWave {
            musicWave.position = judgeLine.position
            musicWave.zPosition = -1.9
            stageInner.addChild(musicWave)
            // 치는 자리를 알려 주는 곧은 선은 옅게 남긴다.
            judgeLine.alpha = 0.5
        }

        scanLine.color = .white
        scanLine.size = CGSize(width: size.width, height: 3)
        scanLine.position = CGPoint(x: size.width / 2, y: scanY(0))
        scanLine.zPosition = 5
        scanLine.isHidden = true
        stageInner.addChild(scanLine)

        for lane in 0..<GameScene.maxLines {
            let line = lines[lane], glow = glows[lane], ring = rings[lane]
            line.strokeColor = UIColor.white.withAlphaComponent(0.8)
            line.lineWidth = 2
            line.lineJoin = .round
            line.zPosition = -1
            glow.strokeColor = theme.accent.withAlphaComponent(0.22)
            glow.lineWidth = 12
            glow.lineCap = .round
            glow.zPosition = -1.5
            ring.path = CGPath(ellipseIn: CGRect(x: -radius * 1.35, y: -radius * 1.35,
                                                 width: radius * 2.7, height: radius * 2.7),
                               transform: nil)
            ring.strokeColor = .white
            ring.lineWidth = 3
            ring.fillColor = theme.accent.withAlphaComponent(0.12)
            ring.position = CGPoint(x: size.width * (lane == 0 ? 0.3 : 0.7), y: lineY)
            ringX[lane] = ring.position.x
            let branch = branches[lane]
            branch.strokeColor = theme.accent.mixed(with: .white, 0.35)
            branch.lineWidth = 1.5
            branch.lineJoin = .round
            branch.zPosition = -1.2
            ring.isHidden = true
        }

        tapTexture = noteTexture(filled: true)
        holdTexture = noteTexture(filled: false)
        if chart.notes.contains(where: { $0.type == .swipe }) {
            SKTexture.preload([sakuraLeft, sakuraRight]) {}
        }

        // 점수는 오른쪽 위, 일시정지는 왼쪽 위, 콤보는 가운데
        let top = size.height - safeTop
        let left = 22 + safeSides.left, right = size.width - 22 - safeSides.right
        scoreLabel.horizontalAlignmentMode = .right
        scoreLabel.position = CGPoint(x: right, y: top - 36)
        accuracyLabel.horizontalAlignmentMode = .right
        accuracyLabel.position = CGPoint(x: right, y: top - 56)
        // 가로 화면은 높이가 낮아서 콤보를 위쪽에 작게 둔다.
        let comboY = mode == .flowing ? top - 70 : top - 136
        comboLabel.position = CGPoint(x: size.width / 2, y: comboY)
        comboCaption.position = CGPoint(x: size.width / 2, y: comboY - 20)
        if mode == .flowing {
            // 노트가 콤보 숫자 위로 지나가므로 흐리게 둔다.
            comboLabel.fontSize = 44
            comboLabel.alpha = 0.45
            comboCaption.alpha = 0.45
        }
        judgeLabel.position = CGPoint(x: size.width / 2, y: lineY + (mode == .flowing ? 90 : 120))
        glitchLabel.position = CGPoint(x: size.width / 2, y: judgeLabel.position.y + (mode == .flowing ? 30 : 38))
        glitchLabel.zPosition = 12
        glitchLabel.alpha = 0
        glitchFlash.size = size
        glitchFlash.position = CGPoint(x: size.width / 2, y: size.height / 2)
        glitchFlash.zPosition = 9
        glitchFlash.alpha = 0
        progressBar.color = theme.accent
        progressBar.anchorPoint = CGPoint(x: 0, y: 0.5)
        progressBar.position = CGPoint(x: 0, y: 2)
        captionLabel.position = CGPoint(x: size.width / 2, y: size.height * 0.66)
        captionLabel.numberOfLines = 0
        captionLabel.preferredMaxLayoutWidth = size.width - 48

        let songName = GameScene.label(chart.title, size: 12, color: UIColor.white.withAlphaComponent(0.55))
        songName.horizontalAlignmentMode = .left
        songName.position = CGPoint(x: left, y: mode == .flowing ? 18 : 34)
        let levelName = GameScene.label("\(chart.level.name) \(chart.level.levelText)"
                                        + (mode == .flowing ? " · FLOWING" : "")
                                        + (autoplay ? " · AUTO" : ""), size: 12,
                                        color: chart.level.color, font: "AvenirNext-Bold")
        levelName.horizontalAlignmentMode = .right
        levelName.position = CGPoint(x: right, y: mode == .flowing ? 18 : 34)
        // 마스터·채보 모드는 한 줄 위에 따로 적는다 (곡 제목과 안 겹치게)
        let optionName = GameScene.label(options.tag, size: 10,
                                         color: options.master ? NoteArt.pairGold : UIColor.white.withAlphaComponent(0.7),
                                         font: "AvenirNext-Bold")
        optionName.horizontalAlignmentMode = .right
        optionName.position = CGPoint(x: right, y: levelName.position.y + 17)

        pauseButton.fillColor = UIColor.white.withAlphaComponent(0.12)
        pauseButton.strokeColor = .clear
        pauseButton.position = CGPoint(x: left + 20, y: top - 38)
        pauseButton.zPosition = 10
        for dx in [-4.0, 4.0] {
            let bar = SKShapeNode(rectOf: CGSize(width: 4, height: 15), cornerRadius: 2)
            bar.fillColor = .white
            bar.strokeColor = .clear
            bar.position = CGPoint(x: dx, y: 0)
            pauseButton.addChild(bar)
        }
        pauseButton.isHidden = true
        menuLayer.zPosition = 20
        (glows + branches + lines + rings).forEach(stageInner.addChild)
        effects.node.zPosition = -0.6
        stageInner.addChild(effects.node)
        stageInner.addChild(playLayer)
        [scoreLabel, accuracyLabel, comboLabel, comboCaption, judgeLabel, glitchLabel, glitchFlash,
         captionLabel, progressBar, songName, levelName, optionName, pauseButton, menuLayer].forEach(addChild)
    }

    /// 배경에서 천천히 떠오르는 물감 방울
    private func addDriftingLights() {
        for index in 0..<6 {
            let light = SKSpriteNode(texture: GameScene.dropTexture)
            let side = CGFloat.random(in: 60...240)
            light.size = CGSize(width: side, height: side)
            light.color = index % 3 == 2 ? Watercolor.secondPigment(theme) : theme.accent
            light.colorBlendFactor = 1
            light.alpha = .random(in: 0.05...0.12)
            light.position = CGPoint(x: .random(in: 0...size.width), y: .random(in: 0...size.height))
            light.zPosition = -8
            addChild(light)
            let rise = SKAction.moveBy(x: .random(in: -40...40), y: .random(in: 60...140),
                                       duration: .random(in: 7...12))
            rise.timingMode = .easeInEaseOut
            light.run(.repeatForever(.sequence([rise, rise.reversed()])))
        }
    }

    // MARK: - 흐름

    private func startGame() {
        guard let player else { return }
        playLayer.removeAllChildren()
        effects.clear()
        lastPairHit = nil
        keeper = ScoreKeeper(notes: chart.notes, master: options.master)
        apFailed = false
        hitErrors = []
        autoCalibrationMessage = nil
        recordMessage = nil
        tutorialMessage = nil
        fingers = [:]
        slidStairs = []
        autoFlowerTap = 0
        // 미러·믹스는 노트 가로 위치만 바꾼다. 믹스는 다시 할 때마다 새로 섞는다.
        let arranged = options.arrange(chart.notes, bpm: chart.bpm)
        notes = arranged.enumerated().map {
            // 크라우닝 모드는 네 개씩 같은 색으로 묶어 1~4 번호를 붙인다.
            let color = mode == .raining ? theme.accent : GameScene.colors[($0 / 4) % GameScene.colors.count]
            let kind: Note.Kind = switch mode {
            case .crowning: $1.type == .hold ? .hold : .tap
            // 플로잉: 계단·스와이프는 손가락이 그 자리를 지나가면 되는 흐름 노트가 된다.
            case .flowing: $1.type == .stair || $1.type == .swipe ? .flow : $1.type
            case .raining: $1.type
            }
            return LiveNote(note: $1, kind: kind, color: color, number: $0 % 4 + 1)
        }
        head = 0
        spawned = 0
        linkNotes()
        updateHUD()
        judgeLabel.removeAllActions()
        judgeLabel.text = ""
        progressBar.size.width = 0
        resetCamera()
        showTitleCard()
        play(player, from: -(approach + 2))
    }

    /// 노트가 나오기 전에 곡 이름을 잠깐 보여준다.
    private func showTitleCard() {
        let card = SKNode()
        let title = GameScene.label(chart.title, size: 26, font: "AppleSDGothicNeo-Bold")
        let level = GameScene.label("\(chart.level.name) · Lv.\(chart.level.levelText)", size: 14,
                                    color: chart.level.color, font: "AvenirNext-Bold")
        level.position = CGPoint(x: 0, y: -30)
        card.addChild(title)
        card.addChild(level)
        card.position = CGPoint(x: size.width / 2, y: size.height * 0.52)
        card.alpha = 0
        playLayer.addChild(card)
        card.run(.sequence([.fadeIn(withDuration: 0.25), .wait(forDuration: 1.1),
                            .fadeOut(withDuration: 0.4), .removeFromParent()]))
    }

    private func play(_ player: SongPlayer, from position: Double) {
        // 곡 중간에 오프셋을 바꿨다면 이전 기록은 기준이 달라서 버린다.
        if player.inputOffset != InputOffset.seconds { hitErrors = [] }
        player.inputOffset = InputOffset.seconds
        do {
            try player.play(from: position)
        } catch {
            pausedPosition = position
            phase = .paused
            dismissOverlay()
            showMenu([("재생에 실패했습니다", 18, .white)],
                     buttons: [("다시 시도", { [unowned self] in resumeGame() }),
                               ("곡 선택", { [unowned self] in quitGame() })])
            return
        }
        clearMenu()
        dismissOverlay()
        phase = .playing
        lastAudioMarker = audioTimeline?.markerIndex(at: position) ?? -1
        playLayer.removeAction(forKey: "rorreJolt")
        playLayer.position = .zero
        playLayer.isPaused = false
        playLayer.alpha = 1
        pauseButton.isHidden = false
        rings.forEach { $0.isHidden = mode != .raining }
        judgeLine.isHidden = mode == .crowning || hidesLine(at: position)
        beatGlow.isHidden = hidesLine(at: position)
        lineHalo.isHidden = judgeLine.isHidden
        lineFlare.isHidden = judgeLine.isHidden
        musicWave?.isHidden = judgeLine.isHidden
        scanLine.isHidden = mode != .crowning
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func pauseGame() {
        guard phase == .playing, let player else { return }
        // 일시정지하면 누르고 있던 홀드는 손을 뗀 것으로 처리한다.
        let now = player.songTime()
        for live in onScreen where live.state == .held {
            finishHold(live, at: now)
        }
        pausedPosition = player.position()
        player.stop()
        fingers = [:]
        slidStairs = []
        UIApplication.shared.isIdleTimerDisabled = false
        showPauseScreen()
    }

    private func showPauseScreen() {
        phase = .paused
        pauseButton.isHidden = true
        playLayer.isPaused = true
        captionLabel.text = ""
        present(PauseOverlay(chart: chart, wide: mode == .flowing,
                             resume: { [unowned self] in resumeGame() },
                             restart: { [unowned self] in startGame() },
                             calibrate: { [unowned self] in openCalibration() },
                             quit: { [unowned self] in quitGame() }))
    }

    /// 박자를 다시 잡을 수 있게 2초 앞에서부터 이어서 재생한다.
    private func resumeGame() {
        guard let player else { return }
        play(player, from: max(pausedPosition - 2, -(approach + 2)))
    }

    private func quitGame() {
        player?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        onExit()
    }

    private func finishGame() {
        player?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        captionLabel.text = ""
        pauseButton.isHidden = true
        hideTrack()
        applyAutoCalibration()
        saveRecord()
        showResult()
    }

    private func saveRecord() {
        guard !autoplay else { return }
        let record = keeper.record
        let previous = Records().submit(record, song: chart.song.id,
                                        difficulty: options.recordKey(mode: mode, difficulty: chart.level.difficulty))
        let text = { (score: Int) in
            self.options.master ? String(format: "%.2f", Double(score) / 100) : score.formatted()
        }
        if let previous, record.score <= previous.score {
            recordMessage = "\(options.master ? "마스터 기록" : "최고 기록") \(text(previous.score)) (\(previous.grade))"
        } else if let previous {
            recordMessage = "신기록! +\(text(record.score - previous.score))"
        } else {
            recordMessage = "첫 기록!"
        }
        if Pack.hideTutorialIfFinished(song: chart.song.id) {
            tutorialMessage = "튜토리얼 완료! 곡 목록에서 숨겨요 · 설정에서 다시 켤 수 있어요"
        }
    }

    private func applyAutoCalibration() {
        guard InputOffset.isAutomatic,
              let change = InputOffset.adjustment(for: hitErrors) else { return }
        let before = InputOffset.text
        InputOffset.milliseconds += change
        autoCalibrationMessage = "자동 보정 \(before) → \(InputOffset.text)"
        // 같은 기록으로 두 번 보정하지 않는다.
        hitErrors = []
    }

    /// AP 모드: 퍼펙트가 아닌 판정이 나오면 그 자리에서 끝낸다. 기록은 남기지 않는다.
    private func failAP() {
        player?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        captionLabel.text = ""
        pauseButton.isHidden = true
        for live in onScreen { remove(live) }
        hideTrack()
        recordMessage = "AP 실패 · 퍼펙트가 아닌 판정이 나와 종료됐어요"
        showResult(failed: true)
    }

    private func showResult(failed: Bool = false, animated: Bool = true) {
        phase = .result
        present(ResultOverlay(chart: chart, keeper: keeper, tag: options.tag,
                              notices: [recordMessage, tutorialMessage, autoCalibrationMessage].compactMap { $0 },
                              wide: mode == .flowing, failed: failed, animated: animated,
                              retry: { [unowned self] in startGame() },
                              calibrate: { [unowned self] in openCalibration() },
                              quit: { [unowned self] in quitGame() }))
    }

    private func present(_ next: Overlay) {
        dismissOverlay()
        clearMenu()
        guard let view else { return }
        next.show(in: view)
        overlay = next
    }

    private func dismissOverlay() {
        overlay?.removeFromSuperview()
        overlay = nil
    }

    /// 전화, 홈 화면 이동 등으로 앱이 비활성화될 때
    func interrupt() {
        if phase == .playing {
            pauseGame()
        } else if phase == .calibrating, calibration != nil {
            // 측정만 취소하고 보정 화면에 남는다.
            calibration = nil
            player?.stop()
            showCalibration(status: "측정이 중단됐습니다")
        }
    }

    @objc private func audioRouteChanged(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              reason == .oldDeviceUnavailable || reason == .newDeviceAvailable else { return }
        DispatchQueue.main.async { [weak self] in self?.interrupt() }
    }

    // MARK: - 입력 보정

    private func openCalibration() {
        phaseBeforeCalibration = phase
        phase = .calibrating
        dismissOverlay()
        hideTrack()
        playLayer.alpha = 0
        effects.clear()
        setHUD(hidden: true)
        showCalibration(status: "시작을 누르고 소리에 맞춰 탭하세요")
    }

    private func showCalibration(status: String, result: Int? = nil) {
        var items: [(String, () -> Void)] = []
        if let result {
            items.append(("✓ 측정값 적용", { [unowned self] in
                InputOffset.milliseconds = result
                showCalibration(status: "적용했습니다")
            }))
        }
        items.append(("▶ 측정 시작", { [unowned self] in startMeasuring() }))
        items.append(("− 5ms", { [unowned self] in nudgeOffset(-5) }))
        items.append(("+ 5ms", { [unowned self] in nudgeOffset(5) }))
        items.append(("자동 보정: \(InputOffset.isAutomatic ? "켜짐" : "꺼짐")", { [unowned self] in
            InputOffset.isAutomatic.toggle()
            showCalibration(status: InputOffset.isAutomatic
                            ? "곡이 끝날 때마다 알아서 맞춥니다"
                            : "자동 보정을 껐습니다")
        }))
        items.append(("완료", { [unowned self] in closeCalibration() }))
        showMenu([("입력 보정", 30, .white),
                  ("'딱' 소리 4번 뒤, 높은 소리에 맞춰 탭", 15, .lightGray),
                  ("현재 오프셋 \(InputOffset.text)", 22, GameScene.colors[1])],
                 buttons: items)
        calibrationStatus.text = status
        calibrationStatus.position = CGPoint(x: size.width / 2, y: lineY - 50)
        menuLayer.addChild(calibrationStatus)
    }

    private func nudgeOffset(_ delta: Int) {
        calibration = nil
        player?.stop()
        InputOffset.milliseconds += delta
        showCalibration(status: "")
    }

    private func startMeasuring() {
        guard let player else { return }
        do {
            let first = try player.playMetronome(beats: Calibration.beats,
                                                 countIn: Calibration.countIn,
                                                 interval: Calibration.interval)
            calibration = Calibration(firstBeat: first)
        } catch {
            showCalibration(status: "소리를 재생할 수 없습니다")
            return
        }
        // 측정 중에는 화면 어디를 눌러도 탭으로 센다.
        showMenu([("소리에 맞춰 탭!", 28, .white)],
                 buttons: [("취소", { [unowned self] in
                     calibration = nil
                     self.player?.stop()
                     showCalibration(status: "")
                 })])
        calibrationStatus.text = "카운트인…"
        calibrationStatus.position = CGPoint(x: size.width / 2, y: lineY - 50)
        menuLayer.addChild(calibrationStatus)
    }

    private func finishMeasuring(_ finished: Calibration) {
        calibration = nil
        player?.stop()
        if let ms = finished.resultMilliseconds {
            let direction = ms >= 0 ? "늦게" : "빨리"
            showCalibration(status: String(format: "측정값 %+dms (%@ 누름)", ms, direction), result: ms)
        } else {
            showCalibration(status: "탭이 부족합니다. 다시 측정해 주세요")
        }
    }

    private func closeCalibration() {
        calibration = nil
        player?.stop()
        clearMenu()
        setHUD(hidden: false)
        switch phaseBeforeCalibration {
        case .paused: showPauseScreen()
        case .result: showResult(animated: false)
        default: onExit()   // 곡 선택 화면에서 바로 들어온 경우
        }
    }

    private func setHUD(hidden: Bool) {
        [scoreLabel, accuracyLabel, comboLabel, comboCaption, judgeLabel].forEach { $0.isHidden = hidden }
    }

    // MARK: - 메뉴

    private func clearMenu() {
        menuLayer.removeAllChildren()
        buttons = []
    }

    private func showMenu(_ lines: [(String, CGFloat, UIColor)],
                          buttons items: [(String, () -> Void)] = []) {
        clearMenu()
        let lineGap: CGFloat = 40
        let buttonGap: CGFloat = 54
        let height = CGFloat(lines.count) * lineGap + CGFloat(items.count) * buttonGap
        var y = size.height * 0.5 + height / 2 - 20
        for (text, fontSize, color) in lines {
            let label = GameScene.label(text, size: fontSize, color: color)
            label.position = CGPoint(x: size.width / 2, y: y)
            menuLayer.addChild(label)
            y -= lineGap
        }
        y -= 8
        for (index, (title, action)) in items.enumerated() {
            // 첫 번째 버튼은 흰색으로 채워 강조하고, 나머지는 얇은 테두리만 둔다.
            let primary = index == 0
            let box = SKShapeNode(rectOf: CGSize(width: 260, height: 46), cornerRadius: 23)
            box.fillColor = primary ? .white : UIColor.white.withAlphaComponent(0.12)
            box.strokeColor = .clear
            box.position = CGPoint(x: size.width / 2, y: y)
            let label = GameScene.label(title, size: 17,
                                        color: primary ? Theme.ink : .white)
            label.verticalAlignmentMode = .center
            box.addChild(label)
            menuLayer.addChild(box)
            buttons.append(MenuButton(node: box, action: action))
            y -= buttonGap
        }
    }

    // MARK: - 매 프레임

    /// 성능 측정 (`-perf` 실행 인자): 5초마다 프레임 간격·update 시간·노드 수를 로그로 남긴다.
    private let perf = ProcessInfo.processInfo.arguments.contains("-perf")
    /// 측정용 (`-lite`): 선 글로우·떠다니는 빛을 끄고 그리기 부담을 비교한다.
    private let lite = ProcessInfo.processInfo.arguments.contains("-lite")
    private var perfLast = 0.0, perfWindow = 0.0, perfFrames = 0, perfSlow = 0, perfWorst = 0.0, perfWork = 0.0, perfWorkMax = 0.0

    private func perfSample(_ currentTime: TimeInterval, work: Double) {
        guard perf, phase == .playing else { perfLast = 0; return }
        if perfLast > 0 {
            let dt = currentTime - perfLast
            let target = 1.0 / Double(Settings.preferredFramesPerSecond)
            perfFrames += 1; perfWindow += dt; perfWork += work; perfWorkMax = max(perfWorkMax, work)
            perfWorst = max(perfWorst, dt)
            if dt > target * 1.5 { perfSlow += 1 }
            if perfWindow >= 5 {
                NSLog("PERF t=%.0f fps=%.1f slow=%d worst=%.1fms update=%.2fms max=%.2fms nodes=%d clock=%.1fms",
                      player?.position() ?? 0, Double(perfFrames) / perfWindow, perfSlow, perfWorst * 1000,
                      perfWork / Double(perfFrames) * 1000, perfWorkMax * 1000, playLayer.children.count + effects.count,
                      (CACurrentMediaTime() - currentTime) * 1000)
                perfWindow = 0; perfFrames = 0; perfSlow = 0; perfWorst = 0; perfWork = 0; perfWorkMax = 0
            }
        }
        perfLast = currentTime
    }

    override func update(_ currentTime: TimeInterval) {
        let started = perf ? CACurrentMediaTime() : 0
        defer {
            if hudDirty { applyHUD() }
            if perf { perfSample(currentTime, work: CACurrentMediaTime() - started) }
        }
        // 마지막 노트의 이펙트가 결과 화면에서 굳지 않도록, 일시정지가 아니면 계속 움직인다.
        if phase != .paused { effects.step(min(max(currentTime - lastFrame, 0), 0.05)) }
        lastFrame = currentTime
        if let calibration {
            let now = CACurrentMediaTime()
            if now > calibration.endTime {
                finishMeasuring(calibration)
            }
            return
        }
        guard phase == .playing, let player else { return }
        // 화면은 귀에 들리는 음악에 맞추고, 입력 보정은 판정에만 쓴다.
        // (보정을 화면에도 넣으면 노트가 보정값만큼 음악과 어긋나 보인다.)
        // 프레임 시각(currentTime)으로 위치를 잡아, update가 불린 순간의 흔들림이 노트 움직임에 섞이지 않게 한다.
        // 프레임 시각은 실제 시각보다 20ms쯤 앞서 있어서, 그 평균만큼 빼 기존 화면 싱크를 그대로 둔다.
        let lead = currentTime - CACurrentMediaTime()
        clockLead = clockLead.isNaN ? lead : clockLead + (lead - clockLead) * 0.02
        let now = player.position(at: currentTime - clockLead)
        let judgeNow = now - player.inputOffset
        updateStage(now: now)

        while head < notes.count, notes[head].state == .done { head += 1 }
        for index in head..<notes.count {
            let live = notes[index]
            if live.state == .done { continue }
            let note = live.note
            if live.state == .waiting {
                // 채보는 시간순이라, 아직 안 보일 노트를 만나면 뒤는 볼 필요 없다.
                // 변속 때문에 시간 대신 화면 거리로 본다.
                if scroll.distance(note.t) - scroll.distance(now) > approach { break }
                spawn(live)
                spawned = index + 1
            }
            if autoplay { autoTouch(live, now: now) }
            if live.state == .visible {
                switch live.kind {
                case .flower:
                    if judgeNow > note.t + note.dur { finishFlower(live) }
                case .stair where judgeNow >= note.t && judgeNow <= note.t + Judgement.missWindow
                    && (live.parentHold?.state == .held || fingers.values.contains(where: { !$0.holding })):
                    // 계단 탭은 누르고 있거나, 스테어 홀드의 부모 홀드를 잡고 있으면 처리된다.
                    slidStairs.append(note.t)
                    hit(live, error: 0, touch: nil)
                case .stair where judgeNow >= note.t && releasedTail(before: live) != nil:
                    // 홀드 끝에 놓인 계단은 홀드를 떼는 동작과 겹친다. 조금 일찍 떼도 꼬리와 같은 판정을 준다.
                    judge(releasedTail(before: live) ?? .miss, live)
                    remove(live)
                case .flow where judgeNow >= note.t - 0.06 && judgeNow <= note.t + Judgement.missWindow
                    && fingers.values.contains(where: { abs($0.at.x - x(note)) <= keyTolerance }):
                    // 흐름 노트는 그 자리에 손가락이 있으면 처리된다.
                    hit(live, error: 0, touch: nil)
                default:
                    if judgeNow > note.t + Judgement.missWindow {
                        judge(.miss, live)
                        if live.kind == .hold { judge(.miss, live) }
                        remove(live)
                    }
                }
            }
            if live.state == .held {
                if judgeNow >= note.t + note.dur {
                    finishHold(live, at: note.t + note.dur)
                } else if now - live.lastTick > 0.09 {
                    live.lastTick = now
                    keeper.holdTick()
                    updateHUD()
                    effects.holdTick(at: hitPoint(note), color: live.color)
                }
            }
            position(live, now: now)
        }
        if apFailed {
            failAP()
            return
        }

        updateTrack(now: now)
        updateSpeedLines(now: now)
        updateAudioGlitch(now: now)
        pulse(now: now)
        updateCamera(now: now)
        progressBar.size.width = size.width * CGFloat(min(max(now / chart.duration, 0), 1))

        // 튜토리얼 자막은 레이닝 모드의 조작을 설명한다.
        captionLabel.text = mode == .raining
            ? chart.captions.first { now >= $0.t0 && now < $0.t1 }?.text ?? ""
            : ""

        if now > chart.duration + 1.2, head == notes.count {
            finishGame()
        }
    }

    // MARK: - 노트

    private func x(_ note: Note) -> CGFloat {
        if mode == .flowing {
            // 건반이 화면 밖이나 노치에 걸리지 않게 좌우 여백 안에 편다.
            let left = safeSides.left + keyWidth * 0.6
            let right = size.width - safeSides.right - keyWidth * 0.6
            // 기존 채보는 x를 0.12~0.88 안에서 쓰므로, 그 범위를 화면 너비 전체로 편다.
            let spread = (note.x - 0.12) / 0.76
            return left + (right - left) * CGFloat(min(max(spread, 0), 1))
        }
        return min(max(CGFloat(note.x) * size.width, radius), size.width - radius)
    }

    /// 플로잉: 손가락이 노트 가운데에서 이만큼 안쪽이면 그 노트를 친 것으로 본다.
    private var keyTolerance: CGFloat { keyWidth / 2 + radius * 0.8 }

    /// 노트가 화면 위에서 판정선까지 내려오는 시간(초). 채보의 값에 설정의 노트 속도를 반영한다.
    private lazy var approach = chart.approach / Settings.noteSpeed

    private var fallSpeed: CGFloat { (size.height - baseLineY) / CGFloat(approach) }

    /// AP 옵션이나 기믹으로 판정선을 숨기는 때인지. 플로잉은 링이 없어 판정선이 유일한 기준이므로 숨기지 않는다.
    private func hidesLine(at now: Double) -> Bool {
        mode != .flowing && (options.has(.ap) || chart.isActive(.hideLine, at: now))
    }

    /// 채보 기믹·채보 모드를 이번 프레임에 반영한다: 판정선 높이, 판정선·선·링 숨김, 페이드.
    private func updateStage(now: Double) {
        guard mode != .crowning else { return }
        if mode == .raining, chart.movesLine {
            lineY = size.height * CGFloat(chart.lineHeight(at: now))
            judgeLine.position.y = lineY
            beatGlow.position.y = lineY
            for ring in rings { ring.position.y = lineY }
        }
        updateWarp(now: now)
        let lineHidden = hidesLine(at: now)
        judgeLine.isHidden = lineHidden
        beatGlow.isHidden = lineHidden
        lineHalo.isHidden = lineHidden
        lineFlare.isHidden = lineHidden
        musicWave?.isHidden = lineHidden
        fading = (options.has(.fadeIn) || chart.isActive(.fadeIn, at: now),
                  options.has(.fadeOut) || chart.isActive(.fadeOut, at: now))
        trackHidden = chart.isActive(.hideTrack, at: now)
        // 선은 노트가 지나갈 자리를 그대로 보여 주므로, 페이드 중에는 링만 남긴다.
        linesHidden = trackHidden || fading.in || fading.out
    }

    /// 페이드인: 화면 중반 아래에서만 보인다. 페이드아웃: 화면 중반 위에서만 보인다.
    private func fadeAlpha(y: CGFloat) -> CGFloat {
        guard fading.in || fading.out else { return 1 }
        let mid = lineY + (size.height - lineY) * 0.5
        let band = max((size.height - lineY) * 0.07, 1)
        var alpha: CGFloat = 1
        if fading.in { alpha = min(alpha, (mid + band - y) / (2 * band)) }
        if fading.out { alpha = min(alpha, (y - (mid - band)) / (2 * band)) }
        return min(max(alpha, 0), 1)
    }
    private lazy var scroll = Scroll(chart.level.speeds ?? [])

    /// 변속 지점을 알려 주는 가로줄. 빨강 = 가속, 파랑 = 감속. 노트와 같이 내려온다.
    private lazy var speedLines: [(t: Double, node: SKSpriteNode)] = {
        guard mode != .crowning else { return [] }
        var previous = 1.0
        var lines: [(t: Double, node: SKSpriteNode)] = []
        for change in (chart.level.speeds ?? []).sorted(by: { $0.t < $1.t }) {
            defer { previous = change.speed }
            // 곡 시작 속도는 지점이 아니라 줄을 두지 않는다.
            guard change.t > 0.05, change.speed != previous else { continue }
            let line = SKSpriteNode(texture: GameScene.fadedLineTexture)
            line.size = CGSize(width: size.width, height: 3)
            line.color = change.speed > previous
                ? UIColor(red: 1, green: 0.25, blue: 0.3, alpha: 1)
                : UIColor(red: 0.3, green: 0.6, blue: 1, alpha: 1)
            line.colorBlendFactor = 1
            line.zPosition = -1
            line.isHidden = true
            playLayer.addChild(line)
            lines.append((change.t, line))
        }
        return lines
    }()

    private func updateSpeedLines(now: Double) {
        let top = size.height - baseLineY + 10
        for (t, line) in speedLines {
            if line.parent == nil { playLayer.addChild(line) }
            let gap = gap(now, t)
            line.isHidden = gap < 0 || gap > top
            if !line.isHidden { line.position = CGPoint(x: size.width / 2, y: lineY + gap) }
        }
        for (t, line) in glitchLines {
            if line.parent == nil { playLayer.addChild(line) }
            let gap = gap(now, t)
            line.isHidden = gap < 0 || gap > top
            if !line.isHidden { line.position = CGPoint(x: size.width / 2, y: lineY + gap) }
        }
    }

    /// RORRE 음원 변조(되감기·스킵·가감배속) 지점을 미리 보여 주는 보라-홍색 가로줄
    private lazy var glitchLines: [(t: Double, node: SKSpriteNode)] = {
        guard mode != .crowning, let markers = audioTimeline?.markers else { return [] }
        return markers.filter { $0.t > 0.05 }.map { marker in
            let line = SKSpriteNode(texture: GameScene.fadedLineTexture)
            line.size = CGSize(width: size.width, height: 4)
            line.color = UIColor(hex: 0xff3864)
            line.colorBlendFactor = 1
            line.zPosition = -0.8
            line.isHidden = true
            playLayer.addChild(line)
            return (marker.t, line)
        }
    }()

    /// RORRE 음원 구간이 바뀌는 순간 화면 흔들림과 상태 표시를 띄운다.
    private func updateAudioGlitch(now: Double) {
        guard let timeline = audioTimeline else { return }
        let idx = timeline.markerIndex(at: now)
        guard idx > lastAudioMarker else { return }
        lastAudioMarker = idx
        let marker = timeline.markers[idx]
        if !marker.text.isEmpty {
            glitchLabel.text = marker.text
            glitchLabel.removeAllActions()
            glitchLabel.alpha = 1
            glitchLabel.setScale(1.3)
            glitchLabel.run(.sequence([
                .scale(to: 1, duration: 0.07),
                .wait(forDuration: 0.55),
                .fadeOut(withDuration: 0.25),
            ]))
        }
        if !lite {
            glitchFlash.removeAllActions()
            glitchFlash.alpha = 0.14
            glitchFlash.run(.fadeOut(withDuration: 0.18))
            playLayer.removeAction(forKey: "rorreJolt")
            playLayer.position = .zero
            let jolt = SKAction.sequence([
                .moveTo(x: 7, duration: 0.022),
                .moveTo(x: -5, duration: 0.025),
                .moveTo(x: 2, duration: 0.02),
                .moveTo(x: 0, duration: 0.02),
            ])
            playLayer.run(jolt, withKey: "rorreJolt")
        }
    }

    /// 지금(now)부터 time까지의 화면상 거리 (변속 반영)
    private func gap(_ now: Double, _ time: Double) -> CGFloat {
        CGFloat(scroll.distance(time) - scroll.distance(now)) * fallSpeed
    }

    /// 주어진 시각의 스캔라인 높이
    private func scanY(_ time: Double) -> CGFloat {
        let musicTime = audioTimeline?.position(at: time) ?? time
        let progress = ScanLine(bpm: chart.bpm, offset: chart.offset).progress(at: musicTime)
        let top = size.height * 0.76
        let bottom = size.height * 0.16
        return top - (top - bottom) * CGFloat(progress)
    }

    /// 노트를 쳐야 하는 화면 위치
    private func hitPoint(_ note: Note) -> CGPoint {
        switch mode {
        case .raining, .flowing:
            return warped(x(note), 0)
        case .crowning:
            let margin = radius * 1.8
            return CGPoint(x: min(max(CGFloat(note.x) * size.width, margin), size.width - margin),
                           y: scanY(note.t))
        }
    }

    private func spawn(_ live: LiveNote) {
        if mode == .crowning {
            spawnCircle(live)
            return
        }
        let node = SKNode()
        if live.partner != nil { addPairGlow(to: node, live) }
        if live.kind == .hold {
            let bar = SKSpriteNode(texture: barTexture)
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.centerRect = CGRect(x: 0, y: 0.25, width: 1, height: 0.5)
            bar.color = live.partner == nil ? live.color : NoteArt.pairGold
            bar.colorBlendFactor = 1
            bar.alpha = 0.45
            bar.zPosition = -0.1
            node.addChild(bar)
            live.bar = bar
        }
        switch live.kind {
        case .tap where mode == .flowing, .hold where mode == .flowing:
            // 플로잉: 납작한 건반. 탭은 꽉 찬 건반, 홀드는 테두리 건반.
            let key = SKSpriteNode(texture: live.kind == .hold ? keyHoldTexture : keyTexture)
            key.color = live.partner == nil ? .white : NoteArt.pairGold
            key.colorBlendFactor = live.partner == nil ? 0 : 0.6
            node.addChild(key)
        case .flow:
            // 흐름 노트: 가는 물줄기 같은 건반. 손가락을 대고 있거나 쓸고 지나가면 된다.
            let key = SKSpriteNode(texture: keyFlowTexture)
            key.color = theme.accent
            key.colorBlendFactor = 1
            node.addChild(key)
        case .tap, .hold:
            if let next = live.nextStair {
                let band = addStairBand(to: node, from: live, to: next)
                live.band = band
                if live.kind == .hold { live.stairBand = band }
            }
            // 탭은 빛나는 흰 원, 홀드는 속이 빈 원
            let head = SKSpriteNode(texture: live.kind == .hold ? holdTexture : tapTexture)
            head.size = CGSize(width: radius * 3.4, height: radius * 3.4)
            head.zPosition = 0.1
            node.addChild(head)
        case .stair:
            if let next = live.nextStair {
                // 다음 칸까지 잇는 띠. 어디까지 누르고 있어야 하는지 보여준다.
                live.band = addStairBand(to: node, from: live, to: next)
            }
            let head = SKSpriteNode(texture: tapTexture)
            // 일반 탭의 절반쯤 되는 작은 원. 띠(0.7)보다는 넓어야 칸이 보인다. 판정 범위는 그대로다.
            head.size = CGSize(width: radius * 1.8, height: radius * 1.8)
            head.zPosition = 0.1
            node.addChild(head)
        case .swipe:
            let head = SKSpriteNode(texture: live.note.dir == .left ? sakuraLeft : sakuraRight)
            head.size = CGSize(width: radius * 4, height: radius * 4)
            node.addChild(head)
        case .flower:
            let head = SKSpriteNode(texture: NoteArt.flower(radius: radius, color: live.color))
            head.size = CGSize(width: radius * 4.6, height: radius * 4.6)
            head.name = "flower"
            head.run(.repeatForever(.rotate(byAngle: .pi * 2, duration: 8)))
            node.addChild(head)
            let count = GameScene.label("\(live.note.count ?? 1)", size: radius * 0.9,
                                        font: "AvenirNext-Heavy")
            count.verticalAlignmentMode = .center
            node.addChild(count)
            live.countLabel = count
        }
        if let hint = live.note.hint {
            let label = GameScene.label(hint, size: 13)
            label.position = CGPoint(x: 0, y: -radius - 22)
            node.addChild(label)
        }
        playLayer.addChild(node)
        live.node = node
        live.state = .visible
    }

    private func addStairBand(to node: SKNode, from live: LiveNote, to next: Note) -> SKShapeNode {
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: x(next) - x(live.note),
                                 y: gap(live.note.t, next.t)))
        let band = SKShapeNode(path: path)
        band.strokeColor = live.color.withAlphaComponent(0.55)
        band.lineWidth = radius * 0.7
        band.lineCap = .round
        node.addChild(band)
        return band
    }

    /// 같은 시각의 탭끼리·홀드끼리 짝짓고(RORRE 3동타 이상 포함), 스테어 홀드·탭스테어홀드·계단 탭을 연결한다.
    private func linkNotes() {
        guard mode != .crowning else { return }
        var paired = Set<Int>()
        for (index, live) in notes.enumerated() {
            if (live.kind == .tap || live.kind == .hold), !paired.contains(index) {
                var chord = [index]
                for otherIndex in (index + 1)..<notes.count {
                    if notes[otherIndex].note.t - live.note.t >= 0.01 { break }
                    if notes[otherIndex].kind == live.kind, !paired.contains(otherIndex) {
                        chord.append(otherIndex)
                    }
                }
                chord.forEach { paired.insert($0) }
                if chord.count >= 2 {
                    let ordered = chord.sorted { notes[$0].note.x < notes[$1].note.x }
                    for k in 0..<(ordered.count - 1) {
                        notes[ordered[k]].partner = notes[ordered[k + 1]].note
                    }
                    notes[ordered[ordered.count - 1]].partner = notes[ordered[ordered.count - 2]].note
                }
            }
        }

        // 1. 계단이 아닌 노트들의 선을 먼저 확정한다.
        for live in notes where live.kind != .stair {
            let count = chart.lineCount(at: live.note.t)
            let column = { (x: Double) in min(Int(x * Double(count)), count - 1) }
            if let partner = live.partner, count > 1 {
                var left = column(min(live.note.x, partner.x))
                var right = column(max(live.note.x, partner.x))
                if left == right {
                    if right + 1 < count { right += 1 } else { left -= 1 }
                }
                live.lane = live.note.x <= partner.x ? left : right
            } else {
                live.lane = column(live.note.x)
            }
        }

        // 2. 스테어 홀드: 홀드 진행 시간 안에 같은 쪽에서 내려오는 계단을 해당 홀드에 묶는다.
        let holds = notes.filter { $0.kind == .hold }
        for hold in holds {
            let start = hold.note.t + 0.05
            let end = hold.note.t + hold.note.dur + 0.05
            for live in notes where live.kind == .stair && live.note.t >= start && live.note.t <= end {
                let dx = abs(live.note.x - hold.note.x)
                guard dx <= 0.30 else { continue }
                if let current = live.parentHold, abs(live.note.x - current.note.x) <= dx { continue }
                live.parentHold = hold
            }
            if let first = notes.first(where: { $0.parentHold === hold }),
               first.note.t - hold.note.t <= 0.50 {
                hold.nextStair = first.note
            }
        }

        // 3. 탭스테어홀드: 반대편 홀드와 함께 나온 탭의 라인에 계단을 붙인다.
        var inheritedLane: [Int: Int] = [:]
        for (index, live) in notes.enumerated() where live.kind == .tap {
            let hasOppositeHold = holds.contains {
                $0.note.t - 0.02 <= live.note.t
                    && live.note.t < $0.note.t + $0.note.dur
                    && abs($0.note.x - live.note.x) > 0.30
            }
            guard hasOppositeHold else { continue }
            for nextIndex in (index + 1)..<notes.count {
                let candidate = notes[nextIndex]
                if candidate.note.t - live.note.t > 0.50 { break }
                guard candidate.kind == .stair,
                      candidate.parentHold == nil,
                      candidate.note.t > live.note.t + 0.01,
                      abs(candidate.note.x - live.note.x) <= 0.30 else { continue }
                live.nextStair = candidate.note
                inheritedLane[nextIndex] = live.lane
                break
            }
        }

        // 4. 계단 탭의 선을 확정하고 같은 계통의 다음 계단으로 연결한다.
        for (index, live) in notes.enumerated() where live.kind == .stair {
            let count = chart.lineCount(at: live.note.t)
            let column = { (x: Double) in min(Int(x * Double(count)), count - 1) }
            if let hold = live.parentHold {
                live.lane = min(hold.lane, count - 1)
            } else if let lane = inheritedLane[index] {
                live.lane = min(lane, count - 1)
            } else {
                live.lane = column(live.note.x)
            }

            for nextIndex in (index + 1)..<notes.count {
                let candidate = notes[nextIndex]
                if candidate.note.t - live.note.t > 0.50 { break }
                guard candidate.kind == .stair,
                      candidate.note.t > live.note.t,
                      candidate.parentHold === live.parentHold else { continue }
                let sameLine = live.parentHold != nil
                    || abs(candidate.note.x - live.note.x) <= 0.30
                    || chart.lineCount(at: candidate.note.t) == 1
                guard sameLine else { continue }
                live.nextStair = candidate.note
                if live.parentHold == nil {
                    inheritedLane[nextIndex] = live.lane
                }
                break
            }
        }
    }

    /// 투클릭·투홀드는 금빛으로 빛나고, 둘 사이를 선으로 잇는다.
    private func addPairGlow(to node: SKNode, _ live: LiveNote) {
        let glow = SKSpriteNode(texture: GameScene.glowTexture)
        glow.size = CGSize(width: radius * 5.5, height: radius * 5.5)
        glow.color = NoteArt.pairGold
        glow.colorBlendFactor = 1
        glow.zPosition = -0.2
        glow.run(.repeatForever(.sequence([.fadeAlpha(to: 0.5, duration: 0.25),
                                           .fadeAlpha(to: 1, duration: 0.25)])))
        node.addChild(glow)
        // 선은 한쪽에서만 그린다.
        if let partner = live.partner, x(partner) > x(live.note) {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: radius, y: 0))
            path.addLine(to: CGPoint(x: max(radius, x(partner) - x(live.note) - radius), y: 0))
            let link = SKShapeNode(path: path)
            link.strokeColor = NoteArt.pairGold
            link.lineWidth = 3
            node.addChild(link)
            live.link = link
        }
    }

    private func spawnCircle(_ live: LiveNote) {
        let node = SKNode()
        node.position = hitPoint(live.note)
        // 먼저 칠 노트가 위에 보이게 한다.
        node.zPosition = CGFloat(-live.note.t / 1000)

        let body = SKShapeNode(circleOfRadius: radius * 1.25)
        body.fillColor = live.color.withAlphaComponent(0.85)
        body.strokeColor = .white
        body.lineWidth = 3
        node.addChild(body)

        let number = GameScene.label("\(live.number)", size: radius, font: "AvenirNext-DemiBold")
        number.verticalAlignmentMode = .center
        number.zPosition = 0.0001
        node.addChild(number)

        if live.kind == .hold {
            // 바깥 호의 길이가 남은 홀드 시간
            let arc = SKShapeNode()
            arc.strokeColor = .white
            arc.lineWidth = 6
            arc.lineCap = .round
            node.addChild(arc)
            live.tail = arc
        }

        let approach = SKShapeNode(circleOfRadius: radius * 1.25)
        approach.strokeColor = live.color
        approach.lineWidth = 3
        approach.fillColor = .clear
        node.addChild(approach)
        live.approachCircle = approach

        playLayer.addChild(node)
        live.node = node
        live.state = .visible
    }

    private func positionCircle(_ live: LiveNote, now: Double) {
        guard let node = live.node else { return }
        let untilHit = live.note.t - now
        let remainingApproach = CGFloat(min(max(untilHit / approach, 0), 1))
        live.approachCircle?.setScale(1 + 2 * remainingApproach)
        live.approachCircle?.isHidden = live.state == .held
        node.alpha = min(1, (1 - remainingApproach) * 4)
        if let arc = live.tail {
            let left = live.state == .held
                ? min(max((live.note.t + live.note.dur - now) / live.note.dur, 0), 1)
                : 1
            let path = CGMutablePath()
            path.addArc(center: .zero, radius: radius * 1.6, startAngle: .pi / 2,
                        endAngle: .pi / 2 - 2 * .pi * CGFloat(left) * 0.999, clockwise: true)
            arc.path = path
        }
    }

    private func updateTrack(now: Double) {
        // 플로잉은 선 없이 판정선 하나만 쓴다.
        if mode == .flowing { return }
        if mode == .crowning {
            scanLine.position.y = scanY(now)
            // 다음에 칠 순서대로 원들을 잇는다.
            let path = CGMutablePath()
            for live in onScreen where live.state == .visible {
                guard let node = live.node else { continue }
                if path.isEmpty { path.move(to: node.position) } else { path.addLine(to: node.position) }
            }
            guideLine.path = path.copy(dashingWithPhase: 0, lengths: [4, 10])
            return
        }
        let active = chart.lineCount(at: now)
        for lane in 0..<GameScene.maxLines {
            let ring = rings[lane]
            if trackHidden {
                ring.isHidden = true
                lines[lane].path = nil
                glows[lane].path = nil
                branches[lane].path = nil
                continue
            }
            let upcoming = notes[head...].lazy.filter { $0.lane == lane && $0.state != .done }
            let next = upcoming.first
            if lane < active {
                // 화면에 아직 안 나온 다음 노트 쪽으로도 링은 미리 움직인다.
                // 노트가 없으면 자기 칸의 가운데로 돌아간다.
                let home = size.width * (CGFloat(lane) + 0.5) / CGFloat(active)
                let target = next.map { x($0.note) } ?? home
                ringX[lane] += (target - ringX[lane]) * 0.2
            } else {
                // 쉬는 선은 마지막 선의 링 뒤에 숨어 있다가, 나뉠 때 거기서 갈라져 나온다.
                // 합쳐질 때는 그 링 쪽으로 미끄러져 들어간다.
                ringX[lane] += (ringX[active - 1] - ringX[lane]) * 0.2
            }
            ring.position = warped(ringX[lane], 0)
            ring.isHidden = lane >= active
            // 쉬는 선은 곧 나올 노트가 있을 때만 그린다 (갈라지는 모습).
            guard !linesHidden, lane < active || next != nil else {
                lines[lane].path = nil
                glows[lane].path = nil
                branches[lane].path = nil
                continue
            }
            if warp.active {
                drawWarpedTrack(lane, notes: upcoming.filter { $0.note.t > now }, now: now)
                continue
            }
            branches[lane].path = nil
            // 선은 화면 밖의 노트까지 부드러운 곡선으로 이어서 항상 흐르게 한다.
            let path = CGMutablePath()
            var last = ring.position
            path.move(to: last)
            for live in upcoming where live.note.t > now {
                let point = CGPoint(x: x(live.note),
                                    y: lineY + gap(now, live.note.t))
                let middle = (last.y + point.y) / 2
                path.addCurve(to: point,
                              control1: CGPoint(x: last.x, y: middle),
                              control2: CGPoint(x: point.x, y: middle))
                last = point
                if point.y > size.height { break }
            }
            // 이 선에 남은 노트가 없으면 위로 곧게 뻗어 자리를 지킨다.
            if path.currentPoint == ring.position {
                path.addLine(to: CGPoint(x: ring.position.x, y: size.height))
            }
            lines[lane].path = path
            glows[lane].path = lite ? nil : path
        }
    }

    private func pulse(now: Double) {
        let musicNow = audioTimeline?.position(at: now) ?? now
        var beat = ((musicNow - chart.offset) * chart.bpm / 60).truncatingRemainder(dividingBy: 1)
        if beat < 0 { beat += 1 }
        let strength = CGFloat(max(0, 1 - beat * 3))
        rings.forEach { $0.setScale(1 + 0.08 * strength) }
        animateLine()
    }

    // MARK: - 카메라 연출

    /// 설정(켜기·약하게·끄기)만 곱한다. 세기는 채보가가 채보에 직접 적는다.
    private lazy var cameraScale: CGFloat = {
        mode == .raining && !startsInCalibration && !lite ? Settings.cameraMotion.scale : 0
    }()

    private typealias Section = (t0: Double, t1: Double, power: Double)

    /// 카메라 상태: 확대, 기울기(도), 무대가 옮겨진 정도(화면 크기 대비 비율)
    private struct CameraPose {
        var zoom: CGFloat = 1
        var angle: CGFloat = 0
        var x: CGFloat = 0
        var y: CGFloat = 0

        func mixed(_ other: CameraPose, _ t: CGFloat) -> CameraPose {
            CameraPose(zoom: zoom + (other.zoom - zoom) * t, angle: angle + (other.angle - angle) * t,
                       x: x + (other.x - x) * t, y: y + (other.y - y) * t)
        }
    }

    private struct CameraMove {
        let t: Double
        let dur: Double
        let ease: String
        let from: CameraPose
        let to: CameraPose

        func pose(at time: Double) -> CameraPose {
            guard dur > 0, time < t + dur else { return to }
            let u = CGFloat(max((time - t) / dur, 0))
            switch ease {
            case "linear": return from.mixed(to, u)
            case "in": return from.mixed(to, u * u * u)
            case "out": return from.mixed(to, 1 - pow(1 - u, 3))
            default: return from.mixed(to, u * u * (3 - 2 * u))
            }
        }
    }

    /// 채보의 camera 기믹을 시간 순서로 잇는다. 적지 않은 값은 직전 목표를 그대로 이어받는다.
    /// camera가 없는 채보에서는 카메라가 움직이지 않는다.
    private lazy var cameraMoves: [CameraMove] = {
        var moves: [CameraMove] = []
        var target = CameraPose()
        for key in (chart.level.gimmicks ?? []).filter({ $0.kind == .camera }).sorted(by: { $0.t < $1.t }) {
            func clamped(_ value: Double?, _ range: ClosedRange<Double>, _ old: CGFloat) -> CGFloat {
                value.map { CGFloat(min(max($0, range.lowerBound), range.upperBound)) } ?? old
            }
            target.zoom = clamped(key.zoom, 0.9...1.6, target.zoom)
            target.angle = clamped(key.angle, -30...30, target.angle)
            target.x = clamped(key.x, -0.25...0.25, target.x)
            target.y = clamped(key.y, -0.25...0.25, target.y)
            // 앞 움직임이 끝나기 전에 시작하면, 그 순간의 자리에서 이어 간다.
            let from = moves.last?.pose(at: key.t) ?? CameraPose()
            moves.append(CameraMove(t: key.t, dur: max(key.dur ?? 1, 0), ease: key.ease ?? "smooth",
                                    from: from, to: target))
        }
        return moves
    }()

    private func weight(of sections: [Section], at time: Double) -> Double {
        let beat = 60 / max(chart.bpm, 1)
        var weight = 0.0
        for section in sections where time > section.t0 - beat && time < section.t1 + beat {
            let enter = min(max((time - section.t0 + beat) / beat, 0), 1)
            let leave = min(max((section.t1 + beat - time) / beat, 0), 1)
            let ramp = min(enter, leave)
            weight = max(weight, ramp * ramp * (3 - 2 * ramp) * section.power)
        }
        return weight
    }

    private func resetCamera() { apply(CameraPose()) }

    private func apply(_ pose: CameraPose) {
        // 판정선 조금 위를 중심으로 돌려, 링은 크게 벗어나지 않게.
        let pivot = CGPoint(x: size.width / 2, y: lineY + (size.height - lineY) * 0.3)
        let radians = pose.angle * .pi / 180
        stage.zRotation = radians
        // 기울어진 만큼 살짝 더 당겨서 화면 모서리가 비지 않게.
        stage.setScale(pose.zoom + abs(sin(radians)) * 0.6)
        stage.position = CGPoint(x: pivot.x + pose.x * size.width, y: pivot.y + pose.y * size.height)
        stageInner.position = CGPoint(x: -pivot.x, y: -pivot.y)
    }

    /// 채보가가 적은 camera 기믹대로만 움직인다. now는 노트와 같은 게임 시각이다.
    private func updateCamera(now: Double) {
        guard cameraScale > 0, !cameraMoves.isEmpty else { return }
        let pose = cameraMoves.last { $0.t <= now }?.pose(at: now) ?? CameraPose()
        apply(CameraPose().mixed(pose, cameraScale))
    }

    // MARK: - 궤적 연출

    /// 이번 프레임의 궤적 변형. 노트·링·선·띠가 모두 같은 변형을 거쳐서 서로 어긋나지 않는다.
    private struct Warp {
        /// 갈라지는 세기
        var split: CGFloat = 0
        /// 끝난 자리바꿈 수와, 진행 중이거나 곧 시작할 자리바꿈의 시작까지 남은 박
        var swapsDone = 0
        var swaps: [CGFloat] = []
        var active: Bool { split > 0.01 || swapsDone % 2 == 1 || !swaps.isEmpty }
    }

    private static let swapBeats: CGFloat = 2
    /// 선 꼭대기는 링보다 이만큼 앞선 박의 모양이다. 그래서 교차점이 위에서 링으로 내려온다.
    private static let swapLead: CGFloat = 2.5

    /// TORMENT 이상은 선이 네 갈래로, 그 아래는 두 갈래로 갈라진다.
    private lazy var branchSides: [CGFloat] =
        ["torment", "special", "rorre"].contains(chart.level.difficulty) ? [-1, -0.5, 0.5, 1] : [-1, 1]

    /// 궤적 연출의 한 박(초). 아주 빠른 곡은 두 박을 한 박으로 센다.
    private var warpBeat: Double { 60 / max(chart.bpm, 1) * (chart.bpm > 170 ? 2 : 1) }

    /// 궤적 연출은 채보가가 split·swap으로 적은 구간에만 넣는다. 자동으로는 넣지 않는다.
    private lazy var warpSections: (split: [Section], swaps: [Double]) = {
        let gimmicks = chart.level.gimmicks ?? []
        let sections = { (kind: Gimmick.Kind) -> [Section] in
            gimmicks.filter { $0.kind == kind }.map { ($0.t, $0.t1 ?? $0.t + 8, $0.power ?? 1) }
        }
        return (sections(.split), cameraScale >= 1 ? swapTimes(in: sections(.swap)) : [])
    }()

    /// 구간마다 8박(짧은 구간은 4박)에 한 번 자리를 바꾼다. 짝수 번만 바꿔서 끝나면 늘 제자리다.
    private func swapTimes(in sections: [Section]) -> [Double] {
        sections.flatMap { section -> [Double] in
            let length = section.t1 - section.t0
            let step = warpBeat * (length < warpBeat * 16 ? 4 : 8)
            let times = Array(stride(from: section.t0, through: section.t1 - warpBeat * Double(GameScene.swapBeats),
                                     by: step))
            return Array(times.prefix(times.count / 2 * 2))
        }.sorted()
    }

    private func updateWarp(now: Double) {
        warp = Warp()
        guard cameraScale > 0 else { return }
        warp.split = CGFloat(weight(of: warpSections.split, at: now)) * cameraScale
        for time in warpSections.swaps {
            let ahead = CGFloat((time - now) / warpBeat)
            if ahead <= -GameScene.swapBeats {
                warp.swapsDone += 1
            } else if ahead < GameScene.swapLead {
                warp.swaps.append(ahead)
            } else {
                break
            }
        }
    }

    /// 판정선에서 height만큼 위, 가로 x인 자리가 변형된 뒤 화면 어디인지
    private func warped(_ x: CGFloat, _ height: CGFloat) -> CGPoint {
        guard warp.active else { return CGPoint(x: x, y: lineY + height) }
        let rise = min(max(height / max(size.height - lineY, 1), 0), 1)
        let center = size.width / 2
        var point = CGPoint(x: x, y: lineY + height)
        // 자리바꿈: 가운데를 축으로 반 바퀴 돈다. 위아래로도 벌어져서 동시 노트가 겹치지 않는다.
        if warp.swapsDone % 2 == 1 || !warp.swaps.isEmpty {
            var turns = CGFloat(warp.swapsDone)
            for start in warp.swaps {
                let t = min(max((rise * GameScene.swapLead - start) / GameScene.swapBeats, 0), 1)
                turns += t * t * (3 - 2 * t)
            }
            let angle = turns * .pi
            point.x = center + (x - center) * cos(angle)
            point.y += (x - center) * sin(angle) * 0.35
        }
        // 줌인돼도 노트가 잘리지 않게 좌우를 조금 남긴다.
        let margin = min(radius * 1.9, x, size.width - x)
        point.x = min(max(point.x, margin), size.width - margin)
        return point
    }

    /// 변형된 선과 갈라지는 가지를 그린다. 원래 곡선을 잘게 나눠 점마다 변형한다.
    private func drawWarpedTrack(_ lane: Int, notes upcoming: [LiveNote], now: Double) {
        let top = size.height - lineY + 40
        var samples = [CGPoint(x: ringX[lane], y: 0)]
        func extend(to end: CGPoint) {
            let start = samples[samples.count - 1]
            let rise = end.y - start.y
            let steps = max(Int(min(rise, 40000) / 14), 2)
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps)
                samples.append(CGPoint(x: start.x + (end.x - start.x) * t * t * (3 - 2 * t),
                                       y: start.y + rise * (1.5 * t * (1 - t) + t * t * t)))
                if samples[samples.count - 1].y > top { return }
            }
        }
        for live in upcoming {
            extend(to: CGPoint(x: x(live.note), y: gap(now, live.note.t)))
            if samples[samples.count - 1].y > top { break }
        }
        if samples.count == 1 { extend(to: CGPoint(x: ringX[lane], y: top)) }

        let path = CGMutablePath()
        path.addLines(between: samples.map { warped($0.x, $0.y) })
        lines[lane].path = path
        glows[lane].path = path

        // 가지: 링에서 갈라져 벌어졌다가 화면 위쪽에서 다시 합쳐진다.
        guard warp.split > 0.01 else { branches[lane].path = nil; return }
        let reach = (size.height - lineY) * 0.8
        let spread = warp.split * size.width * 0.16
        let split = CGMutablePath()
        for side: CGFloat in branchSides {
            let points = samples.filter { $0.y <= reach }.map { sample -> CGPoint in
                var point = warped(sample.x, sample.y)
                point.x += side * spread * sin(.pi * max(sample.y, 0) / reach)
                return point
            }
            if points.count > 1 { split.addLines(between: points) }
        }
        branches[lane].path = split
        branches[lane].alpha = min(warp.split * 0.8, 0.6)
    }

    /// 노트에 붙은 띠·짝 선·홀드 꼬리를 휜 궤적에 맞춘다. 연출이 끝난 프레임에는 곧은 모양으로 되돌린다.
    private func bend(_ live: LiveNote, node: SKNode, now: Double, height: CGFloat) {
        live.bent = warp.active
        let origin = node.position
        func strip(to endX: CGFloat, _ endHeight: CGFloat) -> CGPath {
            let startX = x(live.note)
            let visible = min(endHeight, size.height - lineY + 60)
            let steps = warp.active ? max(Int((visible - height) / 14), 1) : 1
            let last = warp.active ? max(visible, height) : endHeight
            let path = CGMutablePath()
            path.addLines(between: (0...steps).map { step in
                let h = height + (last - height) * CGFloat(step) / CGFloat(steps)
                let along = endHeight > height ? (h - height) / (endHeight - height) : 0
                let point = warped(startX + (endX - startX) * along, h)
                return CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            })
            return path
        }
        if let band = live.band, let next = live.nextStair, !band.isHidden {
            band.path = strip(to: x(next), gap(now, next.t))
        }
        if let link = live.link, let partner = live.partner {
            let other = warped(x(partner), height)
            let dx = other.x - origin.x, dy = other.y - origin.y
            let length = hypot(dx, dy)
            let path = CGMutablePath()
            if length > radius * 2 {
                path.move(to: CGPoint(x: dx / length * radius, y: dy / length * radius))
                path.addLine(to: CGPoint(x: dx * (1 - radius / length), y: dy * (1 - radius / length)))
            }
            link.path = path
        }
        if let bar = live.bar {
            bar.isHidden = warp.active
            if warp.active {
                let curve = live.curve ?? {
                    let curve = SKShapeNode()
                    curve.strokeColor = bar.color
                    curve.alpha = bar.alpha
                    curve.lineWidth = radius * 0.9
                    curve.lineCap = .round
                    curve.lineJoin = .round
                    curve.zPosition = bar.zPosition
                    node.addChild(curve)
                    live.curve = curve
                    return curve
                }()
                curve.path = strip(to: x(live.note), max(gap(now, live.note.t + live.note.dur), height))
            } else {
                live.curve?.removeFromParent()
                live.curve = nil
            }
        }
    }

    // MARK: - 판정선 연출

    /// 콤보 단계: 0(50 미만) · 1(50~) · 2(100~) · 3(200~)
    private var comboTier: CGFloat {
        CGFloat(keeper.combo >= 200 ? 3 : keeper.combo >= 100 ? 2 : keeper.combo >= 50 ? 1 : 0)
    }

    /// 판정선 위로 음악의 파동이 흐르고, 콤보가 쌓일수록·판정선이 움직일수록 더 빛난다.
    /// 박자마다 밝기나 굵기를 바꾸면 깜박거려 보이므로 그렇게 하지 않는다.
    private func animateLine() {
        guard !judgeLine.isHidden, !lite else { return }
        let tier = comboTier
        let motion = min(abs(lineY - lastLineY) * 0.5, 1)
        lastLineY = lineY
        lineHalo.position.y = lineY
        lineFlare.position.y = lineY
        lineHalo.size.height = 10 + 4 * tier + 24 * motion
        lineHalo.alpha = min(0.16 + 0.05 * tier + 0.5 * motion, 1)
        lineHalo.color = theme.accent.mixed(with: GameScene.colors[3], max(tier - 1, 0) * 0.25)
        if let musicWave, let player {
            let time = CACurrentMediaTime()
            musicWave.position.y = lineY
            musicWave.update(position: player.position(at: time), dt: min(time - lastWaveTime, 0.1))
            lastWaveTime = time
        }
    }

    /// 판정선 전체가 한 번 번쩍인다.
    private func flareLine(color: UIColor, height: CGFloat, peak: CGFloat, duration: Double) {
        guard !judgeLine.isHidden, !lite else { return }
        lineFlare.removeAction(forKey: "flare")
        lineFlare.color = color
        lineFlare.size.height = height
        lineFlare.alpha = peak
        lineFlare.run(.fadeOut(withDuration: duration), withKey: "flare")
    }

    /// 50콤보마다 금빛이 판정선을 따라 왼쪽에서 오른쪽으로 훑고 지나간다.
    private func sweepLine() {
        guard mode == .raining, !judgeLine.isHidden, !lite else { return }
        let gold = GameScene.colors[3]
        flareLine(color: gold, height: 46, peak: 0.85, duration: 0.7)
        let sweep = SKSpriteNode(texture: GameScene.glowTexture)
        sweep.size = CGSize(width: 240, height: 22)
        sweep.color = gold.mixed(with: .white, 0.35)
        sweep.colorBlendFactor = 1
        sweep.blendMode = .add
        sweep.position = CGPoint(x: -120, y: lineY)
        sweep.zPosition = -1.7
        playLayer.addChild(sweep)
        let move = SKAction.moveTo(x: size.width + 120, duration: 0.55)
        move.timingMode = .easeInEaseOut
        sweep.run(.sequence([move, .removeFromParent()]))
        comboLabel.removeAction(forKey: "milestone")
        comboLabel.run(.sequence([.scale(to: 1.3, duration: 0.08), .scale(to: 1, duration: 0.25)]),
                       withKey: "milestone")
    }

    private func lineReactsTo(_ judgement: Judgement, at point: CGPoint, color: UIColor) {
        if keeper.combo < lastMilestone { lastMilestone = 0 }
        switch judgement {
        case .miss:
            flareLine(color: GameScene.colors[0], height: 26, peak: 0.75, duration: 0.35)
        default:
            if keeper.combo >= lastMilestone + 50, keeper.combo % 50 == 0 {
                lastMilestone = keeper.combo
                sweepLine()
            }
        }
    }

    private func hideTrack() {
        rings.forEach { $0.isHidden = true }
        scanLine.isHidden = true
        (lines + glows + branches).forEach { $0.path = nil }
    }

    private func position(_ live: LiveNote, now: Double) {
        if mode == .crowning {
            positionCircle(live, now: now)
            return
        }
        guard let node = live.node else { return }
        let untilHit = live.note.t - now
        let held = live.state == .held
        // 인피니트 플라워는 판정선에 닿으면 터질 때까지 그 자리에 머문다.
        let stays = held || (live.kind == .flower && untilHit < 0)
        node.position = warped(x(live.note), stays ? 0 : gap(now, live.note.t))
        node.alpha = stays ? 1 : fadeAlpha(y: node.position.y)
        if let bar = live.bar {
            let end = live.note.t + live.note.dur
            let width = mode == .flowing ? keyWidth * 0.55 : radius * 0.9
            bar.size = CGSize(width: width, height: max(width, held ? max(0, gap(now, end)) : gap(live.note.t, end)))
        }
        if warp.active || live.bent { bend(live, node: node, now: now, height: stays ? 0 : gap(now, live.note.t)) }
    }

    private func remove(_ live: LiveNote) {
        live.state = .done
        live.node?.removeFromParent()
        live.node = nil
        live.tail = nil
        live.bar = nil
        live.stairBand = nil
        live.band = nil
        live.link = nil
        live.curve = nil
        live.parentHold = nil
        live.approachCircle = nil
        live.countLabel = nil
    }

    // MARK: - 판정

    private func hit(_ live: LiveNote, error: Double, touch: AnyHashable?) {
        let judgement: Judgement = live.kind == .swipe ? .swipe(error: error, master: options.master)
                                                       : .head(error: error, master: options.master)
        // 오토플레이, 누르고만 있던 계단 탭(touch == nil), 빗맞은 입력은 보정 표본에서 뺀다.
        if !autoplay && touch != nil && live.kind != .swipe && judgement != .miss { hitErrors.append(error) }
        judge(judgement, live)
        if live.kind == .hold && judgement != .miss {
            live.state = .held
            live.touch = touch
            live.lastTick = live.note.t + error
            live.stairBand?.isHidden = true
            if let touch { fingers[touch]?.holding = true }
        } else {
            remove(live)
        }
    }

    private func tapFlower(_ live: LiveNote) {
        let needed = max(live.note.count ?? 1, 1)
        live.taps += 1
        live.countLabel?.text = "\(max(needed - live.taps, 0))"
        effects.flowerTap(at: hitPoint(live.note), color: live.color)
        if let head = live.node?.childNode(withName: "flower") {
            // 두드릴수록 부풀어 오른다.
            head.setScale(1 + 0.5 * CGFloat(live.taps) / CGFloat(needed))
        }
        if live.taps >= needed { finishFlower(live) }
    }

    private func finishFlower(_ live: LiveNote) {
        let needed = max(live.note.count ?? 1, 1)
        let judgement = Judgement.flower(fraction: Double(live.taps) / Double(needed))
        if live.taps >= needed {
            keeper.burstFlower()
            effects.flowerBloom(at: hitPoint(live.note), color: live.color)
            let bonus = GameScene.label("BONUS +\(ScoreKeeper.flowerBonus.formatted())", size: 22,
                                        color: NoteArt.pairGold, font: "AvenirNext-Heavy")
            bonus.position = CGPoint(x: size.width / 2, y: lineY + 170)
            playLayer.addChild(bonus)
            bonus.run(.sequence([.group([.moveBy(x: 0, y: 40, duration: 0.8),
                                         .sequence([.wait(forDuration: 0.5), .fadeOut(withDuration: 0.3)])]),
                                 .removeFromParent()]))
        }
        judge(judgement, live)
        remove(live)
    }

    private func finishHold(_ live: LiveNote, at time: Double) {
        let fraction = (time - live.note.t) / max(live.note.dur, 0.001)
        let tail = Judgement.tail(heldFraction: fraction, master: options.master)
        live.tailJudgement = tail
        judge(tail, live)
        if let touch = live.touch {
            fingers[touch]?.holding = false
            if autoplay { fingers[touch] = nil }
        }
        remove(live)
    }

    /// 홀드 끝(마지막 0.15초)에 놓인 계단이면, 이미 뗀 부모 홀드의 꼬리 판정. 꼬리가 MISS면 nil.
    /// 홀드 중간의 계단은 일찍 떼면 그대로 놓친다.
    private func releasedTail(before stair: LiveNote) -> Judgement? {
        guard let hold = stair.parentHold, let tail = hold.tailJudgement, tail != .miss,
              stair.note.t >= hold.note.t + hold.note.dur - 0.15 else { return nil }
        return tail
    }

    private func judge(_ judgement: Judgement, _ live: LiveNote) {
        keeper.apply(judgement)
        if options.has(.ap), judgement != .perfect, !autoplay { apFailed = true }
        updateHUD()
        let point = hitPoint(live.note)
        let (text, color): (String, UIColor) = switch judgement {
        case .perfect: ("PERFECT", GameScene.colors[1])
        case .good: ("GOOD", GameScene.colors[3])
        case .miss: ("MISS", GameScene.colors[0])
        }
        judgeLabel.text = text
        judgeLabel.fontColor = color
        judgeLabel.removeAllActions()
        judgeLabel.alpha = 1
        judgeLabel.setScale(1.25)
        judgeLabel.run(.sequence([.scale(to: 1, duration: 0.08), .wait(forDuration: 0.35),
                                  .fadeOut(withDuration: 0.2)]))
        lineReactsTo(judgement, at: point, color: live.color)
        effects.tier = Int(comboTier)
        showEffect(judgement, live, at: point)
    }

    /// 노트 종류와 판정에 맞는 이펙트를 보여준다.
    private func showEffect(_ judgement: Judgement, _ live: LiveNote, at point: CGPoint) {
        guard judgement != .miss else {
            if lastMissed !== live { effects.miss(at: point) }
            lastMissed = live
            return
        }
        let perfect = judgement == .perfect
        // 홀드는 머리를 판정한 뒤에 held가 되므로, held면 꼬리 판정이다.
        let isTail = live.state == .held
        switch live.kind {
        case .tap: effects.tap(at: point, color: live.color, perfect: perfect)
        case .hold where isTail: effects.holdEnd(at: point, color: live.color, perfect: perfect)
        case .hold: effects.holdStart(at: point, color: live.color, perfect: perfect)
        case .stair:
            let dx = live.nextStair.map { x($0) - x(live.note) } ?? 0
            effects.stair(at: point, color: live.color, direction: abs(dx) < 1 ? 0 : dx > 0 ? 1 : -1, perfect: perfect)
        case .swipe: effects.swipe(at: point, direction: live.note.dir == .left ? -1 : 1, perfect: perfect)
        case .flow: effects.flow(at: point, color: live.color)
        // 개화는 finishFlower에서 보여준다.
        case .flower: break
        }
        if live.partner != nil, !isTail {
            if let last = lastPairHit, abs(last.time - live.note.t) < 0.01 { effects.pair(from: last.point, to: point) }
            lastPairHit = (live.note.t, point)
        }
    }

    /// 홀드 꼬리: 위아래가 둥근 막대. 가운데만 늘려서 길이를 바꾼다.
    private lazy var barTexture: SKTexture = {
        let width = radius * 0.9
        let size = CGSize(width: width, height: width * 2)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: width / 2).fill()
        }
        return SKTexture(image: image)
    }()

    /// 플로잉 건반: 둥근 납작한 막대. filled면 속이 찬 탭, 아니면 테두리만 있는 홀드.
    private func keyImage(height: CGFloat, filled: Bool, glow: Bool) -> SKTexture {
        let pad: CGFloat = glow ? 10 : 2
        let rect = CGRect(x: pad, y: pad, width: keyWidth, height: height)
        let size = CGSize(width: keyWidth + pad * 2, height: height + pad * 2)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let path = UIBezierPath(roundedRect: rect, cornerRadius: height / 2)
            if glow {
                context.cgContext.setShadow(offset: .zero, blur: 8, color: UIColor.white.withAlphaComponent(0.8).cgColor)
            }
            UIColor.white.setFill()
            UIColor.white.setStroke()
            if filled {
                path.fill()
            } else {
                UIColor.white.withAlphaComponent(0.18).setFill()
                path.fill()
                path.lineWidth = 3
                path.stroke()
            }
        }
        return SKTexture(image: image)
    }
    /// 스와이프 벚꽃. 그리는 데 한 프레임 넘게 걸려서, 나올 때마다가 아니라 곡을 시작할 때 한 번만 그린다.
    private lazy var sakuraLeft = NoteArt.sakura(radius: radius, direction: .left)
    private lazy var sakuraRight = NoteArt.sakura(radius: radius, direction: .right)
    private lazy var keyTexture = keyImage(height: radius * 0.75, filled: true, glow: true)
    private lazy var keyHoldTexture = keyImage(height: radius * 0.75, filled: false, glow: true)
    private lazy var keyFlowTexture = keyImage(height: radius * 0.35, filled: true, glow: false)

    private func updateHUD() { hudDirty = true }

    private func applyHUD() {
        hudDirty = false
        scoreLabel.text = keeper.liveScoreText
        accuracyLabel.text = String(format: "%.2f%%", keeper.accuracy)
        comboLabel.text = keeper.combo > 1 ? "\(keeper.combo)" : ""
        comboCaption.text = keeper.combo > 1 ? "COMBO" : ""
    }

    // MARK: - 터치

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let location = touch.location(in: self)
            if let button = buttons.first(where: { $0.node.contains(location) }) {
                button.action()
                return
            }
            if calibration != nil {
                tapCalibration(touch)
            } else if phase == .playing, let player {
                if !pauseButton.isHidden,
                   hypot(location.x - pauseButton.position.x, location.y - pauseButton.position.y) < 36 {
                    pauseGame()
                    return
                }
                // 오토플레이 중에는 손가락이 노트 판정에 끼어들지 않는다 (일시정지만 가능)
                if autoplay { continue }
                player.playClick()
                // 프레임 시각이 아니라 손가락이 실제로 닿은 시각으로 판정한다.
                touchDown(ObjectIdentifier(touch), at: location, time: player.songTime(at: touch.timestamp))
            }
        }
    }

    private func tapCalibration(_ touch: UITouch) {
        calibration?.tap(at: touch.timestamp)
        let count = calibration?.errors.count ?? 0
        calibrationStatus.text = count == 0 ? "카운트인…" : "측정 중… \(count) / \(Calibration.measured)"
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard phase == .playing, !autoplay, let player else { return }
        for touch in touches {
            touchMove(ObjectIdentifier(touch), to: touch.location(in: self),
                      time: player.songTime(at: touch.timestamp))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }

    private func release(_ touches: Set<UITouch>) {
        guard phase == .playing, !autoplay, let player else { return }
        for touch in touches {
            touchUp(ObjectIdentifier(touch), time: player.songTime(at: touch.timestamp))
        }
    }

    // 아래 세 함수는 실제 손가락과 오토플레이가 함께 쓴다.

    private func touchDown(_ id: AnyHashable, at location: CGPoint, time: Double) {
        fingers[id] = Finger(origin: location, at: location)
        // 인피니트 플라워가 판정선에 있으면 탭이 꽃으로 간다.
        let flower = onScreen.first(where: {
            $0.state == .visible && $0.kind == .flower
                && time >= $0.note.t - Judgement.missWindow && time <= $0.note.t + $0.note.dur
        })
        // 레이닝: 화면 어디를 눌러도 타이밍이 가장 가까운 노트를 친다.
        // 크라우닝: 손가락이 그 원 위에 있어야 한다.
        // 카메라가 기울어 있어도 무대 안 좌표로 바꿔 가로 위치를 비교한다.
        let local = stageInner.convert(location, from: self)
        let candidates = onScreen
            .filter { $0.state == .visible && abs($0.note.t - time) <= Judgement.missWindow }
            .filter {
                switch $0.kind {
                case .tap, .hold: true
                // 일찍 누른 손가락은 그대로 두면 제때 처리되므로 여기서 판정하지 않는다.
                case .stair: time >= $0.note.t - 0.08
                case .swipe, .flower, .flow: false
                }
            }
            .filter {
                // 플로잉: 손가락이 그 건반의 가로 위치에 있어야 한다.
                if mode == .flowing { return abs(location.x - x($0.note)) <= keyTolerance }
                guard mode == .crowning else { return true }
                let point = hitPoint($0.note)
                return hypot(location.x - point.x, location.y - point.y) <= radius * 2.2
            }
        // 연타에서 조금 늦게 누르면 다음 노트가 더 가까울 때가 있다. 그때 다음 노트를 치면 앞 노트가 MISS가 되므로,
        // 아직 PERFECT로 칠 수 있는 앞 노트가 남아 있으면 그 노트부터 친다. (계단은 저절로 처리되니 뺀다.)
        let overdue = candidates.filter {
            $0.kind != .stair && time >= $0.note.t
                && Judgement.head(error: time - $0.note.t, master: options.master) == .perfect
        }
        let first = overdue.map(\.note.t).min()
        let target = (first.map { t in overdue.filter { $0.note.t - t <= 0.005 } } ?? candidates)
            .min {
                // 동시에 나온 두 노트는 손가락에 가까운 쪽부터
                let a = abs($0.note.t - time), b = abs($1.note.t - time)
                if abs(a - b) > 0.005 { return a < b }
                return abs(hitPoint($0.note).x - local.x) < abs(hitPoint($1.note).x - local.x)
            }
        if let flower {
            // 꽃이 피기 전에는 바로 앞에 남은 노트를 먼저 친다. 그 노트가 꽃에 먹히지 않게.
            let before = target.map { time < flower.note.t && $0.note.t < flower.note.t } ?? false
            if !before {
                tapFlower(flower)
                return
            }
        }
        guard let target else { return }
        let error = time - target.note.t
        // 이미 저절로 처리된 계단을 직접 누른 터치다. 다음 노트를 미리 써 버리지 않게 흘려보낸다.
        slidStairs.removeAll { time - $0 > 0.1 }
        if let index = slidStairs.firstIndex(where: { abs($0 - time) <= 0.1 && abs($0 - time) < abs(error) }) {
            slidStairs.remove(at: index)
            return
        }
        // GOOD도 안 될 만큼 일찍 누른 터치로는 노트를 없애지 않는다. 제때 다시 누를 수 있다.
        if error < 0, Judgement.head(error: error, master: options.master) == .miss { return }
        hit(target, error: error, touch: id)
    }

    private func touchMove(_ id: AnyHashable, to location: CGPoint, time: Double) {
        fingers[id]?.at = location
        guard var finger = fingers[id], !finger.holding, !finger.swiped else { return }
        let dx = location.x - finger.origin.x
        guard abs(dx) >= 36, abs(dx) > abs(location.y - finger.origin.y) else { return }
        let direction: Note.Direction = dx > 0 ? .right : .left
        let target = onScreen
            .filter {
                $0.state == .visible && $0.kind == .swipe && ($0.note.dir ?? .right) == direction
                    && abs($0.note.t - time) <= Judgement.missWindow
            }
            .min { abs($0.note.t - time) < abs($1.note.t - time) }
        if let target {
            finger.swiped = true
            fingers[id] = finger
            hit(target, error: time - target.note.t, touch: id)
        } else {
            // 아직 때가 아니면 여기서부터 다시 잰다.
            finger.origin = location
            fingers[id] = finger
        }
    }

    private func touchUp(_ id: AnyHashable, time: Double) {
        for live in onScreen where live.state == .held && live.touch == id {
            finishHold(live, at: time)
        }
        fingers[id] = nil
    }

    /// 오토플레이: 가짜 손가락으로 실제 입력과 같은 길을 거쳐 친다.
    private func autoTouch(_ live: LiveNote, now: Double) {
        let note = live.note
        guard live.state == .visible, now >= note.t else { return }
        let point = hitPoint(note)
        let id = AnyHashable("auto-\(note.t)-\(note.x)")
        switch live.kind {
        case .tap:
            if perf { player?.playClick() }
            touchDown(id, at: point, time: note.t)
            if live.nextStair != nil {
                // 탭스테어홀드: 탭을 친 손가락을 떼지 않고 이어지는 계단으로 유지한다.
                fingers[AnyHashable("auto-stair-\(live.lane)")] = fingers[id]
            }
            touchUp(id, time: note.t)
        case .hold:
            // 손가락은 홀드가 끝날 때 finishHold에서 뗀다.
            touchDown(id, at: point, time: note.t)
        case .stair:
            if let parentHold = live.parentHold {
                // 스테어 홀드: 부모 홀드를 잡고 있으면 추가 손가락 없이 처리된다.
                // 홀드가 끝나는 순간의 계단은 홀드가 먼저 정리된 뒤에 오므로, 끝난 홀드도 잡은 것으로 본다.
                if parentHold.state == .held || parentHold.state == .done { hit(live, error: 0, touch: nil) }
                return
            }
            // 첫 칸에서 누르고, 마지막 칸에서 뗀다.
            let stair = AnyHashable("auto-stair-\(live.lane)")
            if fingers[stair] == nil { touchDown(stair, at: point, time: note.t) }
            if live.nextStair == nil {
                if live.state == .visible { hit(live, error: 0, touch: nil) }
                fingers[stair] = nil
            }
        case .swipe:
            let step: CGFloat = note.dir == .left ? -60 : 60
            fingers[id] = Finger(origin: point, at: point)
            touchMove(id, to: CGPoint(x: point.x + step, y: point.y), time: note.t)
            fingers[id] = nil
        case .flow:
            hit(live, error: 0, touch: nil)
        case .flower:
            let interval = note.dur / Double((note.count ?? 1) + 2)
            if now - autoFlowerTap >= interval {
                autoFlowerTap = now
                touchDown(id, at: point, time: now)
                touchUp(id, time: now)
            }
        }
    }

    // MARK: - 도우미

    /// 짙은 물감이 번진 밤 종이 배경
    private static func gradient(size: CGSize, theme: SongTheme, seed: String) -> SKTexture {
        let wash = Watercolor.nightWash(size: size, theme: theme, seed: seed)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            wash.draw(in: CGRect(origin: .zero, size: size))
            Watercolor.drawGrain(in: context.cgContext, rect: CGRect(origin: .zero, size: size), dark: false)
        }
        return SKTexture(image: image)
    }

    /// 배경에 떠다니는 물감 방울
    private static let dropTexture = SKTexture(image: Watercolor.dropImage)

    /// 가운데가 밝고 가장자리로 사라지는 둥근 빛
    private static let glowTexture: SKTexture = {
        let size = CGSize(width: 128, height: 128)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: colors, locations: [0, 1]) else { return }
            let center = CGPoint(x: 64, y: 64)
            context.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                                 endCenter: center, endRadius: 64, options: [])
        }
        return SKTexture(image: image)
    }()

    /// 양 끝이 흐려지는 가로선
    private static let fadedLineTexture: SKTexture = {
        let size = CGSize(width: 256, height: 2)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let clear = UIColor.white.withAlphaComponent(0).cgColor
            let solid = UIColor.white.withAlphaComponent(0.8).cgColor
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: [clear, solid, solid, clear] as CFArray,
                                            locations: [0, 0.2, 0.8, 1]) else { return }
            context.cgContext.drawLinearGradient(gradient, start: .zero,
                                                 end: CGPoint(x: size.width, y: 0), options: [])
        }
        return SKTexture(image: image)
    }()

    /// 곡 색으로 빛나는 노트. 이미지 한 변은 반지름의 3.4배.
    private func noteTexture(filled: Bool) -> SKTexture {
        let side = radius * 3.4
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let cg = context.cgContext
            let circle = CGRect(x: side / 2 - radius, y: side / 2 - radius,
                                width: radius * 2, height: radius * 2)
            cg.setShadow(offset: .zero, blur: radius * 0.9, color: theme.accent.cgColor)
            if filled {
                UIColor.white.setFill()
                cg.fillEllipse(in: circle)
                cg.setShadow(offset: .zero, blur: 0, color: nil)
                theme.accent.setStroke()
                cg.setLineWidth(3)
                cg.strokeEllipse(in: circle.insetBy(dx: radius * 0.34, dy: radius * 0.34))
            } else {
                theme.bottom.setFill()
                cg.fillEllipse(in: circle)
                UIColor.white.setStroke()
                cg.setLineWidth(5)
                cg.strokeEllipse(in: circle.insetBy(dx: 2.5, dy: 2.5))
            }
        }
        return SKTexture(image: image)
    }

    private static func label(_ text: String, size: CGFloat, color: UIColor = .white,
                              font: String = "AppleSDGothicNeo-Medium") -> SKLabelNode {
        let label = SKLabelNode(fontNamed: font)
        label.text = text
        label.fontSize = size
        label.fontColor = color
        label.zPosition = 10
        return label
    }
}
