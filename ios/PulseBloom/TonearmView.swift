import UIKit

/// 축음기 바늘. 뷰의 가운데가 회전축이고, 팔은 아래로 뻗는다.
/// 받침은 제자리에 있고 팔만 움직인다. `swing`으로 돌리고 `lift`로 들었다 내린다.
final class TonearmView: UIView {
    private let reach: CGFloat
    private let base: UIImageView
    private let arm: UIImageView

    /// 똑바로 아래에서 디스크 안쪽(시계 방향)으로 돈 각도
    var swing: CGFloat = 0 {
        didSet { pose() }
    }
    /// 판에서 들린 높이. 0이면 바늘이 홈에 닿아 있다.
    var lift: CGFloat = 0 {
        didSet { pose() }
    }

    /// - Parameter reach: 회전축에서 바늘 끝까지의 길이
    init(reach: CGFloat, theme: SongTheme) {
        self.reach = reach
        let size = CGSize(width: 120, height: reach * 2 + 24)
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        base = UIImageView(image: UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image {
            Self.drawBase(in: $0.cgContext, at: CGPoint(x: 32, y: 32))
        })
        arm = UIImageView(image: UIGraphicsImageRenderer(size: size).image {
            $0.cgContext.translateBy(x: middle.x, y: middle.y)
            Self.drawArm(in: $0.cgContext, reach: reach, theme: theme)
        })
        super.init(frame: CGRect(origin: .zero, size: size))
        isUserInteractionEnabled = false
        base.center = middle
        arm.center = middle
        addSubview(base)
        addSubview(arm)
        for part in [base, arm] {
            part.layer.shadowColor = Theme.ink.cgColor
            part.layer.shadowOpacity = 0.16
            part.layer.shadowRadius = 4
            part.layer.shadowOffset = CGSize(width: -2, height: 4)
        }
        pose()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 바늘 끝의 자리
    func tip(in view: UIView) -> CGPoint {
        convert(CGPoint(x: bounds.midX - reach * sin(swing), y: bounds.midY + reach * cos(swing)), to: view)
    }

    /// 들린 만큼 커 보이고, 그림자는 멀고 흐려진다.
    private func pose() {
        arm.transform = CGAffineTransform(rotationAngle: swing).scaledBy(x: 1 + lift * 0.06, y: 1 + lift * 0.06)
        arm.layer.shadowOffset = CGSize(width: -2 - 9 * lift, height: 3 + 15 * lift)
        arm.layer.shadowRadius = 2.5 + 6 * lift
        arm.layer.shadowOpacity = Float(0.22 - 0.08 * lift)
    }

    /// 도는 판의 홈을 따라 바늘이 잘게 흔들린다.
    func ride(for duration: TimeInterval) {
        let sway = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        let frames = 60
        sway.values = (0...frames).map { index -> CGFloat in
            let at = CGFloat(index) / CGFloat(frames)
            return sin(at * CGFloat(duration) * 11) * 0.011 * (1 - at)
        }
        sway.isAdditive = true
        sway.duration = duration
        arm.layer.add(sway, forKey: "ride")
    }

    // MARK: - 그림 (디스크와 같은 종이와 물감)

    private static let wood = UIColor(hex: 0xd9c5b2)

    private static func oval(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
               transform: nil)
    }

    private static func slab(_ rect: CGRect, _ corner: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    /// 오려 낸 종이 한 장. `stains`를 주면 그 안에만 물감이 번진다.
    private static func sheet(_ cg: CGContext, _ shape: CGPath, _ color: UIColor,
                              stains: [(center: CGPoint, radius: CGFloat, color: UIColor)] = [],
                              random: inout Watercolor.Random) {
        cg.saveGState()
        cg.addPath(shape)
        cg.clip()
        color.setFill()
        cg.fill(shape.boundingBox)
        for stain in stains {
            Watercolor.blot(center: stain.center, radius: stain.radius, color: stain.color, in: cg,
                            random: &random, layers: 18, opacity: 0.055)
        }
        Watercolor.drawGrain(in: cg, rect: shape.boundingBox, dark: true)
        cg.restoreGState()
        cg.addPath(shape)
        cg.setStrokeColor(Theme.ink.withAlphaComponent(0.2).cgColor)
        cg.setLineWidth(1)
        cg.strokePath()
    }

    private static func drawBase(in cg: CGContext, at center: CGPoint) {
        var random = Watercolor.Random("tonearm-base")
        sheet(cg, oval(center, 25), wood, random: &random)
        sheet(cg, oval(center, 19), Watercolor.paperDeep, random: &random)
    }

    /// 회전축이 원점. 뒤쪽 추 → 휜 팔 → 둥근 머리 → 바늘.
    private static func drawArm(in cg: CGContext, reach: CGFloat, theme: SongTheme) {
        var random = Watercolor.Random("tonearm")
        let first = theme.accent.mixed(with: theme.top, 0.25), second = Watercolor.secondPigment(theme)

        // 추
        sheet(cg, slab(CGRect(x: -10, y: -42, width: 20, height: 22), 6), wood, random: &random)

        // 팔: 종이 띠에 물감이 두 군데 번졌다.
        let neck = CGPoint(x: -3, y: reach - 44)
        let line = CGMutablePath()
        line.move(to: CGPoint(x: 0, y: -24))
        line.addLine(to: .zero)
        line.addCurve(to: neck, control1: CGPoint(x: 17, y: neck.y * 0.38), control2: CGPoint(x: -15, y: neck.y * 0.66))
        let band = line.copy(strokingWithWidth: 9, lineCap: .round, lineJoin: .round, miterLimit: 1)
        sheet(cg, band, Watercolor.paper,
              stains: [(CGPoint(x: 4, y: neck.y * 0.3), 26, first), (CGPoint(x: -2, y: neck.y * 0.82), 30, second)],
              random: &random)

        cg.saveGState()
        cg.translateBy(x: 0, y: reach)
        cg.rotate(by: -0.09)
        // 바늘: 붓끝처럼 뾰족한 먹선
        let needle = CGMutablePath()
        needle.move(to: .zero)
        needle.addQuadCurve(to: CGPoint(x: -3, y: -17), control: CGPoint(x: -1.2, y: -8))
        needle.addLine(to: CGPoint(x: 3, y: -17))
        needle.addQuadCurve(to: .zero, control: CGPoint(x: 1.2, y: -8))
        cg.addPath(needle)
        cg.setFillColor(Theme.ink.withAlphaComponent(0.85).cgColor)
        cg.fillPath()

        // 머리: 곡 커버처럼 흰 종이 테를 두른 물감 동그라미
        let head = CGPoint(x: 0, y: -30)
        sheet(cg, oval(head, 17), Watercolor.paper, random: &random)
        sheet(cg, oval(head, 13.5), Watercolor.paper,
              stains: [(CGPoint(x: -5, y: head.y - 4), 11, first), (CGPoint(x: 6, y: head.y + 5), 10, second)],
              random: &random)
        sheet(cg, oval(head, 3), Watercolor.paper, random: &random)
        cg.restoreGState()

        // 회전축 덮개
        sheet(cg, oval(.zero, 12), Watercolor.paper, random: &random)
        cg.addPath(oval(.zero, 2.6))
        cg.setFillColor(Theme.ink.withAlphaComponent(0.7).cgColor)
        cg.fillPath()
    }
}
