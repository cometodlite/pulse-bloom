import Foundation

/// 웹 버전(assets/app-game.js)과 같은 판정·점수 규칙.
enum Judgement {
    case perfect, good, miss

    /// 노트 헤드: 타이밍 오차(초). 마스터 기록 도전은 판정이 더 까다롭다.
    static func head(error: Double, master: Bool = false) -> Judgement {
        let ms = abs(error) * 1000
        return master ? (ms <= 45 ? .perfect : ms <= 100 ? .good : .miss)
                      : (ms <= 80 ? .perfect : ms <= 170 ? .good : .miss)
    }

    /// 홀드 꼬리: 얼마나 오래 눌렀는지(0...1). 끝에 정확히 떼지 않아도 된다.
    static func tail(heldFraction: Double, master: Bool = false) -> Judgement {
        master ? (heldFraction >= 0.85 ? .perfect : heldFraction >= 0.5 ? .good : .miss)
               : (heldFraction >= 0.6 ? .perfect : heldFraction >= 0.25 ? .good : .miss)
    }

    /// 스와이프는 손가락이 움직이는 시간이 있어서 판정이 조금 넉넉하다.
    static func swipe(error: Double, master: Bool = false) -> Judgement {
        let ms = abs(error) * 1000
        return master ? (ms <= 80 ? .perfect : ms <= 180 ? .good : .miss)
                      : (ms <= 130 ? .perfect : ms <= 270 ? .good : .miss)
    }

    /// 인피니트 플라워: 시간 안에 얼마나 두드렸는지(0...1)
    static func flower(fraction: Double) -> Judgement {
        fraction >= 1 ? .perfect : fraction >= 0.6 ? .good : .miss
    }

    /// 이 시간(초)보다 늦으면 놓친 것으로 처리
    static let missWindow = 0.27
}

struct ScoreKeeper {
    private(set) var score = 0
    private(set) var combo = 0
    private(set) var maxCombo = 0
    private(set) var perfect = 0
    private(set) var good = 0
    private(set) var miss = 0
    /// 인피니트 플라워를 터뜨려 받은 보너스
    private(set) var bonus = 0
    private let perJudge: Int
    /// 판정 개수 (홀드는 머리·꼬리 2개)
    private let total: Int
    /// 마스터 기록 도전: 점수가 10000.00 만점이고 소수점 둘째 자리까지 센다.
    let master: Bool

    init(notes: [Note], master: Bool = false) {
        let total = notes.reduce(0) { $0 + ($1.type == .hold ? 2 : 1) }
        self.total = total
        self.master = master
        perJudge = total > 0 ? 1_000_000 / total : 1000
    }

    static let masterMax = 10_000.0

    /// 마스터 점수: 퍼펙트 1, 굿 0.5를 판정 개수로 나눠 10000점 만점. 홀드 틱·플라워 보너스는 없다.
    var masterScore: Double {
        if isAllPerfect && perfect >= total { return Self.masterMax }
        guard total > 0 else { return 0 }
        let earned = (Double(perfect) + Double(good) * 0.5) / Double(total) * Self.masterMax
        // 올 퍼펙트가 아니면 10000.00으로 반올림되어 보이지 않게 한다.
        return min(earned, Self.masterMax - 0.01)
    }

    /// 화면에 보이는 점수
    var scoreText: String {
        master ? String(format: "%.2f", masterScore) : finalScore.formatted()
    }

    /// 게임 중 오른쪽 위 점수
    var liveScoreText: String {
        master ? String(format: "%08.2f", masterScore) : String(format: "%07d", score)
    }

    var accuracy: Double {
        let count = perfect + good + miss
        return count == 0 ? 100 : (Double(perfect) + Double(good) * 0.6) / Double(count) * 100
    }

    var isAllPerfect: Bool { perfect > 0 && good == 0 && miss == 0 }
    var isFullCombo: Bool { perfect + good > 0 && miss == 0 }

    /// 올 퍼펙트는 홀드 점수와 나눗셈 오차에 상관없이 정확히 100만 점 + 플라워 보너스.
    var finalScore: Int { isAllPerfect ? 1_000_000 + bonus : score }

    static let flowerBonus = 10_000

    mutating func burstFlower() {
        bonus += Self.flowerBonus
        score += Self.flowerBonus
    }

    var grade: String {
        if isAllPerfect { return "AP" }
        switch accuracy {
        case 98...: return "SS"
        case 95...: return "S"
        case 90...: return "A"
        case 80...: return "B"
        case 70...: return "C"
        case 55...: return "D"
        default: return "F"
        }
    }

    var record: Record {
        // 마스터 기록은 소수점 둘째 자리까지 담으려고 100배해서 정수로 저장한다 (10000.00 → 1000000).
        Record(score: master ? Int((masterScore * 100).rounded()) : finalScore,
               accuracy: accuracy, grade: grade, fullCombo: isFullCombo)
    }

    mutating func apply(_ judgement: Judgement) {
        switch judgement {
        case .perfect: perfect += 1; score += perJudge; combo += 1
        case .good: good += 1; score += perJudge / 2; combo += 1
        case .miss: miss += 1; combo = 0
        }
        maxCombo = max(maxCombo, combo)
    }

    mutating func holdTick() { score += 8 }
}
