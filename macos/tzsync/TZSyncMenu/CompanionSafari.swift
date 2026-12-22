import Cocoa

extension Artist {

    func fox() {
        let red = 0xfa7337
        let cuddle = frame.trick && phase > 0
        // Swing the brush from the root. When sleepy, wrap it over the chin.
        func brush(_ angle: CGFloat) {
            ctx.saveGState()
            ctx.translateBy(x: cuddle ? 29 : 25, y: cuddle ? 32 : 29)
            if cuddle { ctx.scaleBy(x: 0.95, y: 0.74) }
            ctx.rotate(by: angle)
            let tail = CGMutablePath()
            tail.move(to: .zero)
            tail.addCurve(to: .init(x: 11, y: -23), control1: .init(x: 0, y: -16),
                          control2: .init(x: 16, y: -12))
            tail.addCurve(to: .zero, control1: .init(x: 22, y: -16),
                          control2: .init(x: 17, y: 3))
            tail.closeSubpath()
            paint(tail, red)
            ctx.saveGState()
            ctx.addPath(tail)
            ctx.clip()
            let tip = CGMutablePath()
            tip.addLines(between: [.init(x: 0, y: -25), .init(x: 0, y: -13),
                                   .init(x: 10, y: -10), .init(x: 12, y: -13),
                                   .init(x: 15, y: -10), .init(x: 23, y: -14),
                                   .init(x: 23, y: -25)])
            paint(tip, milk)
            ctx.restoreGState()
            paint(tail, nil, ink)
            ctx.restoreGState()
        }
        if !cuddle { brush([-0.09, -0.32, 0.07, -0.4][phase]) }
        let face = CGMutablePath()
        face.move(to: .init(x: 17, y: 32))
        face.addCurve(to: .init(x: 2, y: 20), control1: .init(x: 12, y: 32),
                      control2: .init(x: 2, y: 25))
        face.addLine(to: .init(x: 4, y: 3))
        face.addLine(to: .init(x: 13, y: 10))
        face.addQuadCurve(to: .init(x: 21, y: 10), control: .init(x: 17, y: 8))
        face.addLine(to: .init(x: 30, y: 3))
        face.addLine(to: .init(x: 32, y: 20))
        face.addCurve(to: .init(x: 17, y: 32), control1: .init(x: 32, y: 25),
                      control2: .init(x: 22, y: 32))
        paint(face, red)
        ctx.saveGState()
        ctx.addPath(face)
        ctx.clip()
        for d: CGFloat in [-1, 1] {
            dot(17+d*14, 29, 30, 19, milk)
            line([(17+d*10, 13), (17+d*11.5, 8), (17+d*8, 11)], ink, 2.2)
        }
        ctx.restoreGState()
        paint(face, nil, ink)
        eyes(17, 18, gap: 6.6, sleepy: cuddle && phase > 1, wink: !cuddle && phase == 3)
        dot(17, 24, 5.8, 4.3, ink)
        if cuddle {
            brush([0, -0.9, -1.63, -1.92][phase])
            if phase == 3 { sparkle(37, 8, radius: 4.5, fill: 0xbfe3ff) }
        }
    }
}
