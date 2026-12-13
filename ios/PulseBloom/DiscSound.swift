import AVFoundation
import os

/// 게임에 들어갈 때, 결과 화면, 일시정지에서 손으로 디스크를 돌리는 소리.
/// 붓이 젖은 종이를 쓸고 가는 소리가 돌리는 속도를 따라오고, 돌린 만큼 물방울이 한 음씩 떨어진다.
/// (곡 선택 디스크는 음악 자체가 빨라지고 되감기는 `DiscPlayer`를 쓴다.)
final class DiscSound {
    static let shared = DiscSound()

    enum Turn {
        /// 앞으로 나아가는 돌리기: 음이 올라간다.
        case rising
        /// 되돌리거나 나가는 돌리기: 음이 내려온다.
        case falling
    }

    /// 어느 곡 위에서도 튀지 않게 5음 음계로만 떨어뜨린다 (Hz).
    private static let scale: [Double] = [392.0, 440.0, 523.25, 587.33, 659.26, 783.99, 880.0, 1046.5]
    /// 끝까지 돌리는 동안 떨어지는 물방울 수
    private static let steps = 5

    private let engine = AVAudioEngine()
    private let brush = Brush()
    private let queue = DispatchQueue(label: "disc-sound", qos: .userInitiated)
    /// 아래 둘은 `queue`에서만 쓴다.
    private var connected = false
    private var session = 0
    private var step = 0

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
            brush.clear()
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? engine.start()
        }
    }

    /// 더 돌릴 일이 없다. 남은 울림이 사라진 뒤에 끈다.
    func release() {
        queue.async { [self] in
            let last = session
            queue.asyncAfter(deadline: .now() + 3) { [self] in
                if session == last { engine.stop() }
            }
        }
    }

    private func connect() {
        connected = true
        let format = AVAudioFormat(standardFormatWithSampleRate: Brush.rate, channels: 2)!
        let source = AVAudioSourceNode(format: format) { [brush] _, _, count, output in
            brush.render(Int(count), into: UnsafeMutableAudioBufferListPointer(output))
            return noErr
        }
        let room = AVAudioUnitReverb()
        room.loadFactoryPreset(.mediumHall)
        room.wetDryMix = 24
        engine.attach(source)
        engine.attach(room)
        engine.connect(source, to: room, format: format)
        engine.connect(room, to: engine.mainMixerNode, format: format)
    }

    // MARK: - 돌리기

    /// 손가락이 디스크를 잡았다.
    func grab() {
        step = 0
        prepare()
    }

    /// 디스크가 `angle`라디안 돌아 전체의 `amount`(0~1)에 왔다.
    func turn(by angle: CGFloat, amount: CGFloat, _ turn: Turn) {
        brush.sweep(abs(Double(angle)), over: 0.06)
        let reached = min(Int(amount * CGFloat(Self.steps + 1)), Self.steps)
        if reached > step {
            let note = turn == .rising ? reached - 1 : Self.scale.count - 1 - reached
            brush.drop(Self.scale[note], gain: 0.10 + 0.012 * Double(reached))
        }
        step = reached
    }

    /// 끝까지 돌렸다. 디스크가 혼자 더 도는 동안 붓 소리가 잦아들고, 물방울 셋이 잇달아 떨어진다.
    func finish(_ turn: Turn) {
        step = 0
        brush.sweep(1.7, over: 0.34)
        let notes = turn == .rising ? [5, 6, 7] : [2, 1, 0]
        for (index, note) in notes.enumerated() {
            brush.drop(Self.scale[note], gain: 0.15, after: Double(index) * 0.085)
        }
        // 마지막 음 아래에 낮은 울림을 깔아 내려앉는 느낌을 준다.
        brush.drop(Self.scale[turn == .rising ? 2 : 0] / 2, gain: 0.13, after: 0.17, decay: 0.7)
    }

    /// 디스크를 들어 올려 빼낸다: 종이가 스치며 멀어진다.
    func slideOut() {
        step = 0
        brush.sweep(1.6, over: 0.26)
        brush.drop(Self.scale[4], gain: 0.10, after: 0.05)
        brush.drop(Self.scale[1], gain: 0.10, after: 0.16, decay: 0.45)
    }
}

/// 오디오 스레드에서 붓 소리와 물방울을 만든다.
private final class Brush {
    static let rate = 44_100.0

    private struct Drop {
        let frequency: Double
        let gain: Double
        let decay: Double
        let pan: Double
        /// 떨어진 뒤 흐른 시간 (초). 음수면 아직 기다린다.
        var time: Double
        var phase = 0.0
    }

    /// 조금씩 새어 나가는 물통. 남은 각도를 새는 시간으로 나누면 지금 속도가 된다.
    private struct Sweep {
        var angle: Double
        let drain: Double
    }

    private struct State {
        var hand = 0.0
        var sweeps: [Sweep] = []
        var drops: [Drop] = []
        var seed: UInt32 = 0x9e37_79b9
        var low = (0.0, 0.0)
        var body = (0.0, 0.0)
        /// 종이 결에 걸리는 느낌을 내는 느린 흔들림
        var grain = 0.0
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// `angle`라디안을 쓸었다. `over`초에 걸쳐 잦아든다.
    func sweep(_ angle: Double, over seconds: Double) {
        state.withLockUnchecked {
            if seconds <= 0.06 {
                $0.hand += angle
            } else {
                $0.sweeps = [Sweep(angle: angle, drain: seconds)]
            }
        }
    }

    func drop(_ frequency: Double, gain: Double, after delay: Double = 0, decay: Double = 0.26) {
        state.withLockUnchecked {
            if $0.drops.count >= 12 { $0.drops.removeFirst() }
            $0.drops.append(Drop(frequency: frequency, gain: gain, decay: decay,
                                 pan: Double.random(in: 0.35...0.65), time: -delay))
        }
    }

    func clear() { state.withLockUnchecked { $0 = State() } }

    func render(_ count: Int, into output: UnsafeMutableAudioBufferListPointer) {
        guard output.count >= 2,
              let left = output[0].mData?.assumingMemoryBound(to: Float.self),
              let right = output[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        left.update(repeating: 0, count: count)
        right.update(repeating: 0, count: count)
        state.withLockUnchecked { state in
            func noise() -> Double {
                state.seed ^= state.seed << 13
                state.seed ^= state.seed >> 17
                state.seed ^= state.seed << 5
                return Double(state.seed) / Double(UInt32.max) * 2 - 1
            }
            let step = 1 / Self.rate
            for i in 0..<count {
                var speed = state.hand / 0.06
                state.hand -= state.hand * step / 0.06
                for index in state.sweeps.indices {
                    speed += state.sweeps[index].angle / state.sweeps[index].drain
                    state.sweeps[index].angle -= state.sweeps[index].angle * step / state.sweeps[index].drain
                }
                // 초당 약 한 바퀴를 가장 센 붓질로 본다.
                let push = min(speed / 7, 1)
                if push > 0.0005 {
                    state.grain += (noise() - state.grain) * 0.0035
                    // 빠를수록 밝게 쓸린다.
                    let open = 0.05 + 0.24 * push
                    let level = 0.9 * push.squareRoot() * push.squareRoot().squareRoot()
                        * max(0.25, 1 + state.grain * 9)
                    state.low.0 += (noise() - state.low.0) * open
                    state.low.1 += (noise() - state.low.1) * open
                    state.body.0 += (state.low.0 - state.body.0) * 0.045
                    state.body.1 += (state.low.1 - state.body.1) * 0.045
                    left[i] += Float((state.low.0 - state.body.0) * level)
                    right[i] += Float((state.low.1 - state.body.1) * level)
                }
                for index in state.drops.indices {
                    let t = state.drops[index].time
                    state.drops[index].time += step
                    guard t >= 0 else { continue }
                    let drop = state.drops[index]
                    // 물방울처럼 살짝 아래에서 제 음으로 올라온다.
                    state.drops[index].phase += drop.frequency * (1 - 0.2 * exp(-t / 0.016)) * step
                    let angle = drop.phase * 2 * .pi
                    let shape = (1 - exp(-t / 0.003)) * drop.gain
                    let value = shape * (sin(angle) * exp(-t / drop.decay)
                        + 0.22 * sin(angle * 2) * exp(-t / (drop.decay * 0.35)))
                    left[i] += Float(value * (1 - drop.pan) * 2)
                    right[i] += Float(value * drop.pan * 2)
                }
            }
            state.sweeps.removeAll { $0.angle < 0.0005 }
            state.drops.removeAll { $0.time > $0.decay * 8 }
        }
    }
}
