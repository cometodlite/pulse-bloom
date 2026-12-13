import UIKit

/// 수채화 그림 도구. 이미지 파일 없이 종이결과 물감 번짐을 그린다.
/// 물감 한 덩이는 울퉁불퉁한 다각형을 조금씩 다르게 흔들어 옅은 색으로 수십 번 겹쳐 칠한 것이다.
/// 겹친 가장자리는 진해지고 안쪽은 고르게 번져 실제 수채화처럼 보인다.
enum Watercolor {
    /// 종이 바탕색
    static let paper = UIColor(hex: 0xf8f1ec)
    /// 종이보다 조금 짙은 색 (디스크, 카드)
    static let paperDeep = UIColor(hex: 0xeee3dc)

    // MARK: - 난수 (같은 곡은 늘 같은 그림)

    struct Random {
        private var state: UInt64
        init(_ seed: String) {
            // FNV-1a
            var hash: UInt64 = 0xcbf29ce484222325
            for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
            state = hash
        }
        /// 0..<1
        mutating func next() -> CGFloat {
            // splitmix64
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
            z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            z ^= z >> 31
            return CGFloat(z >> 11) / CGFloat(1 << 53)
        }
        mutating func range(_ low: CGFloat, _ high: CGFloat) -> CGFloat { low + (high - low) * next() }
        /// 평균 0, 표준편차 1
        mutating func gaussian() -> CGFloat {
            let u = max(next(), 1e-9), v = next()
            return sqrt(-2 * log(u)) * cos(2 * .pi * v)
        }
    }

    // MARK: - 물감 덩이

    /// 각 변의 가운데를 바깥이나 안으로 밀어 모양을 흐트러뜨린다. 한 번 할 때마다 꼭짓점이 두 배가 된다.
    private static func deform(_ points: [CGPoint], times: Int, variance: CGFloat,
                               random: inout Random) -> [CGPoint] {
        var points = points
        var variance = variance
        for _ in 0..<times {
            // 잘게 나눌수록 덜 흔들어야 가장자리가 너덜너덜해지지 않는다
            defer { variance *= 0.7 }
            var next: [CGPoint] = []
            next.reserveCapacity(points.count * 2)
            for index in points.indices {
                let a = points[index], b = points[(index + 1) % points.count]
                next.append(a)
                let length = hypot(b.x - a.x, b.y - a.y)
                let angle = random.next() * 2 * .pi
                let push = random.gaussian() * length * variance * 0.5
                next.append(CGPoint(x: (a.x + b.x) / 2 + cos(angle) * push,
                                    y: (a.y + b.y) / 2 + sin(angle) * push))
            }
            points = next
        }
        return points
    }

    private static func path(_ points: [CGPoint]) -> CGPath {
        // 꼭짓점 사이를 곡선으로 이어 물이 번진 둥근 가장자리를 만든다
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        path.move(to: middle(last, first))
        for index in points.indices {
            path.addQuadCurve(to: middle(points[index], points[(index + 1) % points.count]), control: points[index])
        }
        path.closeSubpath()
        return path
    }

    /// 물감 한 덩이를 칠한다. `shape`는 번지기 전 모양(시계 방향 다각형).
    static func paint(_ shape: [CGPoint], color: UIColor, in cg: CGContext, random: inout Random,
                      layers: Int = 22, opacity: CGFloat = 0.05, spread: CGFloat = 0.55, edge: Bool = true) {
        let base = deform(shape, times: 2, variance: spread, random: &random)
        cg.saveGState()
        for layer in 0..<layers {
            // 층마다 크게 흔들어야 가장자리가 부드럽게 번진다
            let wash = deform(base, times: 4, variance: spread * 0.9, random: &random)
            cg.addPath(path(wash))
            cg.setFillColor(color.withAlphaComponent(opacity).cgColor)
            cg.fillPath()
            // 마른 가장자리에 물감이 모여 진해지는 선
            if edge, layer % 7 == 6 {
                cg.addPath(path(wash))
                cg.setStrokeColor(color.withAlphaComponent(opacity * 1.6).cgColor)
                cg.setLineWidth(1)
                cg.strokePath()
            }
        }
        cg.restoreGState()
    }

    /// 둥근 물감 덩이
    static func blot(center: CGPoint, radius: CGFloat, color: UIColor, in cg: CGContext, random: inout Random,
                     layers: Int = 22, opacity: CGFloat = 0.05, edge: Bool = true) {
        let sides = 10
        let shape = (0..<sides).map { index -> CGPoint in
            let angle = CGFloat(index) / CGFloat(sides) * 2 * .pi
            let r = radius * random.range(0.85, 1.1)
            return CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        }
        paint(shape, color: color, in: cg, random: &random, layers: layers, opacity: opacity, edge: edge)
    }

    // MARK: - 종이결

    /// 종이결 타일. dark면 어두운 점(밝은 종이 위), 아니면 밝은 점(짙은 물감 위).
    static func grain(dark: Bool) -> UIImage { dark ? darkGrain : lightGrain }
    private static let darkGrain = makeGrain(dark: true)
    private static let lightGrain = makeGrain(dark: false)

    private static func makeGrain(dark: Bool) -> UIImage {
        let side = 160
        var random = Random(dark ? "grain-dark" : "grain-light")
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        // 굵은 결 (낮은 주파수) + 고운 점
        var coarse = [CGFloat](repeating: 0, count: (side / 8) * (side / 8))
        for index in coarse.indices { coarse[index] = random.next() }
        for y in 0..<side {
            for x in 0..<side {
                let c = coarse[(y / 8) * (side / 8) + x / 8]
                let fine = random.next()
                let value = pow(fine, 3) * 0.85 + c * 0.08   // 굵은 결이 세면 얼룩져 보인다
                let alpha = UInt8(min(255, value * (dark ? 34 : 22)))
                let tone: UInt8 = dark ? UInt8(Double(alpha) * 0.25) : alpha   // 미리 곱한 알파
                let offset = (y * side + x) * 4
                pixels[offset] = tone; pixels[offset + 1] = tone; pixels[offset + 2] = tone
                pixels[offset + 3] = alpha
            }
        }
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: space, bitmapInfo: info),
              let image = context.makeImage() else { return UIImage() }
        return UIImage(cgImage: image, scale: 2, orientation: .up)
    }

    /// 종이결을 깐다.
    static func drawGrain(in cg: CGContext, rect: CGRect, dark: Bool) {
        guard let tile = grain(dark: dark).cgImage else { return }
        cg.saveGState()
        cg.clip(to: rect)
        cg.draw(tile, in: CGRect(x: 0, y: 0, width: 80, height: 80), byTiling: true)
        cg.restoreGState()
    }

    // MARK: - 배경

    private static var cache: [String: UIImage] = [:]

    /// 곡 선택·설정 화면의 밝은 종이 배경
    static func paperWash(size: CGSize, theme: SongTheme, seed: String) -> UIImage {
        let key = "paper-\(seed)-\(Int(size.width))x\(Int(size.height))"
        if let image = cache[key] { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1     // 번짐은 부드러워서 1배로 그려도 충분하다
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            paper.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            var random = Random(seed)
            let w = size.width, h = size.height
            let second = secondPigment(theme)
            blot(center: CGPoint(x: w * 0.1, y: h * 0.08), radius: w * 0.6, color: theme.accent,
                 in: cg, random: &random, layers: 30, opacity: 0.022)
            blot(center: CGPoint(x: w * 1.0, y: h * 0.45), radius: w * 0.42, color: second,
                 in: cg, random: &random, layers: 30, opacity: 0.02)
            blot(center: CGPoint(x: w * 0.15, y: h * 0.8), radius: w * 0.45, color: theme.accent,
                 in: cg, random: &random, layers: 30, opacity: 0.018)
            blot(center: CGPoint(x: w * 0.9, y: h * 1.0), radius: w * 0.5, color: second,
                 in: cg, random: &random, layers: 30, opacity: 0.022)
        }
        .blurred(radius: size.width * 0.07)
        cache[key] = image
        return image
    }

    /// 종이 위에 accent와 함께 쓰는 두 번째 물감 (벚꽃 분홍 쪽으로 기운 색)
    static func secondPigment(_ theme: SongTheme) -> UIColor {
        theme.accent.mixed(with: UIColor(hex: 0xf29bbd), 0.55)
    }

    /// 게임 화면의 짙은 밤 물감 배경
    static func nightWash(size: CGSize, theme: SongTheme, seed: String) -> UIImage {
        let key = "night-\(seed)-\(Int(size.width))x\(Int(size.height))"
        if let image = cache[key] { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            theme.bottom.mixed(with: theme.top, 0.35).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            let w = size.width, h = size.height, reach = max(w, h)
            // 옆 색을 함께 풀어야 한 가지 색으로 탁해지지 않는다
            let cool = theme.top.mixed(with: UIColor(hex: 0x4a55b8), 0.5)
            let warm = theme.top.mixed(with: secondPigment(theme), 0.4)
            var random = Random(seed + "night")
            func pool(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: UIColor, _ strength: CGFloat) {
                blot(center: CGPoint(x: w * (x + random.range(-0.08, 0.08)), y: h * (y + random.range(-0.04, 0.04))),
                     radius: reach * size, color: color, in: cg, random: &random,
                     layers: 12, opacity: strength, edge: false)
            }
            pool(0.1, 0.05, 0.36, theme.top, 0.1)
            pool(0.95, 0.22, 0.3, cool, 0.09)
            pool(0.3, 0.42, 0.22, warm, 0.05)
            pool(0.85, 0.66, 0.24, theme.top, 0.06)
            pool(0.1, 0.85, 0.2, cool, 0.04)
        }
        // 젖은 종이에 떨어뜨린 물감처럼 경계 없이 번지게 한다. 딱딱한 얼룩이 남으면 곰팡이처럼 보인다.
        .blurred(radius: min(size.width, size.height) * 0.11)
        cache[key] = image
        return image
    }

    /// 흰 물방울 (색을 입혀 쓰는 스프라이트용). 가운데는 맑고 가장자리로 부드럽게 사라진다.
    static let dropImage: UIImage = {
        let side: CGFloat = 160
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let stops: [(at: CGFloat, alpha: CGFloat)] = [(0, 0.55), (0.45, 0.6), (0.7, 0.45), (0.88, 0.12), (1, 0)]
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: stops.map { UIColor.white.withAlphaComponent($0.alpha).cgColor } as CFArray,
                                            locations: stops.map(\.at)) else { return }
            let center = CGPoint(x: side / 2, y: side / 2)
            context.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                                 endCenter: center, endRadius: side / 2, options: [])
        }
    }()

    // MARK: - 붓 자국 (버튼)

    /// 가로로 길게 그은 붓 자국. 버튼 배경으로 늘려 쓴다.
    static func stroke(color: UIColor, opacity: CGFloat = 1, seed: String = "stroke") -> UIImage {
        let key = "stroke-\(seed)-\(color.description)-\(opacity)"
        if let image = cache[key] { return image }
        let size = CGSize(width: 320, height: 60)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            var random = Random(seed)
            // 둥근 양 끝을 가진 띠 모양
            var shape: [CGPoint] = []
            let inset: CGFloat = 7, r = (size.height - inset * 2) / 2
            for index in 0...6 {
                let angle = -CGFloat.pi / 2 + CGFloat(index) / 6 * .pi
                shape.append(CGPoint(x: size.width - inset - r + cos(angle) * r, y: size.height / 2 + sin(angle) * r))
            }
            for index in 0...6 {
                let angle = CGFloat.pi / 2 + CGFloat(index) / 6 * .pi
                shape.append(CGPoint(x: inset + r + cos(angle) * r, y: size.height / 2 + sin(angle) * r))
            }
            // 긴 윗변·아랫변을 짧게 잘라 둔다. 변이 길면 번질 때 가운데가 크게 패여 글자를 가린다.
            var dense: [CGPoint] = []
            for index in shape.indices {
                let a = shape[index], b = shape[(index + 1) % shape.count]
                let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 12))
                for step in 0..<steps {
                    let f = CGFloat(step) / CGFloat(steps)
                    let wobble = step == 0 ? 0 : random.range(-0.8, 0.8)
                    dense.append(CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f + wobble))
                }
            }
            paint(dense, color: color, in: context.cgContext, random: &random,
                  layers: 18, opacity: 0.16 * opacity, spread: 0.2)
        }
        let stretchable = image.resizableImage(withCapInsets: UIEdgeInsets(top: 0, left: 40, bottom: 0, right: 40),
                                               resizingMode: .stretch)
        cache[key] = stretchable
        return stretchable
    }
}

/// 곡 선택 화면 배경. 곡이 바뀌면 물감 그림이 스르르 바뀐다.
final class PaperView: UIView {
    private let wash = UIImageView()
    private let grain = UIView()
    private var theme: SongTheme?
    private var seed = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Watercolor.paper
        wash.contentMode = .scaleToFill
        grain.backgroundColor = UIColor(patternImage: Watercolor.grain(dark: true))
        grain.isUserInteractionEnabled = false
        addSubview(wash)
        addSubview(grain)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        wash.frame = bounds
        grain.frame = bounds
        redraw(animated: false)
    }

    func apply(_ theme: SongTheme, seed: String, animated: Bool) {
        self.theme = theme
        self.seed = seed
        redraw(animated: animated)
    }

    private func redraw(animated: Bool) {
        guard let theme, bounds.width > 0 else { return }
        let image = Watercolor.paperWash(size: bounds.size, theme: theme, seed: seed)
        guard wash.image !== image else { return }
        if animated {
            UIView.transition(with: wash, duration: 0.45, options: .transitionCrossDissolve) { self.wash.image = image }
        } else {
            wash.image = image
        }
    }
}

extension UIImage {
    private static let blurContext = CIContext()

    /// 가장자리까지 고르게 흐린 그림
    func blurred(radius: CGFloat) -> UIImage {
        guard let cgImage else { return self }
        let source = CIImage(cgImage: cgImage)
        let soft = source.clampedToExtent().applyingGaussianBlur(sigma: Double(radius * scale))
        guard let result = UIImage.blurContext.createCGImage(soft, from: source.extent) else { return self }
        return UIImage(cgImage: result, scale: scale, orientation: .up)
    }

    /// 종이결을 덧입힌 그림. 흐리게 한 뒤에 입혀야 결이 살아 있다.
    func withGrain() -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            draw(at: .zero)
            Watercolor.drawGrain(in: context.cgContext, rect: CGRect(origin: .zero, size: size), dark: true)
        }
    }
}

extension UIColor {
    /// 다른 색과 섞는다. amount 0이면 그대로, 1이면 other.
    func mixed(with other: UIColor, _ amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * amount, green: g1 + (g2 - g1) * amount,
                       blue: b1 + (b2 - b1) * amount, alpha: a1 + (a2 - a1) * amount)
    }

    /// 밝은 종이 위에서 읽히도록 짙게 만든 물감 색
    var pigment: UIColor { mixed(with: Theme.ink, 0.38) }
}
