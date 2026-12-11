import UIKit
import SpriteKit

/// 특수 노트 그림
enum NoteArt {
    /// 투클릭·투홀드를 빛나게 하는 색
    static let pairGold = UIColor(hex: 0xffe08a)

    /// 스와이프 사쿠라: 끝이 갈라진 벚꽃잎 다섯 장과 방향 화살표
    static func sakura(radius: CGFloat, direction: Note.Direction) -> SKTexture {
        let side = radius * 4
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let cg = context.cgContext
            cg.translateBy(x: side / 2, y: side / 2)
            cg.setShadow(offset: .zero, blur: radius * 0.8, color: UIColor(hex: 0xff8fc4).cgColor)
            petals(cg, count: 5, reach: radius * 1.6, fill: UIColor(hex: 0xffb7d5), notched: true)
            cg.setShadow(offset: .zero, blur: 0, color: nil)

            // 화살표 두 개
            let sign: CGFloat = direction == .right ? 1 : -1
            let arrow = UIBezierPath()
            for shift in [-0.3, 0.3] {
                let x = radius * CGFloat(shift)
                arrow.move(to: CGPoint(x: x - sign * radius * 0.22, y: -radius * 0.45))
                arrow.addLine(to: CGPoint(x: x + sign * radius * 0.22, y: 0))
                arrow.addLine(to: CGPoint(x: x - sign * radius * 0.22, y: radius * 0.45))
            }
            arrow.lineWidth = 5
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            UIColor(hex: 0x8a1f52).setStroke()
            arrow.stroke()
        }
        return SKTexture(image: image)
    }

    /// 인피니트 플라워: 여러 겹의 큰 꽃
    static func flower(radius: CGFloat, color: UIColor) -> SKTexture {
        let side = radius * 4.6
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let cg = context.cgContext
            cg.translateBy(x: side / 2, y: side / 2)
            cg.setShadow(offset: .zero, blur: radius * 0.8, color: color.cgColor)
            petals(cg, count: 8, reach: radius * 2.1, fill: color.withAlphaComponent(0.85), notched: false)
            cg.setShadow(offset: .zero, blur: 0, color: nil)
            cg.rotate(by: .pi / 8)
            petals(cg, count: 8, reach: radius * 1.5, fill: UIColor.white.withAlphaComponent(0.7), notched: false)
            Theme.ink.setFill()
            cg.fillEllipse(in: CGRect(x: -radius * 0.75, y: -radius * 0.75,
                                      width: radius * 1.5, height: radius * 1.5))
        }
        return SKTexture(image: image)
    }

    private static func petals(_ cg: CGContext, count: Int, reach: CGFloat, fill: UIColor, notched: Bool) {
        for index in 0..<count {
            cg.saveGState()
            cg.rotate(by: CGFloat(index) * 2 * .pi / CGFloat(count))
            let path = UIBezierPath()
            path.move(to: .zero)
            if notched {
                path.addQuadCurve(to: CGPoint(x: -reach * 0.18, y: -reach),
                                  controlPoint: CGPoint(x: -reach * 0.62, y: -reach * 0.65))
                path.addLine(to: CGPoint(x: 0, y: -reach * 0.84))
                path.addLine(to: CGPoint(x: reach * 0.18, y: -reach))
                path.addQuadCurve(to: .zero, controlPoint: CGPoint(x: reach * 0.62, y: -reach * 0.65))
            } else {
                path.addQuadCurve(to: CGPoint(x: 0, y: -reach),
                                  controlPoint: CGPoint(x: -reach * 0.55, y: -reach * 0.6))
                path.addQuadCurve(to: .zero, controlPoint: CGPoint(x: reach * 0.55, y: -reach * 0.6))
            }
            fill.setFill()
            path.fill()
            UIColor.white.withAlphaComponent(0.8).setStroke()
            path.lineWidth = 1.5
            path.stroke()
            cg.restoreGState()
        }
    }
}
