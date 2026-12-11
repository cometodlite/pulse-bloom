import Foundation

/// 저장되는 입력 오프셋(ms). 웹 버전과 같이 -300...300 범위.
enum InputOffset {
    private static let key = "inputOffsetMs"

    static var milliseconds: Int {
        get { UserDefaults.standard.integer(forKey: key) }
        set { UserDefaults.standard.set(min(max(newValue, -300), 300), forKey: key) }
    }

    static var seconds: Double { Double(milliseconds) / 1000 }

    static var text: String { String(format: "%+dms", milliseconds) }

    /// 곡을 끝낼 때마다 플레이 결과로 오프셋을 맞출지 여부. 기본값은 켜짐.
    static var isAutomatic: Bool {
        get { UserDefaults.standard.object(forKey: "autoCalibration") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoCalibration") }
    }

    /// 한 곡의 타이밍 오차(초, 양수 = 늦음)로 계산한 오프셋 변화량(ms).
    /// 표본이 10개 미만이거나 오차가 8ms 이하면 nil. 한 번에 80ms까지만 움직인다.
    static func adjustment(for errors: [Double]) -> Int? {
        guard errors.count >= 10 else { return nil }
        let median = Int((errors.sorted()[errors.count / 2] * 1000).rounded())
        guard abs(median) > 8 else { return nil }
        return min(max(median, -80), 80)
    }
}

/// 메트로놈에 맞춘 탭으로 지연을 잰다. 웹 버전과 같은 방식(중앙값).
struct Calibration {
    static let interval = 0.5
    static let countIn = 4
    static let measured = 8
    static var beats: Int { countIn + measured }

    /// 첫 박이 들리는 시각
    let firstBeat: Double
    private(set) var errors: [Double] = []

    init(firstBeat: Double) { self.firstBeat = firstBeat }

    var endTime: Double { firstBeat + Double(Calibration.beats - 1) * Calibration.interval + 0.4 }

    /// 측정 구간의 가장 가까운 박과의 차이를 기록한다.
    mutating func tap(at time: Double) {
        let index = ((time - firstBeat) / Calibration.interval).rounded()
        guard index >= Double(Calibration.countIn), index < Double(Calibration.beats) else { return }
        errors.append(time - (firstBeat + index * Calibration.interval))
    }

    /// 탭이 3번 미만이면 nil
    var resultMilliseconds: Int? {
        guard errors.count >= 3 else { return nil }
        return Int((errors.sorted()[errors.count / 2] * 1000).rounded())
    }
}
