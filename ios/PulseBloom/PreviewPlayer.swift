import AVFoundation

/// 메인 화면(상자) 음악. 곡 선택의 미리듣기는 `DiscPlayer`가 맡는다:
/// - 시작점부터 정한 길이를 페이드 인·아웃으로 반복
/// - 곡을 바꾸거나 나갈 때도 뚝 끊지 않고 `stop(fading:)`으로 서서히 줄인다 (다음 곡과 겹치며 바뀐다)
/// - 700Hz 위를 깎는 저역 통과 필터(Q 6)로 일부러 먹먹하게 — "아직 플레이 전" 느낌을 주고,
///   실제 플레이할 때 또렷한 소리와 대비되게 한다.
final class PreviewPlayer {
    static let duration = 30.0
    static let fadeIn = 1.0
    static let fadeOut = 1.5
    /// 곡을 바꾸거나 화면을 떠날 때 줄어드는 시간
    static let closeFade = 0.5
    static let cutoff: Float = 700
    /// Q 6을 EQ 대역폭(옥타브)으로 바꾼 값: 2/ln2 · asinh(1/(2Q))
    static let bandwidth: Float = 0.24

    let url: URL
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let filter = AVAudioUnitEQ(numberOfBands: 1)
    private let file: AVAudioFile
    private let start: Double
    /// 한 번에 트는 길이. 미리듣기는 30초, 메인 화면 음악은 곡 전체.
    private let loopLength: Double
    private var timer: Timer?
    private var chunkStart = Date()
    private var chunkLength = PreviewPlayer.duration
    var volume: Float { didSet { if timer != nil { applyGain() } } }

    init(url: URL, start: Double, volume: Float, length loop: Double? = nil) throws {
        self.url = url
        self.volume = volume
        file = try AVAudioFile(forReading: url)
        let length = Double(file.length) / file.processingFormat.sampleRate
        self.start = min(max(0, start), max(0, length - 1))
        loopLength = loop ?? PreviewPlayer.duration

        let band = filter.bands[0]
        band.filterType = .resonantLowPass
        band.frequency = PreviewPlayer.cutoff
        band.bandwidth = PreviewPlayer.bandwidth
        band.bypass = false
        filter.globalGain = 0

        engine.attach(node)
        engine.attach(filter)
        engine.connect(node, to: filter, format: file.processingFormat)
        engine.connect(filter, to: engine.mainMixerNode, format: file.processingFormat)
        engine.mainMixerNode.outputVolume = 0
    }

    var isPlaying: Bool { node.isPlaying }

    func play() throws {
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try engine.start()
        scheduleChunk()
        node.play()
        startTimer { [weak self] in self?.applyGain() }
    }

    /// `fading`이면 짧게 줄어든 뒤 멈춘다. 그동안은 아래 작업이 자신을 붙잡고 있으므로 바로 놓아도 된다.
    /// 다음 화면을 만드는 동안 메인 스레드가 막혀도 소리가 뚝 끊기지 않게 따로 돌린다.
    func stop(fading: Bool = false) {
        timer?.invalidate()
        timer = nil
        guard fading, node.isPlaying else { return finish() }
        let from = engine.mainMixerNode.outputVolume
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            let began = Date()
            while true {
                let left = 1 - Date().timeIntervalSince(began) / PreviewPlayer.closeFade
                guard left > 0 else { break }
                engine.mainMixerNode.outputVolume = from * Float(PreviewPlayer.ease(left))
                Thread.sleep(forTimeInterval: 1 / 60)
            }
            finish()
        }
    }

    private func finish() {
        node.stop()
        engine.stop()
    }

    /// 디스크를 넘기는 중(스크롤 추적 중)에도 페이드가 멈추지 않게 .common 모드로 돌린다.
    private func startTimer(_ tick: @escaping () -> Void) {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { _ in tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func scheduleChunk() {
        let rate = file.processingFormat.sampleRate
        let from = AVAudioFramePosition(start * rate)
        let frames = AVAudioFrameCount(max(1, min(Double(file.length - from), loopLength * rate)))
        chunkLength = Double(frames) / rate
        chunkStart = Date()
        node.scheduleSegment(file, startingFrame: from, frameCount: frames, at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.timer != nil else { return }
                self.scheduleChunk()
            }
        }
    }

    /// 구간 앞뒤 페이드 × 음악 음량
    private func applyGain() {
        let t = Date().timeIntervalSince(chunkStart)
        let gain = min(PreviewPlayer.ease(t / PreviewPlayer.fadeIn),
                       PreviewPlayer.ease((chunkLength - t) / PreviewPlayer.fadeOut))
        engine.mainMixerNode.outputVolume = volume * Float(gain)
    }

    /// 0~1로 자른 뒤 양 끝을 부드럽게
    private static func ease(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        return x * x * (3 - 2 * x)
    }
}
