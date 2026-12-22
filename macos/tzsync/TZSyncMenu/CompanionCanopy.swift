import Cocoa

extension Artist {
    func owl() {
        let plum = 0x9073cf, lilac = 0xc1abff
        let lift: CGFloat = [0, 5, 10, 16][phase]
        for d: CGFloat in [-1, 1] {
            let wing: [(CGFloat, CGFloat)] = [(22+d*11, 20), (22+d*17, 27 - (frame.trick ? lift*0.18 : lift))]
            line(wing, ink, 9)
            line(wing, plum, 5)
        }
        dot(22, 19, 31, 28, plum, ink)
        dot(22, 25, 18, 13, lilac)
        for d: CGFloat in [-1, 1] {
            let x = 22 + d*7
            let tuft = [(x-d*3, CGFloat(9)), (x+d*6, 5), (x+d*5, 13)]
            line(tuft, ink, 5)
            line(tuft, plum, 2)
            dot(x, 16, 14, 15, milk)
            if pose == .blink || (frame.trick && d > 0 && phase == 3) {
                line([(x-3,16), (x,17), (x+3,16)], ink, 2.4)
            } else {
                let glance: CGFloat = frame.trick ? 0 : [0,-1.5,1.5,0][phase]
                let pupil: CGFloat = !frame.trick && phase == 3 ? 9 : 7.4
                dot(x+glance, 16, pupil, pupil+1, ink)
                dot(x+glance+1.2, 14.8, 2.7, 2.7, milk)
            }
            dot(x+d*2, 22, 4.5, 2.4, pink)
            dot(22+d*6, 32, 6, 4, orange, ink)
        }
        let beak = CGMutablePath()
        beak.addLines(between: [CGPoint(x:18.5,y:21), CGPoint(x:22,y:19), CGPoint(x:25.5,y:21),
                                CGPoint(x:22,y:!frame.trick && phase == 3 ? 27 : 25)])
        beak.closeSubpath()
        paint(beak, gold, ink, 1.7)
        if frame.trick && phase > 0 {
            // The mortarboard settles and the tassel swings outward.
            let y: CGFloat = [0, 2, 4, 6][phase]
            let cap = CGMutablePath()
            cap.addLines(between: [CGPoint(x: 6,y:y+2), CGPoint(x:22,y:max(3,y-3)),
                                   CGPoint(x:38,y:y+2), CGPoint(x:22,y:y+7)])
            cap.closeSubpath()
            paint(cap, 0x394973, ink)
            let x = 34 + CGFloat(phase)*1.8
            let cord = [(CGFloat(27),y+2), (35,y+3), (x,y+9)]
            line(cord, ink, 4)
            line(cord, gold, 2)
            dot(x, y+10, 4.4, 6, gold, ink)
        }
    }
}
