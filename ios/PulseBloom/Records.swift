import Foundation

struct Record: Codable, Equatable {
    let score: Int
    let accuracy: Double
    let grade: String
    let fullCombo: Bool
}

/// 곡·난이도별 최고 기록. 웹 버전처럼 두 모드가 기록을 함께 쓴다.
struct Records {
    private static let key = "records"
    var defaults = UserDefaults.standard

    func best(song: String, difficulty: String) -> Record? {
        all["\(song)|\(difficulty)"]
    }

    /// 점수가 더 높을 때만 저장한다. 반환값은 이번 판 이전의 최고 기록.
    @discardableResult
    func submit(_ record: Record, song: String, difficulty: String) -> Record? {
        var records = all
        let id = "\(song)|\(difficulty)"
        let previous = records[id]
        if previous.map({ record.score > $0.score }) ?? true {
            records[id] = record
            defaults.set(try? JSONEncoder().encode(records), forKey: Records.key)
        }
        return previous
    }

    private var all: [String: Record] {
        defaults.data(forKey: Records.key)
            .flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:]
    }
}
