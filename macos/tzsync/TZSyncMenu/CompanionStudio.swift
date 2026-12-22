import Cocoa

extension Artist {
    func hamster() {
        let biscuit = 0xe89b56, vanilla = 0xffe6bd
        let cheeks: CGFloat = frame.trick ? CGFloat(phase) * 1.4 : 0
        for d: CGFloat in [-1, 1] {
            dot(22 + d*9.5, 9, 11, 11, biscuit, ink)
            dot(22 + d*9.5, 9, 6.5, 6.5, pink)
        }
        dot(22, 19, 28+cheeks, 26, biscuit, ink)
        for d: CGFloat in [-1,1] {
            dot(22 + d*(7+cheeks/3), 23.6, 13.8+cheeks, 15, vanilla, ink)
        }
        dot(22, 21, 27+cheeks, 19.5, vanilla)
        dot(22, 12, 8, 10, vanilla)
        eyes(22, 16.5, gap: 5.7, wink: frame.trick && phase == 3)
        dot(22, 20, 4.5, 3, ink)
        line([(18,22),(19.8,23.5),(22,22),(24.2,23.5),(26,22)], ink, 1.8)
        if frame.trick {
            // The seed disappears into two increasingly full cheek pouches.
            let y: CGFloat = [28.5, 27, 26, 25][phase]
            if phase < 3 {
                let seed = CGMutablePath()
                seed.move(to: .init(x: 22, y: y-5))
                seed.addCurve(to: .init(x: 22, y: y+5), control1: .init(x: 26,y:y-2), control2: .init(x: 28,y:y+5))
                seed.addCurve(to: .init(x: 22, y: y-5), control1: .init(x: 16,y:y+5), control2: .init(x: 18,y:y-2))
                paint(seed, 0x726073, ink)
                line([(21,y-1),(21,y+3)], milk, 1.6)
            } else { sparkle(38, 8, radius: 4) }
            for d: CGFloat in [-1,1] { dot(22+d*(phase==3 ? 9 : 5), y+1, 6.4, 6.4, pink, ink) }
            return
        }
        // Lift with the paws, keeping the grips aligned through each pose.
        for d: CGFloat in [-1,1] {
            let y: CGFloat = [27, 22, 14, 8][phase]
            let x = 22 + d*14
            let arm: [(CGFloat,CGFloat)] = [(22 + d*10, 26), (x,y)]
            line(arm, ink, 6.5); line(arm, biscuit, 3)
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.rotate(by: d * [0.28, 0.1, -0.18, -0.03][phase])
            line([(-5,0),(5,0)], ink, 4); line([(-5,0),(5,0)], 0xd8e5f9, 1.8)
            for side: CGFloat in [-5,5] {
                let plate = CGPath(roundedRect: CGRect(x:side-1.95, y:-4.7, width:3.9, height:9.4),
                                   cornerWidth:1.7,cornerHeight:1.7,transform:nil)
                paint(plate, 0x609eff, ink, 1.7)
            }
            dot(0, 0.6, 5.5, 5.5, pink, ink)
            ctx.restoreGState()
        }
    }

    func magicCat() {
        let coat = 0x47405e
        let head = CGMutablePath()
        head.move(to: .init(x:3,y:18))
        head.addLine(to: .init(x:4,y:5))
        head.addLine(to: .init(x:12,y:10))
        head.addQuadCurve(to: .init(x:24,y:10), control: .init(x:18,y:8))
        head.addLine(to: .init(x:32,y:5))
        head.addLine(to: .init(x:33,y:18))
        head.addCurve(to: .init(x:18,y:32), control1: .init(x:36,y:28),control2: .init(x:27,y:32))
        head.addCurve(to: .init(x:3,y:18), control1: .init(x:9,y:32),control2: .init(x:0,y:28))
        head.closeSubpath()
        paint(head, coat, ink, 2.3)
        line([(6,13),(6,9),(9,12)],pink)
        line([(27,12),(30,9),(30,13)],pink)
        for d: CGFloat in [-1,1] {
            let x = 18 + d*6.6
            if pose == .blink || (pose == .cheer && d > 0) {
                line([(x-2.6,20),(x,18),(x+2.6,20)],gold,2.3)
            } else {
                dot(x, 18.5, 7.5, 8.3, 0xffeb7d, ink)
                dot(x+CGFloat(phase)*0.4, 18.5, 3.5, 6.4, ink)
                dot(x+1.3, 17, 1.6, 1.6, milk)
            }
        }
        dot(18, 22, 3.8, 2.8, pink)
        line([(14.5,24.5),(16,25.5),(18,24),(20,25.5),(21.5,24.5)], milk, 1.6)
        if frame.trick {
            // Conjure a crescent between the ears, then a companion star.
            let y: CGFloat = [10,9,8,7][phase]
            let w = 6 + CGFloat(phase)*1.3
            dot(18,y,w,w,0xffde78,ink)
            dot(19.8,y-1,w*0.77,w*0.77,coat)
            if phase > 0 { sparkle(38, 18-CGFloat(phase)*2, radius: 2+CGFloat(phase),fill:0xaff6ff) }
        } else {
            let tip: CGFloat = [23, 18, 12, 7][phase]
            line([(28,30),(37,tip)], ink, 5)
            line([(28,30),(37,tip)], 0xd19cff, 2.5)
            dot(28,29,8,7,milk,ink)
            sparkle(37,tip,radius:phase==3 ? 5.2 : 4)
            if phase == 3 { sparkle(19,7,radius:4.6,fill:0xe8cbff) }
        }
    }

    func catToy() {
        if frame.trick {
            // One paw flicks the ball into the air. The seams rotate with it.
            let x: CGFloat = [35,32,34,36][phase]
            let y: CGFloat = [28,24,16,9][phase]
            let pawY: CGFloat = [30,28,24,21][phase]
            let paw: [(CGFloat,CGFloat)] = [(24,29),(30,pawY)]
            line(paw,ink,9);line(paw,milk,5.2)
            ctx.translateBy(x:x,y:y)
            ctx.rotate(by:CGFloat(phase)*0.81)
            dot(0,0,13,13,0xff73a6,ink)
            line([(-4,2),(-1,-1),(4,-3)], 0xffebc9,1.6)
            line([(-2,4),(1,1),(4,0)], 0xb52864,1.6)
        } else if phase > 0 {
            let x: CGFloat = [0,29,24,19][phase]
            let y: CGFloat = [0,29,28,27][phase]
            ctx.translateBy(x:x,y:y)
            ctx.rotate(by: [0,-0.12,0.09,0][phase])
            let fin = CGMutablePath()
            fin.addLines(between:[.init(x:4,y:0),.init(x:11,y:-5),.init(x:11,y:5)])
            fin.closeSubpath()
            paint(fin,0x42b7df,ink)
            dot(0,0,16,9.5,0x83deff,ink)
            dot(-4,0,2.8,2.8,ink)
            line([(0,-2),(1,0),(0,2)],0x278abe,1.5)
        }
    }
}
