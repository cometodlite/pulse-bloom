import SpriteKit
import UIKit

final class GameViewController: UIViewController {
    private let skView = SKView()
    private var scene: GameScene?
    private let chart: Chart

    private let startsInCalibration: Bool
    private let mode: GameMode
    private let options: PlayOptions

    init(chart: Chart, startsInCalibration: Bool, mode: GameMode, options: PlayOptions = .none) {
        self.chart = chart
        self.options = options
        self.startsInCalibration = startsInCalibration
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    // 플로잉은 가로 화면, 나머지는 세로 화면
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        mode == .flowing ? .landscape : .portrait
    }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        mode == .flowing ? .landscapeRight : .portrait
    }
    // 판정선이 화면 아래쪽이라, 첫 스와이프가 홈 제스처로 새지 않게 한다.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func loadView() {
        skView.isMultipleTouchEnabled = true
        skView.preferredFramesPerSecond = Settings.preferredFramesPerSecond
        view = skView
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scene == nil, view.bounds.width > 0,
              (mode == .flowing) == (view.bounds.width > view.bounds.height) else { return }
        let scene = GameScene(size: view.bounds.size,
                              safeArea: view.safeAreaInsets,
                              chart: chart,
                              mode: mode,
                              startsInCalibration: startsInCalibration,
                              options: options)
        scene.scaleMode = .resizeFill
        scene.onExit = { [weak self] in self?.dismiss(animated: true) }
        skView.presentScene(scene)
        self.scene = scene
    }

    func interrupt() { scene?.interrupt() }

    static func make(song: Song, level: Difficulty, calibrating: Bool, mode: GameMode = .raining,
                     options: PlayOptions = .none) -> GameViewController {
        // 크라우닝은 다듬을 때까지 `-crowning` 실행 인자로만 켠다.
        let mode = ProcessInfo.processInfo.arguments.contains("-crowning") ? .crowning
            : ProcessInfo.processInfo.arguments.contains("-flowing") ? .flowing : mode
        let game = GameViewController(chart: Chart(song: song, level: level),
                                      startsInCalibration: calibrating, mode: calibrating ? .raining : mode,
                                      options: calibrating ? .none : options)
        game.modalPresentationStyle = .fullScreen
        game.modalTransitionStyle = .crossDissolve
        return game
    }
}
