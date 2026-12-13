import AVFoundation
import os
import QuartzCore

/// 게임에 들어갈 때, 결과 화면, 일시정지에서 손으로 디스크를 돌리는 소리.
/// 돌린 만큼 부드러운 펠트 피아노가 한 음씩 화음을 펼치고, 빨리 돌릴수록 또렷하게 친다.
/// (곡 선택 디스크는 음악 자체가 빨라지고 되감기는 `DiscPlayer`를 쓴다.)
final class DiscSound {
    static let shared = DiscSound()

    enum Turn {
        /// 앞으로 나아가는 돌리기: 음이 올라간다.
        case rising
        /// 되돌리거나 나가는 돌리기: 음이 내려온다.
        case falling

        /// 끝까지 돌리는 동안 펼쳐지는 음 (MIDI). 올라갈 때는 Fmaj9, 내려올 때는 Dm11로 내려앉는다.
        fileprivate var steps: [Int] {
            switch self {
            case .rising: [53, 60, 64, 67, 69]
            case .falling: [79, 76, 72, 69, 67]
            }
        }
    }

    private let engine = AVAudioEngine()
    private let piano = Piano()
    private let queue = DispatchQueue(label: "disc-sound", qos: .userInitiated)
    /// 아래 둘은 `queue`에서만 쓴다.
    private var connected = false
    private var session = 0
    /// 아래 셋은 메인 스레드에서만 쓴다.
    private var step = 0
    private var lastTurn = 0.0
    /// 손이 돌리는 빠르기 (초당 라디안)
    private var speed = 0.0

    private init() {}

    /// 곧 돌릴 수 있으니 미리 켜 둔다. 메인 스레드를 막지 않는다.
    func prepare() {
        let volume = Settings.effectVolume
        queue.async { [self] in
            session += 1
            guard volume > 0 else { return engine.stop() }
            if !connected { connect() }
            engine.mainMixerNode.outputVolume = volume
            guard !engine.isRunning else { return }
            piano.clear()
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? engine.start()
        }
    }

    /// 더 돌릴 일이 없다. 남은 울림이 사라진 뒤에 끈다.
    func release() {
        queue.async { [self] in
            let last = session
            queue.asyncAfter(deadline: .now() + 4) { [self] in
                if session == last { engine.stop() }
            }
        }
    }

    private func connect() {
        connected = true
        piano.load()
        let format = AVAudioFormat(standardFormatWithSampleRate: Piano.rate, channels: 2)!
        let source = AVAudioSourceNode(format: format) { [piano] _, _, count, output in
            piano.render(Int(count), into: UnsafeMutableAudioBufferListPointer(output))
            return noErr
        }
        let room = AVAudioUnitReverb()
        room.loadFactoryPreset(.mediumHall)
        room.wetDryMix = 20
        engine.attach(source)
        engine.attach(room)
        engine.connect(source, to: room, format: format)
        engine.connect(room, to: engine.mainMixerNode, format: format)
    }

    // MARK: - 돌리기

    /// 손가락이 디스크를 잡았다.
    func grab() {
        step = 0
        speed = 0
        lastTurn = CACurrentMediaTime()
        prepare()
    }

    /// 디스크가 `angle`라디안 돌아 전체의 `amount`(0~1)에 왔다.
    func turn(by angle: CGFloat, amount: CGFloat, _ turn: Turn) {
        let now = CACurrentMediaTime()
        speed += (abs(Double(angle)) / max(now - lastTurn, 0.004) - speed) * 0.35
        lastTurn = now
        let notes = turn.steps
        let reached = min(Int(amount * CGFloat(notes.count + 1)), notes.count)
        if reached > step {
            piano.play(notes[reached - 1], touch: 0.38 + 0.4 * min(speed / 6, 1))
        }
        step = reached
    }

    /// 끝까지 돌렸다. 낮은 음이 깔리고 그 위로 남은 화음이 천천히 펼쳐진다.
    func finish(_ turn: Turn) {
        step = 0
        switch turn {
        case .rising: roll([41, 48, 72, 76, 79], touch: 0.62)
        case .falling: roll([65, 60, 57, 50], touch: 0.56)
        }
    }

    /// 디스크를 들어 올려 빼낸다: 조용히 내려앉는다.
    func slideOut() {
        step = 0
        roll([64, 57, 50], touch: 0.48)
    }

    // MARK: - 인트로

    /// 인트로 디스크가 도는 동안 펼쳐지는 음의 수
    static let introSteps = Turn.rising.steps.count
    /// 바로 이어지는 메인 화면 음악이 F♯ 장조라서 반음 올려 친다.
    private static let introShift = 1

    /// 물감 방울이 종이에 닿는다.
    func introDrop() {
        piano.play(41, touch: 0.5, shift: Self.introShift)
    }

    /// 디스크가 돌며 `index`번째 음에 왔다.
    func introStep(_ index: Int) {
        piano.play(Turn.rising.steps[index], touch: 0.4 + 0.04 * Double(index), shift: Self.introShift)
    }

    /// 글자가 써지며 화음이 펼쳐진다.
    func introChord() {
        roll([41, 48, 72, 76, 79], touch: 0.58, shift: Self.introShift)
    }

    /// 손으로 펼쳐 치듯 간격과 세기를 조금씩 달리한다.
    private func roll(_ notes: [Int], touch: Double, shift: Int = 0) {
        var delay = 0.0
        for note in notes {
            piano.play(note, touch: touch * Double.random(in: 0.92...1.05), after: delay, shift: shift)
            delay += Double.random(in: 0.070...0.095)
        }
    }
}

/// 미리 만들어 둔 피아노 음(`scripts/disc-piano.py`)을 오디오 스레드에서 섞는다.
private final class Piano {
    static let rate = 44_100.0
    /// `scripts/disc-piano.py`의 NOTES, SLOT과 같아야 한다.
    private static let notes = [41, 48, 50, 53, 57, 60, 64, 65, 67, 69, 72, 76, 79]
    private static let slot = Int(3.0 * rate)

    private struct Voice {
        let start: Int
        let gain: Float
        /// 여리게 칠수록 어둡다 (한 번 거르는 저역 통과의 계수).
        let open: Float
        /// 표본을 읽는 빠르기. 반음 올리면 조금 빨라진다.
        let rate: Double
        /// 친 뒤 흐른 표본 수. 음수면 아직 기다린다.
        var time: Int
        var left: Float = 0
        var right: Float = 0
    }

    private struct State {
        var sheet: AVAudioPCMBuffer?
        var voices: [Voice] = []
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    func load() {
        guard let url = Bundle.main.url(forResource: "disc-piano", withExtension: "flac"),
              let file = try? AVAudioFile(forReading: url),
              let sheet = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: sheet)) != nil,
              sheet.format.channelCount == 2, Int(sheet.frameLength) >= Self.notes.count * Self.slot
        else { return assertionFailure("disc-piano.flac") }
        state.withLockUnchecked { $0.sheet = sheet }
    }

    /// `touch`(0~1)는 건반을 누르는 세기, `shift`는 올려 칠 반음 수.
    func play(_ note: Int, touch: Double, after delay: Double = 0, shift: Int = 0) {
        guard let index = Self.notes.firstIndex(of: note) else { return assertionFailure("\(note)") }
        let open = 1 - exp(-2 * Double.pi * (900 + 6500 * touch * touch) / Self.rate)
        state.withLockUnchecked {
            if $0.voices.count >= 16 { $0.voices.removeFirst() }
            $0.voices.append(Voice(start: index * Self.slot, gain: Float(0.75 * touch), open: Float(open),
                                   rate: pow(2, Double(shift) / 12),
                                   time: -Int(delay * Self.rate)))
        }
    }

    func clear() { state.withLockUnchecked { $0.voices.removeAll() } }

    func render(_ count: Int, into output: UnsafeMutableAudioBufferListPointer) {
        guard output.count >= 2,
              let left = output[0].mData?.assumingMemoryBound(to: Float.self),
              let right = output[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        left.update(repeating: 0, count: count)
        right.update(repeating: 0, count: count)
        state.withLockUnchecked { state in
            guard let sheet = state.sheet?.floatChannelData else { return }
            for index in state.voices.indices {
                var voice = state.voices[index]
                for i in 0..<count {
                    defer { voice.time += 1 }
                    guard voice.time >= 0 else { continue }
                    let place = Double(voice.time) * voice.rate
                    let whole = Int(place)
                    guard whole + 1 < Self.slot else { continue }
                    let at = voice.start + whole, part = Float(place - Double(whole))
                    voice.left += (sheet[0][at] + (sheet[0][at + 1] - sheet[0][at]) * part - voice.left) * voice.open
                    voice.right += (sheet[1][at] + (sheet[1][at + 1] - sheet[1][at]) * part - voice.right) * voice.open
                    left[i] += voice.left * voice.gain
                    right[i] += voice.right * voice.gain
                }
                state.voices[index] = voice
            }
            state.voices.removeAll { $0.time >= Self.slot }
        }
    }
}
