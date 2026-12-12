import AVFoundation

/// 곡 선택 화면의 미리듣기. 웹(app-audio.js)과 같게:
/// - 미리듣기 시작점부터 30초를 0.5초 페이드 인·아웃으로 반복
/// - 700Hz 위를 깎는 저역 통과 필터(Q 6)로 일부러 먹먹하게 — "아직 플레이 전" 느낌을 주고,
///   실제 플레이할 때 또렷한 소리와 대비되게 한다.
final class PreviewPlayer {
    static let duration = 30.0
    static let fade = 0.5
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
    var volume: Float { didSet { applyGain() } }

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
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            self?.applyGain()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        node.stop()
        engine.stop()
    }

    private func scheduleChunk() {
        let rate = file.processingFormat.sampleRate
        let from = AVAudioFramePosition(start * rate)
        let frames = AVAudioFrameCount(max(1, min(Double(file.length - from), loopLength * rate)))
        chunkLength = Double(frames) / rate
        chunkStart = Date()
        node.scheduleSegment(file, startingFrame: from, frameCount: frames, at: nil) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.timer != nil else { return }
                self.scheduleChunk()
            }
        }
    }

    /// 구간 앞뒤 0.5초 페이드 × 음악 음량
    private func applyGain() {
        let t = Date().timeIntervalSince(chunkStart)
        let fadeIn = min(1, t / PreviewPlayer.fade)
        let fadeOut = min(1, max(0, (chunkLength - t) / PreviewPlayer.fade))
        engine.mainMixerNode.outputVolume = volume * Float(min(fadeIn, fadeOut))
    }
}
