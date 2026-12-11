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
