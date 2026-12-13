import AVFoundation
import QuartzCore

/// 음악 재생과 게임의 기준 시계.
/// 곡의 시작 시각을 오디오 하드웨어 시간(host time)으로 예약하므로,
/// 프레임이 밀려도 노트와 음악이 어긋나지 않는다.
final class SongPlayer {
    private let engine = AVAudioEngine()
    private let music = AVAudioPlayerNode()
    private let effects = AVAudioPlayerNode()
    private let file: AVAudioFile
    private let click: AVAudioPCMBuffer
    /// 실제로 재생하는 파일. RORRE는 변조를 입힌 파일이라 파일 시간이 곧 게임 시간이다.
    var audioURL: URL { file.url }
    /// 곡의 0초에 해당하는 시각 (CACurrentMediaTime 기준)
    private var startTime: CFTimeInterval = 0
    private var latency: CFTimeInterval = 0

    /// 플레이어가 보정한 입력 오프셋(초). 양수면 늦게 누르는 만큼 판정을 뒤로 민다.
    var inputOffset: Double = 0

    init(resource: String, timeline: AudioTimeline? = nil, duration: Double = 0, cacheName: String = "") throws {
        guard let sourceURL = Bundle.main.url(forResource: resource, withExtension: "mp3") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let url: URL
        if let timeline {
            url = try RorreAudio.renderedFile(source: sourceURL, timeline: timeline,
                                              length: max(duration, 1),
                                              name: cacheName.isEmpty ? resource : cacheName)
        } else {
            url = sourceURL
        }
        file = try AVAudioFile(forReading: url)

        let session = AVAudioSession.sharedInstance()
        // .playback: 무음 스위치가 켜져 있어도 소리가 난다.
        try session.setCategory(.playback)
        try session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)

        click = SongPlayer.makeBuffer(duration: 0.12) { SongPlayer.tone(at: $0, frequency: 800) }
        engine.attach(music)
        engine.attach(effects)
        engine.connect(music, to: engine.mainMixerNode, format: file.processingFormat)
        engine.connect(effects, to: engine.mainMixerNode, format: click.format)
    }

    /// `position`초 지점부터 재생한다. 음수면 그만큼 기다렸다가 처음부터 시작한다.
    func play(from position: Double) throws {
        try restartEngine()
        music.volume = Settings.musicVolume
        effects.volume = Settings.effectVolume
        let delay = 0.1
        let now = CACurrentMediaTime()
        startTime = now + delay - position

        let rate = file.processingFormat.sampleRate
        let frame = AVAudioFramePosition(max(0, position) * rate)
        if frame < file.length {
            music.scheduleSegment(file, startingFrame: frame,
                                  frameCount: AVAudioFrameCount(file.length - frame), at: nil)
            music.play(at: SongPlayer.audioTime(now + delay + max(0, -position)))
        }
        effects.play()
    }

    /// 일정한 간격의 '딱' 소리를 재생하고, 첫 소리가 귀에 들리는 시각을 돌려준다.
    func playMetronome(beats: Int, countIn: Int, interval: Double) throws -> CFTimeInterval {
        try restartEngine()
        let buffer = SongPlayer.makeBuffer(duration: Double(beats) * interval) { t in
            let index = Int(t / interval)
            let sinceBeat = t - Double(index) * interval
            // 카운트인은 낮은 음, 측정 구간은 높은 음
            return SongPlayer.tone(at: sinceBeat, frequency: index < countIn ? 520 : 880)
        }
        // 보정용 메트로놈은 효과음 설정과 상관없이 들려야 한다.
        effects.volume = 0.7
        let first = CACurrentMediaTime() + 0.8
        effects.scheduleBuffer(buffer, at: nil)
        effects.play(at: SongPlayer.audioTime(first))
        return first + latency
    }

    func stop() {
        music.stop()
        effects.stop()
        engine.stop()
    }

    /// 지금(또는 주어진 시각에) 귀에 들리는 곡 위치(초). 입력 오프셋은 빼지 않은 값.
    func position(at hostSeconds: CFTimeInterval = CACurrentMediaTime()) -> Double {
        hostSeconds - startTime - latency
    }

    /// 노트 이동과 판정에 쓰는 시간. UITouch.timestamp를 그대로 넣을 수 있다.
    func songTime(at hostSeconds: CFTimeInterval = CACurrentMediaTime()) -> Double {
        position(at: hostSeconds) - inputOffset
    }

    func playClick() {
        guard Settings.hitSound, Settings.effectVolume > 0 else { return }
        effects.scheduleBuffer(click, at: nil, options: .interrupts)
    }

    private func restartEngine() throws {
        stop()
        let session = AVAudioSession.sharedInstance()
        try session.setActive(true)
        try engine.start()
        latency = session.outputLatency
    }

    private static func audioTime(_ hostSeconds: CFTimeInterval) -> AVAudioTime {
        AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: hostSeconds))
    }

    /// 빠르게 감쇠하는 삼각파
    private static func tone(at t: Double, frequency: Double) -> Double {
        guard t < 0.12 else { return 0 }
        let phase = (t * frequency).truncatingRemainder(dividingBy: 1)
        return (4 * abs(phase - 0.5) - 1) * 0.18 * exp(-t * 45)
    }

    private static func makeBuffer(duration: Double, sample: (Double) -> Double) -> AVAudioPCMBuffer {
        let rate = 44_100.0
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let frames = AVAudioFrameCount(rate * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for i in 0..<Int(frames) {
            samples[i] = Float(sample(Double(i) / rate))
        }
        return buffer
    }
}
