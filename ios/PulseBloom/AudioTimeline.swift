import Foundation

/// RORRE 채보의 음원 구간 하나. 게임 시각 `t`부터 다음 구간이 올 때까지 적용된다.
///
/// 게임 시각은 채보의 시각이다. 노트의 `t`도, 판정도, 변속(`speeds`)도 모두 이 시각을 쓴다.
/// RORRE는 음원이 게임 시각과 다르게 흘러가므로, 어느 시각에 원본 음원의 어디를 들려줄지를 구간으로 적는다.
///
/// ```
/// {"t": 40, "rate": 0.5, "ramp": 1.5}               // 40초부터 1.5초에 걸쳐 절반 속도로 느려진다
/// {"t": 44, "rate": 1, "from": 60}                  // 44초에 원본 60초 지점으로 건너뛴다 (스킵)
/// {"t": 50, "rate": -1, "from": 70, "ramp": 0.2}    // 50초부터 원본 70초에서 거꾸로 되감는다
/// ```
struct AudioSegment: Decodable {
    /// 이 구간이 시작되는 게임 시각(초)
    let t: Double
    /// 이 시각에 들려줄 원본 음원 위치(초). 없으면 직전 위치에서 이어서 흘러간다.
    /// 지금 위치보다 앞이면 건너뛰기, 뒤면 되돌아가기다.
    let from: Double?
    /// 재생 속도. 1 = 보통, 0.5 = 절반, 2 = 두 배, 음수 = 거꾸로 감기. 속도에 따라 음높이도 변한다.
    let rate: Double
    /// 이전 속도에서 `rate`까지 서서히 바뀌는 시간(초). 없으면 바로 바뀐다. 테이프가 늘어지거나 감기는 느낌.
    let ramp: Double?
    /// 이 지점에서 화면에 띄울 글자. 없으면 자동 (REWIND / SKIP / BACK / SLOW / FAST / NORMAL). 빈 글자면 효과만 낸다.
    let label: String?
}

/// 게임 시각 → 원본 음원 위치. RORRE 음원 렌더링과 화면 효과가 같은 계산을 쓴다.
struct AudioTimeline {
    /// 화면에 알려 줄 지점 (건너뛰기·되감기·속도 변화가 일어나는 순간)
    struct Marker {
        let t: Double
        let text: String
    }

    /// 표를 만드는 간격(초). 화면 효과용이라 1ms면 충분하다.
    static let step = 0.001
    /// 렌더링 방식이 바뀌면 올려서 캐시를 버린다.
    static let version = 1

    let segments: [AudioSegment]
    let markers: [Marker]
    private let positions: [Double]
    private let rates: [Double]

    init?(_ segments: [AudioSegment]?, length: Double) {
        guard let segments, !segments.isEmpty else { return nil }
        let sorted = segments.sorted { $0.t < $1.t }
        self.segments = sorted

        let count = Int((max(length, 0) + 2) / AudioTimeline.step) + 1
        var cursor = Cursor(sorted, step: AudioTimeline.step)
        var positions: [Double] = []
        var rates: [Double] = []
        var markers: [Marker] = []
        positions.reserveCapacity(count)
        rates.reserveCapacity(count)
        for _ in 0..<count {
            if let event = cursor.applyDue() {
                markers.append(Marker(t: event.segment.t, text: AudioTimeline.text(for: event)))
            }
            positions.append(cursor.position)
            rates.append(cursor.rate)
            cursor.advance()
        }
        self.positions = positions
        self.rates = rates
        self.markers = markers
    }

    /// 게임 시각 `t`에 들리는 원본 음원 위치(초). 곡이 시작하기 전(음수)에는 시각을 그대로 돌려준다.
    func position(at t: Double) -> Double {
        guard t > 0 else { return t }
        let x = t / AudioTimeline.step
        let i = Int(x)
        guard i + 1 < positions.count else {
            return positions[positions.count - 1] + (t - Double(positions.count - 1) * AudioTimeline.step) * rates[rates.count - 1]
        }
        let f = x - Double(i)
        return positions[i] + (positions[i + 1] - positions[i]) * f
    }

    /// 게임 시각 `t`의 재생 속도
    func rate(at t: Double) -> Double {
        guard t > 0 else { return 1 }
        return rates[min(Int(t / AudioTimeline.step), rates.count - 1)]
    }

    /// `t`까지 지나온 마지막 지점의 번호 (없으면 -1)
    func markerIndex(at t: Double) -> Int {
        markers.lastIndex { $0.t <= t } ?? -1
    }

    /// 같은 타임라인이면 같은 값. 렌더링한 음원 파일의 캐시 이름에 쓴다.
    func fingerprint(length: Double, sourceSize: Int) -> String {
        var text = "v\(AudioTimeline.version)|\(length)|\(sourceSize)"
        for s in segments {
            text += "|\(s.t),\(s.from.map { "\($0)" } ?? "-"),\(s.rate),\(s.ramp ?? 0)"
        }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16)
    }

    /// `step`초 간격으로 표를 만든 뒤 같은 계산을 쓰는 커서. 렌더링은 샘플 간격(1/샘플레이트)을 넣는다.
    func makeCursor(step: Double) -> Cursor { Cursor(segments, step: step) }

    private static func text(for event: Cursor.Event) -> String {
        let s = event.segment
        if let label = s.label { return label }
        if s.rate < -0.01 { return "◀◀ REWIND" }
        if let from = s.from {
            let jump = from - event.positionBefore
            if jump > 0.25 { return "SKIP ▶▶" }
            if jump < -0.25 { return "◀ BACK" }
        }
        if s.rate < 0.95 { return "SLOW ▼" }
        if s.rate > 1.05 { return "FAST ▲" }
        return "▶ NORMAL"
    }

    /// 게임 시각을 조금씩 흘려 보내며 음원 위치를 적분한다. 표와 렌더링이 같은 계산을 쓰도록 한 곳에 둔다.
    /// 시각은 더해 가지 않고 간격 수에서 계산해, 오래 돌려도 구간 시작이 샘플 하나도 밀리지 않는다.
    struct Cursor {
        struct Event {
            let segment: AudioSegment
            let positionBefore: Double
            let rateBefore: Double
        }

        private let segments: [AudioSegment]
        private let step: Double
        private var steps = 0
        private var next = 0
        private var rampFrom = 1.0
        private var rampTo = 1.0
        private var rampStart = 0.0
        private var rampLength = 0.0
        private var jumped = false
        private(set) var position = 0.0

        init(_ segments: [AudioSegment], step: Double) {
            self.segments = segments
            self.step = step
        }

        var time: Double { Double(steps) * step }
        var rate: Double { rate(at: time) }

        func rate(at t: Double) -> Double {
            guard rampLength > 0, t < rampStart + rampLength else { return rampTo }
            let x = max(0, (t - rampStart) / rampLength)
            return rampFrom + (rampTo - rampFrom) * (x * x * (3 - 2 * x))
        }

        /// 지금 시각이 된 구간을 적용한다. 적용한 구간이 있으면 알려 준다.
        mutating func applyDue() -> Event? {
            var last: Event?
            while next < segments.count, segments[next].t <= time + 1e-9 {
                let s = segments[next]
                next += 1
                last = Event(segment: s, positionBefore: position, rateBefore: rate)
                rampFrom = rate
                rampTo = s.rate
                rampStart = time
                rampLength = max(s.ramp ?? 0, 0)
                if let from = s.from {
                    position = from
                    jumped = true
                }
            }
            return last
        }

        mutating func advance() {
            position += rate(at: time + step / 2) * step
            steps += 1
        }

        /// 방금 건너뛰거나 되돌아갔는지. 한 번 읽으면 지워진다.
        mutating func takeJump() -> Bool {
            defer { jumped = false }
            return jumped
        }
    }
}
