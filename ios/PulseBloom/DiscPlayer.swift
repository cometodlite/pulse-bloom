import AVFoundation
import os

/// 곡 선택 디스크의 미리듣기. 디스크를 돌리는 속도와 방향대로 소리가 움직인다.
/// - 시계 반대 방향(다음 곡 쪽): 빨라진다
/// - 시계 방향(이전 곡 쪽): 거꾸로 재생되며 되감긴다
/// - 곡이 바뀌면 같은 속도로 돌던 채 다음 곡과 겹치며 이어지고, 손을 떼면 제 속도로 돌아온다
/// 평소에는 `PreviewPlayer`처럼 30초를 페이드 인·아웃으로 반복한다. 소리는 거르지 않고 또렷하게 들려준다.
final class DiscPlayer {
    /// 디스크가 1초에 1라디안 돌 때 달라지는 재생 속도
    private static let forwardPull = 0.9
    private static let rewindPull = 1.5
    private static let maxRate = 4.0
    /// 되감으며 들어온 곡은 이만큼 안쪽에서 시작해 앞쪽으로 되감긴다 (초)
    private static let rewindEntry = 6.0
    /// 커버를 탭했을 때, 지금 곡이 빨라지는(되감기는) 소리를 들려주고 나서 곡을 바꾼다 (초)
    private static let tapLead = 0.18

    private let engine = AVAudioEngine()
    private let platter = Platter()
    private let loader = DispatchQueue(label: "disc-preview", qos: .userInitiated)

    private var clips: [URL: Clip] = [:]
    private var loading: Set<URL> = []
    /// 지금 들려야 하는 곡
    private var wanted: URL?

    private var timer: Timer?
    private var lastTick = 0.0
    private var held = false
    /// 지난 틱 뒤로 손가락이 돌린 각도 (시계 방향이 +)
    private var turned = 0.0
    /// 디스크가 스스로 도는 애니메이션 (라디안/초, 끝나는 시각)
    private var glide: (speed: Double, until: Double)?
    private var spin = 0.0

    var volume: Float { didSet { engine.mainMixerNode.outputVolume = volume } }

    init(volume: Float) {
        self.volume = volume
        let format = AVAudioFormat(standardFormatWithSampleRate: Clip.rate, channels: 2)!
        let source = AVAudioSourceNode(format: format) { [platter] _, _, count, output in
            platter.render(Int(count), into: UnsafeMutableAudioBufferListPointer(output))
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
    }

    deinit {
        timer?.invalidate()
        engine.stop()
    }

    // MARK: - 곡

    /// 돌리는 중에 바로 이어지도록 디스크의 곡들을 미리 풀어 둔다.
    func prepare(_ songs: [(url: URL, start: Double)]) {
        for song in songs { load(song.url, start: song.start) }
    }

    func play(_ url: URL, start: Double) {
        guard wanted != url || !engine.isRunning else { return }
        wanted = url
        load(url, start: start)
        if !held, glide != nil, engine.isRunning {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.tapLead) { [weak self] in self?.begin(url) }
        } else {
            begin(url)
        }
    }

    private func load(_ url: URL, start: Double) {
        guard clips[url] == nil, loading.insert(url).inserted else { return }
        loader.async { [weak self] in
            let clip = try? Clip(url: url, start: start)
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(url)
                self.clips[url] = clip
                self.begin(url)
            }
        }
    }

    /// 아직 들려야 하는 곡이고 준비도 끝났으면 튼다.
    private func begin(_ url: URL) {
        guard wanted == url, let clip = clips[url] else { return }
        if !engine.isRunning {
            platter.clear()
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback)
                try engine.start()
            } catch { return }
        }
        platter.put(clip, rewindEntry: Self.rewindEntry)
    }

    /// `fading`이면 짧게 줄어든 뒤 멈춘다. 줄이는 일은 오디오 스레드가 하므로
    /// 다음 화면을 만드느라 메인 스레드가 막혀도 뚝 끊기지 않는다.
    func stop(fading: Bool) {
        wanted = nil
        held = false
        glide = nil
        timer?.invalidate()
        timer = nil
        settleSpeed()
        guard fading, engine.isRunning else {
            engine.stop()
            return platter.clear()
        }
        platter.lift()
        // 줄어드는 동안 자신을 붙잡아 둔다.
        DispatchQueue.main.asyncAfter(deadline: .now() + PreviewPlayer.closeFade + 0.1) { [self] in
            if wanted == nil { engine.stop() }
        }
    }

    // MARK: - 디스크 돌리기

    /// 손가락으로 디스크를 잡고 있는지
    func hold(_ holding: Bool) {
        held = holding
        turned = 0
        if holding {
            glide = nil
            startTimer()
        }
    }

    /// 디스크가 돌았다 (시계 방향이 +). `duration`이 있으면 그 시간 동안 스스로 도는 애니메이션이다.
    func turn(by angle: Double, over duration: Double = 0) {
        guard duration > 0 else { return turned += angle }
        guard abs(angle) > 0.02 else { return }
        glide = (angle / duration, CACurrentMediaTime() + duration)
        startTimer()
    }

    private func startTimer() {
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let elapsed = max(now - lastTick, 0.001)
        lastTick = now
        var speed = turned / elapsed
        turned = 0
        if let glide {
            speed += glide.speed
            if now >= glide.until { self.glide = nil }
        }
        // 손가락 이벤트가 틱마다 고르게 오지 않으므로 조금 평균 낸다.
        spin += (speed - spin) * min(1, elapsed / 0.05)
        guard held || glide != nil || abs(spin) > 0.05 else {
            timer?.invalidate()
            timer = nil
            return settleSpeed()
        }
        let pull = spin < 0 ? Self.forwardPull : Self.rewindPull
        let rate = min(Self.maxRate, max(-Self.maxRate, 1 - spin * pull))
        platter.setSpeed(rate, scratching: true)
    }

    private func settleSpeed() {
        spin = 0
        platter.setSpeed(1, scratching: false)
    }
}

/// 미리듣기 구간을 메모리에 풀어 둔 것 (스테레오 16비트 44.1kHz, 30초에 약 5.3MB).
private final class Clip {
    static let rate = 44_100.0
    let samples: UnsafeMutablePointer<Int16>
    let frames: Int

    init(url: URL, start: Double) throws {
        let file = try AVAudioFile(forReading: url)
        let source = file.processingFormat
        let length = Double(file.length) / source.sampleRate
        let from = min(max(0, start), max(0, length - 1))
        file.framePosition = AVAudioFramePosition(from * source.sampleRate)
        let seconds = min(PreviewPlayer.duration, length - from)
        let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 2, interleaved: true)!
        guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(seconds * source.sampleRate)),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(seconds * Self.rate)),
              let converter = AVAudioConverter(from: source, to: target) else { throw CocoaError(.fileReadUnknown) }
        try file.read(into: input, frameCount: input.frameCapacity)
        var given = false
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            status.pointee = given ? .endOfStream : .haveData
            defer { given = true }
            return given ? nil : input
        }
        if let failure { throw failure }
        guard output.frameLength > 2, let data = output.int16ChannelData else { throw CocoaError(.fileReadUnknown) }
        frames = Int(output.frameLength)
        samples = .allocate(capacity: frames * 2)
        samples.initialize(from: data[0], count: frames * 2)
    }

    deinit { samples.deallocate() }
}

/// 오디오 스레드에서 도는 회전판. 겹쳐 들리는 곡들을 같은 속도로 앞뒤로 읽어 섞는다.
private final class Platter {
    private struct Voice {
        let clip: Clip
        var position: Double
        var gain: Float
        var gainStep: Float
    }

    private struct State {
        var voices: [Voice] = []
        var rate = 1.0
        var targetRate = 1.0
        var scratching = false
        /// 0이면 평소의 긴 페이드, 1이면 돌리는 중이라 구간 끝에서도 거의 줄이지 않는다.
        var scratch: Float = 0
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    func setSpeed(_ rate: Double, scratching: Bool) {
        state.withLockUnchecked {
            $0.targetRate = rate
            $0.scratching = scratching
        }
    }

    /// 새 곡을 올린다. 듣던 곡은 겹치며 줄어든다.
    func put(_ clip: Clip, rewindEntry: Double) {
        state.withLockUnchecked { state in
            if let last = state.voices.last, last.clip === clip, last.gainStep > 0 { return }
            // 들어오는 곡과 나가는 곡의 시간을 맞춰, 겹치는 동안 음량의 합이 넘치지 않게 한다.
            let overlap = state.scratching ? 0.3 : PreviewPlayer.closeFade
            Self.fadeOut(&state, over: overlap)
            // 오래된 소리부터 버려 세 곡까지만 겹친다.
            if state.voices.count > 2 { state.voices.removeFirst(state.voices.count - 2) }
            let inside = state.scratching && state.targetRate < 0
            let position = inside ? min(rewindEntry * Clip.rate, Double(clip.frames) / 2) : 0
            state.voices.append(Voice(clip: clip, position: position, gain: 0,
                                      gainStep: Float(1 / (overlap * Clip.rate))))
        }
    }

    func lift() {
        state.withLockUnchecked { Self.fadeOut(&$0, over: PreviewPlayer.closeFade) }
    }

    func clear() {
        state.withLockUnchecked { $0 = State() }
    }

    private static func fadeOut(_ state: inout State, over seconds: Double) {
        for index in state.voices.indices where state.voices[index].gainStep > 0 {
            state.voices[index].gainStep = -Float(1 / (seconds * Clip.rate))
        }
    }

    func render(_ count: Int, into output: UnsafeMutableAudioBufferListPointer) {
        guard output.count >= 2,
              let left = output[0].mData?.assumingMemoryBound(to: Float.self),
              let right = output[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        left.update(repeating: 0, count: count)
        right.update(repeating: 0, count: count)
        state.withLockUnchecked { state in
            // 진짜 회전판처럼 속도가 조금 늦게 따라온다.
            let inertia = 1 / (0.05 * Clip.rate)
            let scratchStep = Float(1 / (0.3 * Clip.rate))
            let startRate = state.rate
            let startScratch = state.scratch
            for index in state.voices.indices {
                var voice = state.voices[index]
                var rate = startRate
                var scratch = startScratch
                let samples = voice.clip.samples
                let frames = voice.clip.frames
                let length = Double(frames)
                for i in 0..<count {
                    rate += (state.targetRate - rate) * inertia
                    scratch = state.scratching ? min(1, scratch + scratchStep * 6) : max(0, scratch - scratchStep)
                    voice.gain = min(1, max(0, voice.gain + voice.gainStep))
                    let at = min(Int(voice.position), frames - 1)
                    let next = at + 1 < frames ? at + 1 : 0
                    let part = Float(voice.position - Double(at))
                    let slow = Self.edge(voice.position, length, PreviewPlayer.fadeIn, PreviewPlayer.fadeOut)
                    let quick = Self.edge(voice.position, length, 0.03, 0.03)
                    let gain = voice.gain * voice.gain * (3 - 2 * voice.gain)
                        * (slow + (quick - slow) * scratch) / 32768
                    left[i] += (Float(samples[at * 2]) * (1 - part) + Float(samples[next * 2]) * part) * gain
                    right[i] += (Float(samples[at * 2 + 1]) * (1 - part) + Float(samples[next * 2 + 1]) * part) * gain
                    voice.position += rate
                    if voice.position >= length { voice.position -= length }
                    if voice.position < 0 { voice.position += length }
                }
                state.voices[index] = voice
            }
            for _ in 0..<count {
                state.rate += (state.targetRate - state.rate) * inertia
                state.scratch = state.scratching ? min(1, state.scratch + scratchStep * 6)
                    : max(0, state.scratch - scratchStep)
            }
            state.voices.removeAll { $0.gainStep < 0 && $0.gain <= 0 }
        }
    }

    /// 구간 앞뒤에서 부드럽게 줄어드는 정도 (0~1)
    private static func edge(_ position: Double, _ length: Double, _ fadeIn: Double, _ fadeOut: Double) -> Float {
        let x = Float(min(1, max(0, min(position / (fadeIn * Clip.rate), (length - position) / (fadeOut * Clip.rate)))))
        return x * x * (3 - 2 * x)
    }
}
