import UIKit

enum Theme {
    static let ink = UIColor(hex: 0x2a2238)
}

/// 곡마다 다른 색. 곡 선택, 플레이, 결과 화면이 함께 쓴다.
struct SongTheme {
    let top: UIColor
    let bottom: UIColor
    let accent: UIColor

    init(_ top: Int, _ bottom: Int, _ accent: Int) {
        self.top = UIColor(hex: top)
        self.bottom = UIColor(hex: bottom)
        self.accent = UIColor(hex: accent)
    }

    static func of(_ songID: String) -> SongTheme {
        switch songID {
        case "want-you": SongTheme(0x6e1c4a, 0x12071a, 0xff6fae)
        case "cut-your-string": SongTheme(0x0f4a5e, 0x050f18, 0x5ee0ff)
        case "why-we-still-live": SongTheme(0x6b3f1c, 0x140b08, 0xffc46b)
        case "dear-to-my-love": SongTheme(0x1b5644, 0x06120f, 0x7dffc0)
        case "0click": SongTheme(0x22305e, 0x070a18, 0xff8a5c)
        case "wannacry": SongTheme(0x6e1f2d, 0x13060a, 0xff5a6e)
        case "0day": SongTheme(0x3a1c71, 0x090616, 0x4df0ff)
        case "blue-shiny": SongTheme(0x164e78, 0x061224, 0x6ce5ff)
        case "lunatic-dive": SongTheme(0x2a1459, 0x070414, 0x56d8ff)
        case "unfold-the-mind-leaf": SongTheme(0x1b5c3e, 0x06140d, 0x7effb2)
        default: SongTheme(0x3d2c74, 0x0e0922, 0xb9a2ff)
        }
    }
}

/// 곡 커버. 이미지 파일 없이 곡의 색과 BPM으로 수채화 꽃을 그린다.
enum BloomArt {
    private static var cache: [String: UIImage] = [:]

    static func cover(for song: Song, side: CGFloat) -> UIImage {
        let key = "\(song.id)-\(Int(side))"
        if let image = cache[key] { return image }
        let theme = SongTheme.of(song.id)
        let petals = 5 + Int(song.bpm) % 6
        let size = CGSize(width: side, height: side)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let center = CGPoint(x: side / 2, y: side / 2)
            var random = Watercolor.Random(song.id)
            Watercolor.paper.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            // 바탕 번짐: 곡의 짙은 색 위에 밝은 색
            Watercolor.blot(center: center, radius: side * 0.5, color: theme.top, in: cg, random: &random,
                            layers: 18, opacity: 0.05)
            Watercolor.blot(center: CGPoint(x: side * 0.4, y: side * 0.38), radius: side * 0.32,
                            color: theme.accent, in: cg, random: &random, layers: 16, opacity: 0.07)
            // 꽃잎 두 겹. 한 장씩 따로 번지게 칠한다.
            for (layer, length) in [0.44, 0.28].enumerated() {
                let color = layer == 0 ? theme.accent : theme.accent.mixed(with: theme.top, 0.45)
                for index in 0..<petals {
                    let turn = (CGFloat(index) + CGFloat(layer) * 0.5) * 2 * .pi / CGFloat(petals)
                    let reach = side * length
                    // 꽃잎 모양 다각형 (아래가 꽃 가운데)
                    let outline: [CGPoint] = [
                        (0, 0), (0.28, -0.3), (0.3, -0.62), (0.14, -0.92), (0, -1),
                        (-0.14, -0.92), (-0.3, -0.62), (-0.28, -0.3),
                    ].map { x, y in
                        let px = x * reach, py = y * reach
                        return CGPoint(x: center.x + px * cos(turn) - py * sin(turn),
                                       y: center.y + px * sin(turn) + py * cos(turn))
                    }
                    Watercolor.paint(outline, color: color, in: cg, random: &random,
                                     layers: 7, opacity: 0.1, spread: 0.18)
                }
            }
            theme.top.mixed(with: Theme.ink, 0.4).withAlphaComponent(0.75).setFill()
            Watercolor.blot(center: center, radius: side * 0.045, color: theme.top.mixed(with: Theme.ink, 0.4),
                            in: cg, random: &random, layers: 8, opacity: 0.25, edge: false)
            Watercolor.drawGrain(in: cg, rect: CGRect(origin: .zero, size: size), dark: true)
        }
        cache[key] = image
        return image
    }
}

extension UIColor {
    convenience init(hex: Int) {
        self.init(red: CGFloat((hex >> 16) & 255) / 255,
                  green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255,
                  alpha: 1)
    }
}
