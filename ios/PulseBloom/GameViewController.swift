import SpriteKit
import UIKit

final class GameViewController: UIViewController {
    private let skView = SKView()
    private var scene: GameScene?
    private let chart: Chart

    private let startsInCalibration: Bool

    init(chart: Chart, startsInCalibration: Bool) {
        self.chart = chart
        self.startsInCalibration = startsInCalibration
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    // 판정선이 화면 아래쪽이라, 첫 스와이프가 홈 제스처로 새지 않게 한다.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func loadView() {
        skView.isMultipleTouchEnabled = true
        skView.preferredFramesPerSecond = Settings.preferredFramesPerSecond
        view = skView
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scene == nil, view.bounds.width > 0 else { return }
        let scene = GameScene(size: view.bounds.size,
                              safeTop: view.safeAreaInsets.top,
                              chart: chart,
                              startsInCalibration: startsInCalibration)
        scene.scaleMode = .resizeFill
        scene.onExit = { [weak self] in self?.dismiss(animated: true) }
        skView.presentScene(scene)
        self.scene = scene
    }

    func interrupt() { scene?.interrupt() }

    static func make(song: Song, level: Difficulty, calibrating: Bool) -> GameViewController {
        let game = GameViewController(chart: Chart(song: song, level: level), startsInCalibration: calibrating)
        game.modalPresentationStyle = .fullScreen
        game.modalTransitionStyle = .crossDissolve
        return game
    }
}
