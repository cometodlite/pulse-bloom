import UIKit

enum Theme {
    static let ink = UIColor(hex: 0x1a1230)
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
        default: SongTheme(0x3d2c74, 0x0e0922, 0xb9a2ff)
        }
    }
}

/// 곡 커버. 이미지 파일 없이 곡의 색과 BPM으로 꽃을 그린다.
enum BloomArt {
    static func cover(for song: Song, side: CGFloat) -> UIImage {
        let theme = SongTheme.of(song.id)
        let petals = 5 + Int(song.bpm) % 6
        let size = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let center = CGPoint(x: side / 2, y: side / 2)
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [theme.accent.cgColor, theme.top.cgColor, theme.bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.55, 1]) {
                cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                      endCenter: center, endRadius: side * 0.75,
                                      options: .drawsAfterEndLocation)
            }
            // 바깥에서 안으로 갈수록 작고 밝아지는 꽃잎 세 겹
            for (layer, length) in [0.46, 0.34, 0.22].enumerated() {
                for index in 0..<petals {
                    cg.saveGState()
                    cg.translateBy(x: center.x, y: center.y)
                    cg.rotate(by: (CGFloat(index) + CGFloat(layer) * 0.5) * 2 * .pi / CGFloat(petals))
                    let reach = side * length
                    let path = UIBezierPath()
                    path.move(to: .zero)
                    path.addQuadCurve(to: CGPoint(x: 0, y: -reach),
                                      controlPoint: CGPoint(x: reach * 0.55, y: -reach * 0.6))
                    path.addQuadCurve(to: .zero,
                                      controlPoint: CGPoint(x: -reach * 0.55, y: -reach * 0.6))
                    UIColor.white.withAlphaComponent(0.09 + CGFloat(layer) * 0.07).setFill()
                    path.fill()
                    UIColor.white.withAlphaComponent(0.35).setStroke()
                    path.lineWidth = 1
                    path.stroke()
                    cg.restoreGState()
                }
            }
            UIColor.white.setFill()
            cg.fillEllipse(in: CGRect(x: center.x - side * 0.025, y: center.y - side * 0.025,
                                      width: side * 0.05, height: side * 0.05))
            UIColor.white.withAlphaComponent(0.25).setStroke()
            cg.setLineWidth(1)
            cg.strokeEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: side * 0.04, dy: side * 0.04))
        }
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
