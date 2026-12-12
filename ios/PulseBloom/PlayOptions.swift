import Foundation

/// 채보 모드: 메인 모드(레이닝·플로잉) 위에 덧씌우는 변형. 여러 개를 함께 켤 수 있다.
/// 페이드인과 페이드아웃은 같이 켜면 노트가 아예 안 보여서 하나만 고른다.
enum Modifier: String, CaseIterable {
    /// 좌우 반전
    case mirror
    /// 노트가 화면 중반쯤에서 나타난다
    case fadeIn
    /// 노트가 화면 중반쯤에서 사라진다
    case fadeOut
    /// 노트 위치가 매번 무작위로 섞이고, 선이 계속 움직인다
    case mix
    /// 퍼펙트가 아닌 판정이 하나라도 나오면 바로 끝난다. 판정선은 숨기고 원만 보여 준다.
    case ap

    var title: String {
        switch self {
        case .mirror: "미러"
        case .fadeIn: "페이드인"
        case .fadeOut: "페이드아웃"
        case .mix: "믹스"
        case .ap: "AP"
        }
    }

    /// 게임 화면 구석에 붙는 짧은 이름
    var tag: String {
        switch self {
        case .mirror: "MIRROR"
        case .fadeIn: "FADE IN"
        case .fadeOut: "FADE OUT"
        case .mix: "MIX"
        case .ap: "AP"
        }
    }
}

/// 한 판을 어떻게 할지: 마스터 기록 도전 여부와 켠 채보 모드들
struct PlayOptions {
    /// 마스터 기록 도전: 판정이 더 까다롭고, 점수가 10000.00 만점이다. TORMENT·SPECIAL에서만.
    var master = false
    var modifiers: Set<Modifier> = []

    static let none = PlayOptions()

    func has(_ modifier: Modifier) -> Bool { modifiers.contains(modifier) }

    /// "MASTER · MIRROR · AP" — 켠 게 없으면 빈 문자열
    var tag: String {
        ((master ? ["MASTER"] : []) + Modifier.allCases.filter(has).map(\.tag)).joined(separator: " · ")
    }

    static func canMaster(_ level: Difficulty) -> Bool {
        level.difficulty == "torment" || level.difficulty == "special"
    }

    /// 마스터 기록은 일반 기록과 따로 둔다. 채보 모드는 쉬워지는 게 아니라서 같은 기록을 쓴다.
    func recordKey(mode: GameMode, difficulty: String) -> String {
        master ? mode.recordKey("master:\(difficulty)") : mode.recordKey(difficulty)
    }

    /// 미러·믹스를 노트 좌표에 반영한다. 판정 타이밍은 건드리지 않는다.
    func arrange(_ notes: [Note], bpm: Double, seed: UInt64 = .random(in: 0...UInt64.max)) -> [Note] {
        var notes = notes
        if has(.mirror) {
            notes = notes.map { $0.moved(to: 1 - $0.x, flipped: true) }
        }
        if has(.mix) {
            notes = PlayOptions.mix(notes, beat: 60 / max(bpm, 30), seed: seed)
        }
        return notes
    }

    /// 믹스: 4박 단위로 좌우를 무작위로 뒤집고, 전체가 천천히 좌우로 흔들리며(선이 움직인다),
    /// 같은 시각의 노트 묶음마다 조금씩 어긋난다. 투클릭·계단·스테어 홀드의 모양은 그대로 둔다.
    private static func mix(_ notes: [Note], beat: Double, seed: UInt64) -> [Note] {
        var random = SplitMix(seed: seed)
        let holds = notes.filter { $0.type == .hold }
        // 홀드가 걸쳐 있는 지점에서는 뒤집지 않는다 (스테어 홀드의 계단이 홀드와 떨어지지 않게).
        func spansHold(_ time: Double) -> Bool {
            holds.contains { $0.t - 0.05 < time && time < $0.t + $0.dur + 0.1 }
        }
        let segment = beat * 4
        var flips: [Bool] = []
        var flipped = random.next() < 0.5
        let end = notes.last?.t ?? 0
        var index = 0
        while Double(index) * segment <= end + segment {
            if !spansHold(Double(index) * segment) { flipped = random.next() < 0.5 }
            flips.append(flipped)
            index += 1
        }
        let period = 6 + random.next() * 4
        let phase = random.next() * 2 * .pi
        let amplitude = 0.13
        var chordTime = -1.0
        var jitter = 0.0
        return notes.map { note in
            if note.t - chordTime >= 0.01 {
                chordTime = note.t
                jitter = (random.next() - 0.5) * 0.08
            }
            let segmentIndex = min(Int(note.t / segment), flips.count - 1)
            let flip = segmentIndex >= 0 && flips[max(segmentIndex, 0)]
            var x = flip ? 1 - note.x : note.x
            x += amplitude * sin(2 * .pi * note.t / period + phase) + jitter
            return note.moved(to: min(max(x, 0.12), 0.88), flipped: flip)
        }
    }
}

extension Note {
    /// 가로 위치를 옮긴 노트. 뒤집었으면 스와이프 방향도 반대로.
    func moved(to x: Double, flipped: Bool) -> Note {
        let dir: Direction? = flipped ? dir.map { $0 == .left ? .right : .left } : dir
        return Note(t: t, type: type, dur: dur, x: x, hint: hint, dir: dir, count: count)
    }
}

/// 시드가 같으면 같은 수열을 내는 작은 난수 생성기 (0..<1)
struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
