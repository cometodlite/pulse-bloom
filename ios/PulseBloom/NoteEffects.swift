import SpriteKit
import UIKit

/// 노트를 쳤을 때의 수채화 이펙트. 노트 종류마다 모양이 다르다.
///
/// 얼룩은 노트 색, 물결 고리와 방울 일부는 짝 색(tint)이다. 두 색을 한 조각에 섞으면 탁해져서 조각을 나눠 칠한다.
/// 콤보가 쌓이면 커지고 조각이 늘어난다.
/// 조각은 전부 한 장의 그림에서 잘라 쓰고 스프라이트를 재사용해서, 노트가 빽빽해도 그리기 부담이 늘지 않는다.
/// 노트보다 아래에 그려서 다가오는 노트를 가리지 않는다.
final class NoteEffects {
    /// 무대에 붙이는 노드
    let node = SKNode()
    /// 노트 반지름. 모든 크기는 이 값에 비례한다.
    private let radius: CGFloat
    /// 빠른 채보에서는 조각을 줄인다.
    private let sparse: Bool
    /// 플로잉 모드: 번짐을 판정선 방향으로 납작하게 눌러 물결처럼 보이게 한다.
    private let flat: Bool
    /// 곡의 대표 색
    private let theme: UIColor
    /// 노트 색과 나란히 쓰는 짝 색. 플로잉은 노트 색이 여러 가지라 곡 색을,
    /// 레이닝은 노트가 이미 곡 색이라 그 이웃 색을 쓴다.
    private let tint: UIColor
    /// 콤보 단계 0~3. 판정선 연출과 같은 단계를 쓴다.
    var tier = 0
    /// 콤보 단계에 따른 크기 배율 (최대 1.36배)
    private var growth: CGFloat { 1 + 0.12 * CGFloat(tier) }

    /// 동시에 나오는 조각 수의 상한. 넘으면 새 조각을 만들지 않는다.
    private static let limit = 220
    /// 이보다 많이 떠 있으면 새 이펙트의 조각 수를 절반으로 줄인다.
    private static let busy = 110

    private let paintLayer = SKNode()
    private let lightLayer = SKNode()
    private var freePaint: [SKSpriteNode] = []
    private var freeLight: [SKSpriteNode] = []
    private var pieces: [Piece] = []
    var count: Int { pieces.count }

    init(radius: CGFloat, theme: UIColor, sparse: Bool, flat: Bool) {
        self.radius = radius
        self.theme = theme
        tint = flat ? theme : NoteEffects.neighbour(of: theme)
        self.sparse = sparse
        self.flat = flat
        node.addChild(paintLayer)
        lightLayer.zPosition = 0.01
        node.addChild(lightLayer)
        pieces.reserveCapacity(NoteEffects.limit)
    }

    // MARK: - 노트별 이펙트

    /// 탭: 물감 방울이 톡 터지며 번진다.
    func tap(at point: CGPoint, color: UIColor, perfect: Bool) {
        flash(at: point, perfect: perfect)
        wash(at: point, color: color, to: perfect ? 4.4 : 3, alpha: perfect ? 0.7 : 0.4, life: 0.42)
        ripple(at: point, color: tint, to: perfect ? 4.6 : 3.2, alpha: perfect ? 0.95 : 0.5)
        drops(amount(perfect ? 8 + tier * 2 : 4), at: point, color: color, angles: 0...(2 * .pi), speed: 5...11)
        bonus(at: point, perfect: perfect)
    }

    /// 홀드 첫 부분: 손끝에 물감이 고인다.
    func holdStart(at point: CGPoint, color: UIColor, perfect: Bool) {
        flash(at: point, perfect: perfect)
        ripple(at: point, color: tint, to: perfect ? 4.4 : 3.2, alpha: perfect ? 0.95 : 0.5)
        wash(at: point, color: color, to: 3, alpha: perfect ? 0.55 : 0.35, life: 0.5)
        bonus(at: point, perfect: perfect)
    }

    /// 홀드를 누르는 동안: 손끝에서 빛이 일렁이고 작은 방울이 떠오른다.
    func holdTick(at point: CGPoint, color: UIColor) {
        let size = radius * .random(in: 3.4...4.8)
        add(.glow, light: true, at: point, color: color, size: size, to: size * 1.15,
            alpha: 0.55, life: 0.24)
        for index in 0..<amount(2) {
            add(.drop, at: CGPoint(x: point.x + radius * .random(in: -0.9...0.9), y: point.y),
                color: (index == 1 ? tint : color).mixed(with: .white, 0.25),
                size: radius * .random(in: 0.18...0.36), to: radius * 0.08, alpha: 0.9, life: 0.5,
                velocity: CGVector(dx: radius * .random(in: -1...1), dy: radius * .random(in: 3...6)))
        }
    }

    /// 홀드 끝: 물감이 위로 솟았다가 떨어진다.
    func holdEnd(at point: CGPoint, color: UIColor, perfect: Bool) {
        flash(at: point, perfect: perfect)
        wash(at: point, color: color, to: perfect ? 4.2 : 3, alpha: perfect ? 0.65 : 0.4, life: 0.45)
        add(.streak, light: true, at: CGPoint(x: point.x, y: point.y + radius * 1.6), color: color,
            size: radius * 2, to: radius * (perfect ? 7 : 4), alpha: perfect ? 0.8 : 0.45, life: 0.35,
            aspect: 0.28, rotation: .pi / 2, velocity: CGVector(dx: 0, dy: radius * 5))
        drops(amount(perfect ? 14 + tier * 2 : 6), at: point, color: color, angles: (.pi * 0.36)...(.pi * 0.64),
              speed: 8...(perfect ? 18 : 13), gravity: 30, life: 0.65)
        bonus(at: point, perfect: perfect)
    }

    /// 계단: 작은 물방울이 다음 칸 쪽으로 튄다. direction은 -1(왼쪽)·0(끝 칸)·1(오른쪽).
    func stair(at point: CGPoint, color: UIColor, direction: CGFloat, perfect: Bool) {
        ripple(at: point, color: tint, to: perfect ? 3 : 2.3, alpha: perfect ? 0.85 : 0.45, life: 0.24)
        let angles: ClosedRange<CGFloat> = direction == 0 ? (.pi * 0.15)...(.pi * 0.85)
            : direction > 0 ? (.pi * 0.06)...(.pi * 0.34) : (.pi * 0.66)...(.pi * 0.94)
        drops(amount(perfect ? 6 + tier : 3), at: point, color: color, angles: angles, speed: 8...14, life: 0.32)
    }

    /// 스와이프: 벚꽃잎이 민 방향으로 흩날린다.
    func swipe(at point: CGPoint, direction: CGFloat, perfect: Bool) {
        flash(at: point, perfect: perfect)
        add(.streak, light: true, at: CGPoint(x: point.x + direction * radius, y: point.y),
            color: NoteEffects.sakura, size: radius * 3, to: radius * (perfect ? 10 : 6) * growth,
            alpha: perfect ? 0.8 : 0.45, life: 0.35, aspect: 0.22,
            velocity: CGVector(dx: direction * radius * 8, dy: 0))
        // 벚꽃이 주인공이라 짝 색은 네 장에 한 장만 섞는다.
        for index in 0..<amount(perfect ? 16 + tier * 2 : 7) {
            petal(at: point, color: (index % 4 == 3 ? tint : NoteEffects.sakura).mixed(with: .white, .random(in: 0...0.5)),
                  velocity: CGVector(dx: direction * radius * .random(in: 6...32),
                                     dy: radius * .random(in: -1.5...7)),
                  gravity: 5, life: .random(in: 0.65...1.05))
        }
        bonus(at: point, perfect: perfect)
    }

    /// 투클릭·투홀드: 두 노트 사이를 금빛 선이 잇는다.
    func pair(from a: CGPoint, to b: CGPoint) {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > radius else { return }
        let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        // 빛줄기 그림은 양 끝이 흐려지므로 조금 길게 그린다.
        add(.streak, light: true, at: middle, color: NoteArt.pairGold, size: length * 0.9, to: length * 1.3,
            alpha: 1, life: 0.4, aspect: radius * 0.6 / length, rotation: atan2(b.y - a.y, b.x - a.x))
        for _ in 0..<amount(7) {
            let t = CGFloat.random(in: 0.1...0.9)
            add(.glow, light: true, at: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
                color: NoteArt.pairGold, size: radius * .random(in: 0.5...0.9), to: radius * 0.15,
                alpha: 1, life: 0.45, velocity: CGVector(dx: 0, dy: radius * .random(in: -3...5)))
        }
    }

    /// 인피니트 플라워를 한 번 두드림: 꽃잎이 떨어진다.
    func flowerTap(at point: CGPoint, color: UIColor) {
        for _ in 0..<amount(4) {
            petal(at: point, color: color.mixed(with: .white, .random(in: 0...0.5)),
                  velocity: CGVector(dx: radius * .random(in: -7...7), dy: radius * .random(in: 1...7)),
                  gravity: 14, life: 0.8)
        }
    }

    /// 인피니트 플라워 개화: 화면 가득 꽃잎이 퍼진다. 이 이펙트만 판정선을 벗어난다.
    func flowerBloom(at point: CGPoint, color: UIColor) {
        let colors = [color, tint, NoteArt.pairGold, .white]
        flash(at: point, perfect: true)
        for (index, tint) in colors.prefix(3).enumerated() {
            wash(at: point, color: tint, to: 11 - CGFloat(index) * 2.5, alpha: 0.4, life: 0.9)
        }
        for index in 0..<(sparse ? 36 : 54) {
            let angle = CGFloat.random(in: 0...(2 * .pi)), speed = radius * .random(in: 6...26)
            petal(at: point, color: colors[index % colors.count],
                  velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed + radius * 5),
                  gravity: 6, life: .random(in: 0.9...1.5), scale: 1.5)
        }
    }

    /// 플로잉의 흐름 노트: 가는 물결 하나만 남긴다.
    func flow(at point: CGPoint, color: UIColor) {
        ripple(at: point, color: color, to: 3, alpha: 0.7, life: 0.3)
    }

    /// 미스: 잿빛 물감이 아래로 흘러내린다.
    func miss(at point: CGPoint) {
        wash(at: point, color: NoteEffects.ash, to: 2.4, alpha: 0.4, life: 0.45)
        for _ in 0..<amount(4) {
            add(.drop, at: CGPoint(x: point.x + radius * .random(in: -0.8...0.8), y: point.y),
                color: NoteEffects.ash, size: radius * .random(in: 0.5...0.9), to: radius * 0.3,
                alpha: 0.7, life: .random(in: 0.45...0.7), aspect: 0.4, rotation: .pi / 2,
                velocity: CGVector(dx: 0, dy: -radius * .random(in: 0.5...2)), gravity: 9)
        }
    }

    // MARK: - 조각

    private static let sakura = UIColor(hex: 0xffa3cb)
    private static let ash = UIColor(hex: 0x9a9aa8)

    /// 색상환에서 옆에 있는 색. 노란 계열은 연두 대신 산호색 쪽으로 간다.
    private static func neighbour(of color: UIColor) -> UIColor {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let turned = hue < 0.2 ? hue - 0.12 : hue + 0.15
        return UIColor(hue: turned - floor(turned), saturation: max(saturation, 0.55), brightness: 1, alpha: 1)
    }

    private struct Piece {
        let sprite: SKSpriteNode
        let light: Bool
        var velocity: CGVector
        let gravity, spin, sway, phase: CGFloat
        let from, to, aspect, alpha, life: CGFloat
        var age: CGFloat = 0
    }

    private func amount(_ count: Int) -> Int {
        sparse || pieces.count > NoteEffects.busy ? (count + 1) / 2 : count
    }

    /// 퍼펙트에만 더해지는 흰 섬광
    private func flash(at point: CGPoint, perfect: Bool) {
        guard perfect else { return }
        add(.glow, light: true, at: point, color: .white, size: radius * 4.4 * growth, to: radius * 2.4,
            alpha: 0.9, life: 0.16)
    }

    /// 콤보가 쌓였을 때 퍼펙트에만 더해지는 것: 100콤보부터 바깥 물결, 200콤보부터 금빛 불티.
    /// 화면이 이미 붐비면 생략한다.
    private func bonus(at point: CGPoint, perfect: Bool) {
        guard perfect, tier >= 2, pieces.count < NoteEffects.busy else { return }
        ripple(at: point, color: theme, to: 5, alpha: 0.35, life: 0.5)
        guard tier >= 3 else { return }
        for _ in 0..<amount(4) {
            let angle = CGFloat.random(in: 0...(2 * .pi)), speed = radius * .random(in: 9...15)
            add(.glow, light: true, at: point, color: NoteArt.pairGold, size: radius * .random(in: 0.7...1.1),
                to: radius * 0.15, alpha: 1, life: .random(in: 0.4...0.6),
                velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed))
        }
    }

    /// 가장자리가 진한 수채화 얼룩
    private func wash(at point: CGPoint, color: UIColor, to size: CGFloat, alpha: CGFloat, life: CGFloat) {
        add(Bool.random() ? .blotA : .blotB, at: point, color: color, size: radius * 1.2, to: radius * size * growth,
            alpha: alpha, life: life, aspect: flat ? 0.5 : 1, rotation: flat ? 0 : .random(in: 0...(2 * .pi)))
    }

    private func ripple(at point: CGPoint, color: UIColor, to size: CGFloat, alpha: CGFloat, life: CGFloat = 0.36) {
        add(.ring, at: point, color: color.mixed(with: .white, 0.2), size: radius * 1.6,
            to: radius * size * growth * (flat ? 1.5 : 1), alpha: alpha, life: life,
            aspect: flat ? 0.4 : 1, rotation: flat ? 0 : .random(in: 0...(2 * .pi)))
    }

    private func drops(_ count: Int, at point: CGPoint, color: UIColor, angles: ClosedRange<CGFloat>,
                       speed: ClosedRange<CGFloat>, gravity: CGFloat = 16, life: CGFloat = 0.48) {
        // 세 방울에 하나는 짝 색
        for index in 0..<count {
            let angle = CGFloat.random(in: angles), speed = radius * .random(in: speed) * growth
            add(.drop, at: point, color: (index % 3 == 2 ? tint : color).mixed(with: .white, .random(in: 0...0.35)),
                size: radius * .random(in: 0.25...0.62) * growth, to: radius * 0.12, alpha: 0.95,
                life: life * .random(in: 0.75...1.1),
                velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed), gravity: gravity)
        }
    }

    private func petal(at point: CGPoint, color: UIColor, velocity: CGVector, gravity: CGFloat, life: CGFloat,
                       scale: CGFloat = 1) {
        let size = radius * .random(in: 0.6...1.05) * scale
        add(.petal, at: point, color: color, size: size, to: size * 0.75, alpha: 0.95, life: life,
            rotation: .random(in: 0...(2 * .pi)), velocity: velocity, gravity: gravity,
            spin: .random(in: -6...6), sway: radius * .random(in: 1...2.5))
    }

    /// size는 가로 길이, aspect는 가로에 대한 세로 비율. gravity는 초당 반지름 단위로 늘어나는 낙하 속도.
    private func add(_ art: Art, light: Bool = false, at point: CGPoint, color: UIColor, size: CGFloat, to: CGFloat,
                     alpha: CGFloat, life: CGFloat, aspect: CGFloat = 1, rotation: CGFloat = 0,
                     velocity: CGVector = .zero, gravity: CGFloat = 0, spin: CGFloat = 0, sway: CGFloat = 0) {
        guard pieces.count < NoteEffects.limit else { return }
        let sprite: SKSpriteNode
        if let reused = light ? freeLight.popLast() : freePaint.popLast() {
            sprite = reused
            sprite.isHidden = false
        } else {
            sprite = SKSpriteNode()
            sprite.colorBlendFactor = 1
            sprite.blendMode = light ? .add : .alpha
            (light ? lightLayer : paintLayer).addChild(sprite)
        }
        sprite.texture = NoteEffects.textures[art.rawValue]
        sprite.color = color
        sprite.position = point
        sprite.zRotation = rotation
        sprite.alpha = alpha
        sprite.size = CGSize(width: size, height: size * aspect)
        pieces.append(Piece(sprite: sprite, light: light, velocity: velocity, gravity: gravity * radius,
                            spin: spin, sway: sway, phase: .random(in: 0...(2 * .pi)),
                            from: size, to: to, aspect: aspect, alpha: alpha, life: life))
    }

    /// 매 프레임 조각을 움직인다.
    func step(_ dt: Double) {
        let dt = CGFloat(dt)
        // 공기 저항: 빠르게 튀어나와 금방 느려진다.
        let drag = exp(-3.2 * dt)
        var index = 0
        while index < pieces.count {
            pieces[index].age += dt
            let piece = pieces[index]
            guard piece.age < piece.life else {
                recycle(piece)
                pieces[index] = pieces[pieces.count - 1]
                pieces.removeLast()
                continue
            }
            pieces[index].velocity.dx *= drag
            pieces[index].velocity.dy = piece.velocity.dy * drag - piece.gravity * dt
            let velocity = pieces[index].velocity
            let sway = piece.sway == 0 ? 0 : piece.sway * cos(piece.phase + piece.age * 6)
            let sprite = piece.sprite
            sprite.position.x += (velocity.dx + sway) * dt
            sprite.position.y += velocity.dy * dt
            if piece.spin != 0 { sprite.zRotation += piece.spin * dt }
            let left = 1 - piece.age / piece.life
            let size = piece.from + (piece.to - piece.from) * (1 - left * left * left)
            sprite.size = CGSize(width: size, height: size * piece.aspect)
            sprite.alpha = piece.alpha * min(1, left * 1.6)
            index += 1
        }
    }

    func clear() {
        tier = 0
        pieces.forEach(recycle)
        pieces.removeAll(keepingCapacity: true)
    }

    private func recycle(_ piece: Piece) {
        piece.sprite.isHidden = true
        if piece.light { freeLight.append(piece.sprite) } else { freePaint.append(piece.sprite) }
    }

    // MARK: - 그림

    private enum Art: Int, CaseIterable { case drop, blotA, blotB, ring, petal, glow, streak }

    /// 모든 조각을 흰색으로 한 줄에 그려 둔 그림 한 장에서 칸만 잘라 쓴다. 색은 스프라이트가 입힌다.
    private static let textures: [SKTexture] = {
        let cell: CGFloat = 96
        let total = CGFloat(Art.allCases.count)
        let image = UIGraphicsImageRenderer(size: CGSize(width: cell * total, height: cell)).image { context in
            let cg = context.cgContext
            for art in Art.allCases {
                cg.saveGState()
                cg.translateBy(x: (CGFloat(art.rawValue) + 0.5) * cell, y: cell / 2)
                draw(art, cg, reach: cell / 2 - 3)
                cg.restoreGState()
            }
        }
        let sheet = SKTexture(image: image)
        return Art.allCases.map {
            SKTexture(rect: CGRect(x: CGFloat($0.rawValue) / total, y: 0, width: 1 / total, height: 1), in: sheet)
        }
    }()

    private static func draw(_ art: Art, _ cg: CGContext, reach: CGFloat) {
        func white(_ alpha: CGFloat) -> CGColor { UIColor.white.withAlphaComponent(alpha).cgColor }
        func radial(_ stops: [(CGFloat, CGFloat)]) {
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: stops.map { white($0.1) } as CFArray, locations: stops.map(\.0))!
            cg.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: reach,
                                  options: [])
        }
        switch art {
        case .drop:
            radial([(0, 0.75), (0.7, 0.85), (0.88, 1), (1, 0)])
        case .blotA, .blotB:
            // 물이 마르며 가장자리에 물감이 모인 얼룩
            let path = blot(reach: reach, waves: art == .blotA ? [(3, 0.06, 0.4), (7, 0.05, 2), (11, 0.03, 1)]
                                                              : [(4, 0.07, 1.7), (6, 0.05, 0.3), (13, 0.03, 2.6)])
            cg.saveGState()
            cg.addPath(path)
            cg.clip()
            radial([(0, 0.2), (0.55, 0.38), (1, 0.8)])
            cg.restoreGState()
            cg.addPath(path)
            cg.setStrokeColor(white(0.85))
            cg.setLineWidth(1.5)
            cg.strokePath()
        case .ring:
            // 붓으로 그린 듯 굵기가 다른 고리
            cg.addPath(blot(reach: reach, waves: [(3, 0.02, 1), (5, 0.02, 2)]))
            cg.addPath(blot(reach: reach * 0.86, waves: [(2, 0.05, 0.5), (5, 0.03, 2.4)]))
            cg.setFillColor(white(0.95))
            cg.fillPath(using: .evenOdd)
        case .petal:
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: reach))
            path.addQuadCurve(to: CGPoint(x: -reach * 0.22, y: -reach), controlPoint: CGPoint(x: -reach * 0.95, y: -reach * 0.3))
            path.addLine(to: CGPoint(x: 0, y: -reach * 0.72))
            path.addLine(to: CGPoint(x: reach * 0.22, y: -reach))
            path.addQuadCurve(to: CGPoint(x: 0, y: reach), controlPoint: CGPoint(x: reach * 0.95, y: -reach * 0.3))
            cg.addPath(path.cgPath)
            cg.setFillColor(white(0.85))
            cg.fillPath()
            cg.addPath(path.cgPath)
            cg.setStrokeColor(white(1))
            cg.setLineWidth(2)
            cg.strokePath()
        case .glow:
            radial([(0, 1), (0.25, 0.6), (0.6, 0.15), (1, 0)])
        case .streak:
            // 양 끝이 사라지는 빛줄기. 칸을 가로로 꽉 채운다.
            cg.saveGState()
            cg.scaleBy(x: 1, y: 0.8)
            radial([(0, 1), (0.3, 0.7), (0.7, 0.2), (1, 0)])
            cg.restoreGState()
        }
    }

    /// 물결을 겹쳐 찌그러뜨린 원. waves는 (굴곡 수, 깊이, 시작 각도).
    private static func blot(reach: CGFloat, waves: [(CGFloat, CGFloat, CGFloat)]) -> CGPath {
        let depth = waves.reduce(0) { $0 + $1.1 }
        let path = CGMutablePath()
        for step in 0..<96 {
            let angle = CGFloat(step) / 96 * 2 * .pi
            let r = reach * (1 - depth + waves.reduce(0) { $0 + $1.1 * sin(angle * $1.0 + $1.2) })
            let point = CGPoint(x: cos(angle) * r, y: sin(angle) * r)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
