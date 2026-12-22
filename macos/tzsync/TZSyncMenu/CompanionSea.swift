import Cocoa

extension Artist {
    private var wave: CGFloat { CGFloat(phase) }

    func whale() {
        let blue = 0x60baff, water = 0x66e8ff
        let lift = frame.trick ? wave * 3 : wave * 1.4
        let fork = 21 - lift
        // The two flukes and back share a contour so the tail can flex at its base.
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 2.5, y: 22))
        body.addCurve(to: CGPoint(x: 28, y: 17), control1: CGPoint(x: 3, y: 9),
                      control2: CGPoint(x: 21, y: 7))
        body.addQuadCurve(to: CGPoint(x: 34, y: fork+2), control: CGPoint(x: 33, y: 24))
        body.addQuadCurve(to: CGPoint(x: 29, y: fork-6), control: CGPoint(x: 28, y: fork))
        body.addQuadCurve(to: CGPoint(x: 36, y: fork-2), control: CGPoint(x: 34, y: fork-6))
        body.addQuadCurve(to: CGPoint(x: 42, y: fork-6), control: CGPoint(x: 38, y: fork-6))
        body.addQuadCurve(to: CGPoint(x: 38, y: fork+3), control: CGPoint(x: 43, y: fork))
        body.addCurve(to: CGPoint(x: 17, y: 33), control1: CGPoint(x: 37, y: 32),
                      control2: CGPoint(x: 26, y: 33))
        body.addQuadCurve(to: CGPoint(x: 2.5, y: 22), control: CGPoint(x: 2, y: 33))
        body.closeSubpath()
        paint(body, blue, ink)
        dot(16, 28.5, 19, 6.5, 0xd6f9ff)
        eyes(15, 21, gap: 6)
        line([(13, 25), (15, 26.5), (17, 25)], ink, 1.8)
        line([(27, 25), (30, 27-wave)], 0x267fcb, 3)
        if frame.trick {
            if wave > 0 {
                let x = 4 + wave, y = 18 - wave * 3
                dot(x, y, 3 + wave*1.7, 3 + wave*1.7, water, ink)
                dot(x-1, y-1, 2, 2, milk)
                if wave == 3 { dot(16, 5, 4, 4, water, ink) }
            }
        } else if wave > 0 {
            let spray = CGMutablePath()
            for d: CGFloat in [-1, 1] {
                spray.move(to: CGPoint(x: 15, y: 11))
                spray.addQuadCurve(to: CGPoint(x: 15 + d*wave*2.8, y: 11-wave*1.5),
                                   control: CGPoint(x: 15 + d*wave, y: 11-wave*3.4))
            }
            paint(spray, nil, ink, 5)
            paint(spray, nil, water, 2.3)
            if wave == 3 {
                for x: CGFloat in [3, 27] { dot(x, 10, 3, 3.5, water, ink) }
            }
        }
    }

    func seal() {
        let snow = 0xfffcf4, ice = 0xb3dbea
        let top: CGFloat = frame.trick ? 7 : 13
        for d: CGFloat in [-1, 1] {
            let raise: CGFloat = frame.trick && d > 0 ? wave * 5.5 : wave
            let paw = [(22 + d*11, CGFloat(27)), (22 + d*17, 29-raise)]
            line(paw, ink, 9)
            line(paw, ice, 5)
        }
        dot(22, (top+33)/2, 31, 33-top, snow, ink)
        let y = (top+33)/2-2
        eyes(22, y, gap: 7, wink: frame.trick && wave >= 2)
        for d: CGFloat in [-1, 1] {
            line([(22+d*10, y+4), (22+d*15, y+3)], ink, 1.5)
            line([(22+d*10, y+6), (22+d*14, y+7)], ink, 1.5)
        }
        dot(22, y+1, 5, 3.5, ink)
        line([(18, y+5), (20, y+6), (22, y+4), (24, y+6), (26, y+5)], ink, 1.8)
        if frame.trick {
            if wave >= 2 {
                let size = (wave-1)*1.5
                line([(38-size, 7), (38+size, 7)], ink, 4)
                line([(38, 7-size), (38, 7+size)], ink, 4)
                line([(38-size, 7), (38+size, 7)], gold)
                line([(38, 7-size), (38, 7+size)], gold)
            }
            return
        }
        // Roll the beach ball across the top of the head, turning its stripes.
        let dx: CGFloat = pose == .turn ? -9 : pose == .perk ? 1 : pose == .cheer ? 10 : -4
        ctx.saveGState()
        ctx.translateBy(x: 22+dx, y: 7.55 + dx*dx*0.029)
        ctx.rotate(by: dx*0.14)
        dot(0, 0, 11, 11, 0xff5871, ink)
        line([(-4, 0), (4, 0)], gold, 3.7)
        dot(0, 0, 4, 4, 0x3fc5e8)
        dot(-2, -3, 2, 2, milk)
        ctx.restoreGState()
    }
}
