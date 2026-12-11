import Foundation

enum GameMode: String {
    /// 노트가 선을 타고 내려온다. 화면 어디를 눌러도 된다.
    case raining
    /// 스캔라인이 위아래로 오가고, 노트가 있는 자리를 직접 누른다.
    case crowning
}

/// 크라우닝 모드의 스캔라인. 4박마다 위↔아래 방향을 바꾼다.
struct ScanLine {
    let bpm: Double
    let offset: Double

    /// 0 = 위쪽 끝, 1 = 아래쪽 끝
    func progress(at time: Double) -> Double {
        let sweep = 4 * 60 / bpm
        var cycle = ((time - offset) / sweep).truncatingRemainder(dividingBy: 2)
        if cycle < 0 { cycle += 2 }
        return cycle <= 1 ? cycle : 2 - cycle
    }
}
