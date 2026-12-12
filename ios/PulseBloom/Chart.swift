import UIKit

struct Note: Decodable {
    /// tap: 작은 원 / hold: 꼬리 달린 원 / stair: 누르고 있으면 처리되는 계단 탭
    /// swipe: 스와이프 사쿠라 / flower: 인피니트 플라워
    /// 투클릭·투홀드는 따로 없고, 같은 시각의 tap 2개·hold 2개다.
    /// flow: 플로잉 모드 전용. 그 자리에 손가락이 닿아 있거나 지나가면 처리된다 (계단·스와이프 대신).
    enum Kind: String, Decodable { case tap, hold, stair, swipe, flower, flow }
    enum Direction: String, Decodable { case left, right }
    let t: Double
    let type: Kind
    let dur: Double
    let x: Double
    let hint: String?
    /// swipe: 밀어야 하는 방향
    let dir: Direction?
    /// flower: 터뜨리는 데 필요한 탭 수. 제한 시간은 `dur`.
    let count: Int?
}

/// 이 시각부터 선 개수가 바뀐다 (1~4). 채보에 없으면 처음부터 끝까지 2개.
struct LineChange: Decodable {
    let t: Double
    let count: Int
}

/// 이 시각부터 노트가 내려오는 속도가 `speed`배가 된다 (변속). 판정 타이밍은 그대로다.
struct SpeedChange: Decodable {
    let t: Double
    let speed: Double
}

/// 변속을 반영한 "스크롤 거리". 노트 높이 = (distance(노트) - distance(지금)) × 낙하 속도.
/// 변속이 없으면 거리 = 시간이라 예전과 똑같다.
struct Scroll {
    private let times: [Double]
    private let starts: [Double]
    private let speeds: [Double]

    init(_ changes: [SpeedChange]) {
        let sorted = changes.sorted { $0.t < $1.t }
        times = sorted.map(\.t)
        speeds = sorted.map { min(max($0.speed, 0), 4) }
        var starts: [Double] = []
        for (i, t) in times.enumerated() {
            starts.append(i == 0 ? t : starts[i - 1] + (t - times[i - 1]) * speeds[i - 1])
        }
        self.starts = starts
    }

    func distance(_ time: Double) -> Double {
        guard let i = times.lastIndex(where: { $0 <= time }) else { return time }
        return starts[i] + (time - times[i]) * speeds[i]
    }
}

/// 채보 기믹. 채보마다 골라 넣어 난이도를 조절한다 (필수 아님).
/// 모르는 type은 무시해서, 새 기믹을 넣은 채보도 예전 앱에서 열린다.
struct Gimmick: Decodable {
    enum Kind: String {
        /// [t, t1) 동안 판정선을 숨긴다. 판정은 그대로, 링(원)만 보인다.
        case hideLine
        /// [t, t1) 동안 선과 링까지 숨긴다. 노트만 보인다.
        case hideTrack
        /// t부터 dur초 동안 판정선을 높이 y(화면 아래 0 ~ 위 1, 기본 0.18)로 옮긴다. 노트도 같이 움직인다.
        case moveLine
        /// [t, t1) 동안 노트가 화면 중반에서 나타난다
        case fadeIn
        /// [t, t1) 동안 노트가 화면 중반에서 사라진다
        case fadeOut
        /// t부터 dur초 동안 카메라를 zoom·angle·x·y로 옮기고, 다음 camera까지 그대로 둔다.
        /// 적지 않은 값은 직전 값을 이어받는다. camera가 없으면 카메라는 움직이지 않는다.
        case camera
        /// [t, t1) 동안 선이 여러 갈래로 갈라졌다 합쳐진다. power로 벌어지는 폭 조절(기본 1).
        case split
        /// [t, t1) 동안 왼쪽·오른쪽 링과 노트가 자리를 맞바꾸며 선이 교차한다.
        /// split·swap은 채보에 적은 구간에서만 나온다. 자동으로는 넣지 않는다.
        case swap
    }
    let t: Double
    let type: String
    let t1: Double?
    let y: Double?
    let dur: Double?
    let power: Double?
    /// camera 전용: 확대(1 = 그대로), 기울기(도, + = 반시계), 좌우 이동, 가감속(smooth·linear·in·out)
    let zoom: Double?
    let angle: Double?
    let x: Double?
    let ease: String?

    var kind: Kind? { Kind(rawValue: type) }
}

struct Caption: Decodable {
    let t0: Double
    let t1: Double
    let text: String
}

struct Difficulty: Decodable {
    let difficulty: String
    let level: Int
    let approach: Double
    let notes: [Note]
    let captions: [Caption]
    let lines: [LineChange]?
    let speeds: [SpeedChange]?
    /// RORRE 전용 음원 변조 타임라인 (가감배속·되감기·스킵)
    let audio: [AudioSegment]?
    /// RORRE에서 스킵·되감기로 플레이 길이가 원본 음원과 달라질 때 쓰는 길이(초)
    let duration: Double?
    /// 채보 기믹 (판정선 숨김·이동, 페이드 등)
    let gimmicks: [Gimmick]?

    var name: String { difficulty.uppercased() }
    var isSpecial: Bool { difficulty == "special" }
    var isRorre: Bool { difficulty == "rorre" }

    /// SPECIAL은 오른쪽에 `+` (예: `13+`), RORRE는 왼쪽에 `-` (예: `-13`)를 붙인다.
    var levelText: String {
        switch difficulty {
        case "special": "\(level)+"
        case "rorre": "-\(level)"
        default: "\(level)"
        }
    }

    var color: UIColor {
        switch difficulty {
        case "practice": UIColor(hex: 0x5ee0ff)
        case "easy", "normal": UIColor(hex: 0x5effa0)
        case "hard": UIColor(hex: 0x4da6ff)
        case "chaotic": UIColor(hex: 0xffd166)
        case "end": UIColor(hex: 0xff5ea8)
        case "torment": UIColor(hex: 0xb07cff)
        case "special": UIColor(hex: 0xffb7d5)   // 벚꽃색 — 특수 채보가 나오는 난이도
        case "rorre": UIColor(hex: 0xff3864)     // 글리치 크림슨 — RORRE 특수 기믹 난이도
        default: UIColor(hex: 0xb07cff)
        }
    }
}

struct Song: Decodable {
    let id: String
    let title: String
    let subtitle: String
    let bpm: Double
    let offset: Double
    let duration: Double
    /// 곡 선택 화면에서 미리듣기를 시작할 위치(초)
    let preview: Double
    let charts: [Difficulty]

    /// `scripts/export-ios.py`가 만든 곡 목록
    static func loadAll() throws -> [Song] {
        guard let url = Bundle.main.url(forResource: "songs", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Song].self, from: Data(contentsOf: url))
    }
}

/// 한 판에 필요한 것: 곡 하나와 그 난이도 하나
struct Chart {
    let song: Song
    let level: Difficulty

    var title: String { song.title }
    var audio: String { song.id }
    var duration: Double { level.duration ?? song.duration }
    var bpm: Double { song.bpm }
    var offset: Double { song.offset }
    var approach: Double { level.approach }
    var notes: [Note] { level.notes }
    var captions: [Caption] { level.captions }
    var audioTimeline: AudioTimeline? { AudioTimeline(level.audio, length: duration) }

    static let defaultLineCount = 2

    /// 주어진 시각의 선 개수
    func lineCount(at time: Double) -> Int {
        let count = (level.lines ?? []).last { $0.t <= time }?.count ?? Chart.defaultLineCount
        return min(max(count, 1), 4)
    }

    /// 레이닝 판정선의 기본 높이 (화면 높이에 대한 비율)
    static let baseLineHeight = 0.18

    /// 이 시각에 켜져 있는 구간 기믹인지
    func isActive(_ kind: Gimmick.Kind, at time: Double) -> Bool {
        (level.gimmicks ?? []).contains { $0.kind == kind && $0.t <= time && time < ($0.t1 ?? .infinity) }
    }

    var movesLine: Bool { (level.gimmicks ?? []).contains { $0.kind == .moveLine } }

    /// moveLine 기믹을 반영한 판정선 높이 (0 = 화면 아래, 1 = 위)
    func lineHeight(at time: Double) -> Double {
        var y = Chart.baseLineHeight
        for move in (level.gimmicks ?? []).lazy.filter({ $0.kind == .moveLine }) where move.t <= time {
            let target = min(max(move.y ?? Chart.baseLineHeight, 0.08), 0.7)
            let progress = (move.dur ?? 0) > 0 ? min((time - move.t) / move.dur!, 1) : 1
            // 천천히 출발해 천천히 멈춘다
            let eased = progress * progress * (3 - 2 * progress)
            y += (target - y) * eased
        }
        return y
    }
}
