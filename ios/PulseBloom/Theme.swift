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
        case "why-we-still-live": SongTheme(0x6b3f1c, 0x140b08, 0xffc46b)
        case "dear-to-my-love": SongTheme(0x1b5644, 0x06120f, 0x7dffc0)
        case "blue-shiny": SongTheme(0x164e78, 0x061224, 0x6ce5ff)
        case "lunatic-dive": SongTheme(0x2a1459, 0x070414, 0x56d8ff)
        case "unfold-the-mind-leaf": SongTheme(0x1b5c3e, 0x06140d, 0x7effb2)
        case "stars-entire": SongTheme(0x2b3f7a, 0x080d1f, 0xffe08a)
        case "space-forest": SongTheme(0x14505a, 0x05141a, 0x9be8c8)
        case "suki-desu": SongTheme(0x8a2f55, 0x1c0812, 0xffa3c4)
        case "bitcrush": SongTheme(0x1d4a8f, 0x060e20, 0x8ff05e)
        case "detonation-code": SongTheme(0x7a1f1f, 0x180606, 0xff7a4d)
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
            // 바탕 번짐: 짙은 색은 얼룩처럼 탁해 보여서, 맑은 두 색만 옅게 푼다
            Watercolor.blot(center: CGPoint(x: side * 0.6, y: side * 0.6), radius: side * 0.46,
                            color: Watercolor.secondPigment(theme), in: cg, random: &random,
                            layers: 18, opacity: 0.035)
            Watercolor.blot(center: CGPoint(x: side * 0.4, y: side * 0.38), radius: side * 0.32,
                            color: theme.accent, in: cg, random: &random, layers: 16, opacity: 0.07)
            // 꽃잎 두 겹. 한 장씩 따로 번지게 칠한다.
            for (layer, length) in [0.44, 0.28].enumerated() {
                let color = layer == 0 ? theme.accent : theme.accent.deepened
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
    /// 같은 색을 진하게 푼 물감. 짙은 색을 섞으면 회색으로 탁해져서 채도만 올린다.
    var deepened: UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(1, s * 1.4 + 0.08), brightness: b * 0.88, alpha: a)
    }

    convenience init(hex: Int) {
        self.init(red: CGFloat((hex >> 16) & 255) / 255,
                  green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255,
                  alpha: 1)
    }
}
