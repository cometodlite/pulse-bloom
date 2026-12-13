import UIKit

/// 사용자 설정. UserDefaults에 저장된다.
enum Settings {
    private static let store = UserDefaults.standard

    /// 터치할 때 나는 '딱' 소리
    static var hitSound: Bool {
        get { store.object(forKey: "hitSound") as? Bool ?? true }
        set { store.set(newValue, forKey: "hitSound") }
    }

    /// 자동 플레이: 노트를 자동으로 친다. 채보 구경·연습용이라 기록은 저장하지 않는다.
    static var autoplay: Bool {
        get { store.bool(forKey: "autoplay") }
        set { store.set(newValue, forKey: "autoplay") }
    }

    /// 곡 선택 화면에 튜토리얼 팩을 보일지. 처음엔 보이고, 튜토리얼을 다 끝내면 꺼진다.
    /// (이 설정이 생기기 전에 이미 다 끝낸 사람은 처음부터 꺼져 있다.)
    static var showTutorial: Bool {
        get { store.object(forKey: "showTutorial") as? Bool ?? !Pack.tutorialFinished() }
        set { store.set(newValue, forKey: "showTutorial") }
    }

    /// 튜토리얼을 다 끝내서 한 번 자동으로 숨겼는지. 다시 켠 튜토리얼은 또 숨기지 않는다.
    static var tutorialCompleted: Bool {
        get { store.object(forKey: "tutorialCompleted") as? Bool ?? Pack.tutorialFinished() }
        set { store.set(newValue, forKey: "tutorialCompleted") }
    }

    /// 개발자 베타: 다듬는 중인 기능(FLOWING 모드)을 연다.
    static var developerBeta: Bool {
        get { store.bool(forKey: "developerBeta") }
        set { store.set(newValue, forKey: "developerBeta") }
    }

    static func unlockDeveloperBeta(code: String) -> Bool {
        guard code.trimmingCharacters(in: .whitespaces) == "1846264284" else { return false }
        developerBeta = true
        return true
    }

    /// 0...1
    static var effectVolume: Float {
        get { store.object(forKey: "effectVolume") as? Float ?? 0.7 }
        set { store.set(min(max(newValue, 0), 1), forKey: "effectVolume") }
    }

    /// 0...1
    static var musicVolume: Float {
        get { store.object(forKey: "musicVolume") as? Float ?? 0.8 }
        set { store.set(min(max(newValue, 0), 1), forKey: "musicVolume") }
    }

    /// 0 = 무제한 (화면이 낼 수 있는 최대)
    static let frameRates = [30, 60, 90, 120, 0]

    static var frameRate: Int {
        get { store.object(forKey: "frameRate") as? Int ?? 0 }
        set { store.set(newValue, forKey: "frameRate") }
    }

    /// SKView에 넣을 값. 화면 최대치를 넘는 값은 최대치로.
    static var preferredFramesPerSecond: Int {
        let maximum = UIScreen.main.maximumFramesPerSecond
        return frameRate == 0 ? maximum : min(frameRate, maximum)
    }

    /// 곡 선택 화면에서 켜 둔 채보 모드. 실행 인자로도 줄 수 있다: `-modifiers mirror,ap`
    static var modifiers: Set<Modifier> {
        get {
            Set((store.string(forKey: "modifiers") ?? "").split(separator: ",")
                .compactMap { Modifier(rawValue: String($0)) })
        }
        set {
            store.set(Modifier.allCases.filter(newValue.contains).map(\.rawValue).joined(separator: ","),
                      forKey: "modifiers")
        }
    }

    /// 카메라 연출 세기. 멀미가 나면 줄이거나 끌 수 있다.
    enum CameraMotion: Int, CaseIterable {
        case off, weak, full

        var title: String { ["끄기", "약하게", "켜기"][rawValue] }
        var scale: CGFloat { [0, 0.45, 1][rawValue] }
    }

    static var cameraMotion: CameraMotion {
        get { (store.object(forKey: "cameraMotion") as? Int).flatMap(CameraMotion.init) ?? .full }
        set { store.set(newValue.rawValue, forKey: "cameraMotion") }
    }

    /// 노트 속도 배율. 1이 채보에 적힌 속도이고, 노트가 내려오는 빠르기만 바뀐다 (판정·음악은 그대로).
    static let noteSpeeds = 0.5...2.0
    static let noteSpeedStep = 0.1

    static var noteSpeed: Double {
        get {
            guard store.object(forKey: "noteSpeed") != nil else { return 1 }
            return snapped(store.double(forKey: "noteSpeed"))
        }
        set { store.set(snapped(newValue), forKey: "noteSpeed") }
    }

    /// 0.1 단위로 맞추고 범위 안에 넣는다
    private static func snapped(_ speed: Double) -> Double {
        let stepped = (speed / noteSpeedStep).rounded() / (1 / noteSpeedStep).rounded()
        return min(max(stepped, noteSpeeds.lowerBound), noteSpeeds.upperBound)
    }

    enum NoteSize: Int, CaseIterable {
        case small, medium, large

        var title: String { ["작게", "평균", "크게"][rawValue] }
        var scale: CGFloat { [0.8, 1.0, 1.25][rawValue] }
    }

    static var noteSize: NoteSize {
        get { (store.object(forKey: "noteSize") as? Int).flatMap(NoteSize.init) ?? .medium }
        set { store.set(newValue.rawValue, forKey: "noteSize") }
    }
}
