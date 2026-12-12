import Foundation

/// 곡 묶음. 곡 선택 화면은 보이는 팩의 곡만 이 순서대로 보여준다.
struct Pack {
    let name: String
    let songIDs: [String]
    let isVisible: () -> Bool

    static let all: [Pack] = [
        // 튜토리얼은 처음 켰을 때만 보이고, 두 난이도를 다 하면 숨는다 (설정에서 다시 켤 수 있다).
        Pack(name: "TUTORIAL", songIDs: ["miss-master"], isVisible: { Settings.showTutorial }),
        Pack(name: "BEGIN", songIDs: ["why-we-still-live", "dear-to-my-love", "blue-shiny", "lunatic-dive", "unfold-the-mind-leaf"], isVisible: { true }),
        // 아래 팩은 아직 다듬는 중이라 설정 > 개발자 베타 코드로만 연다.
        Pack(name: "BEGIN · BETA", songIDs: ["0click", "wannacry", "0day"],
             isVisible: { Settings.developerBeta }),
        Pack(name: "ALICE IS · BETA", songIDs: ["want-you", "cut-your-string"],
             isVisible: { Settings.developerBeta }),
    ]

    /// 보이는 곡을 팩 순서대로. 어느 팩에도 없는 곡은 보이지 않는다.
    static func visibleSongs(from songs: [Song]) -> [(song: Song, pack: String)] {
        all.filter { $0.isVisible() }.flatMap { pack in
            pack.songIDs.compactMap { id in songs.first { $0.id == id }.map { ($0, pack.name) } }
        }
    }

    // MARK: - 튜토리얼

    static let tutorialSong = "miss-master"

    /// 튜토리얼의 모든 난이도(1·2)를 끝까지 했는지
    static func tutorialFinished(_ songs: [Song]? = nil) -> Bool {
        let difficulties = songs?.first { $0.id == tutorialSong }?.charts.map(\.difficulty) ?? ["normal", "practice"]
        return difficulties.allSatisfy { Records().best(song: tutorialSong, difficulty: $0) != nil }
    }

    /// 기록을 저장한 뒤 부른다. 튜토리얼을 막 다 끝냈으면 숨기고 true를 돌려준다.
    static func hideTutorialIfFinished(song: String) -> Bool {
        guard song == tutorialSong, !Settings.tutorialCompleted, tutorialFinished() else { return false }
        Settings.tutorialCompleted = true
        Settings.showTutorial = false
        return true
    }
}
