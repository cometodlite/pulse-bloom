import Foundation

/// 웹 버전(assets/app-game.js)과 같은 판정·점수 규칙.
enum Judgement {
    case perfect, good, miss

    /// 노트 헤드: 타이밍 오차(초)
    static func head(error: Double) -> Judgement {
        let ms = abs(error) * 1000
        return ms <= 80 ? .perfect : ms <= 170 ? .good : .miss
    }

    /// 홀드 꼬리: 얼마나 오래 눌렀는지(0...1). 끝에 정확히 떼지 않아도 된다.
    static func tail(heldFraction: Double) -> Judgement {
        heldFraction >= 0.6 ? .perfect : heldFraction >= 0.25 ? .good : .miss
    }

    /// 스와이프는 손가락이 움직이는 시간이 있어서 판정이 조금 넉넉하다.
    static func swipe(error: Double) -> Judgement {
        let ms = abs(error) * 1000
        return ms <= 130 ? .perfect : ms <= 270 ? .good : .miss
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

    init(notes: [Note]) {
        let total = notes.reduce(0) { $0 + ($1.type == .hold ? 2 : 1) }
        perJudge = total > 0 ? 1_000_000 / total : 1000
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
        Record(score: finalScore, accuracy: accuracy, grade: grade, fullCombo: isFullCombo)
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
