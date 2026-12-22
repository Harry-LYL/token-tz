import Cocoa

extension Artist {
    func penguin() {
        let plumage = 0x44618c, fish = 0x4fe4cd
        let skate = frame.trick ? 0 : CGFloat(phase)
        // Balance on one foot, with the opposite wing stretched out.
        for d: CGFloat in [-1, 1] {
            let x = 22 + 6*d + (d < 0 ? -skate*1.75 : 0)
            let y = 30.5 - (d < 0 ? 1.7*skate : 0)
            dot(x, y, 9, 5, orange, ink)
            let dy = d < 0 ? skate*2 : skate*5
            let wing = [(22+d*10, CGFloat(19)), (22+d*17, 23-dy)]
            line(wing, ink, 8)
            line(wing, plumage, 4)
        }
        dot(22, 16, 28, 27, plumage, ink)
        dot(17, 17, 12, 16, milk)
        dot(27, 17, 12, 16, milk)
        dot(22, 22, 20, 12, milk)
        eyes(22, 15, gap: 5.5)
        dot(22, 20, 6.5, 4, orange, ink)
        if frame.trick && phase > 0 {
            // A sardine peeks up from below and lands in the beak.
            let x: CGFloat = [0, 32, 29, 25][phase]
            let y: CGFloat = [0, 30, 26, 22][phase]
            let tail = CGMutablePath()
            tail.addLines(between: [.init(x:x+4, y:y), .init(x:x+9, y:y-3.5), .init(x:x+9, y:y+3.5)])
            tail.closeSubpath()
            paint(tail, fish, ink, 1.8)
            dot(x, y, 11, 7, fish, ink)
            dot(x-2, y-0.5, 2, 2, ink)
        } else if skate > 0 {
            line([(16-skate*4, 32), (20, 32)], 0x58b7ed, 2)
            if phase == 3 { sparkle(8, 8, radius: 4.5, fill: 0x90ecff) }
        }
    }

    func otter() {
        let fur = 0xb97950, cream = 0xffdba9
        for d: CGFloat in [-1, 1] {
            dot(22+12*d, 10, 10, 10, fur, ink)
            dot(22+12*d, 10, 5, 5, 0x824331)
        }
        dot(22, 17, 31, 26, fur, ink)
        dot(22, 21, 24, 15, cream)
        eyes(22, 14, gap: 6.5)
        dot(22, 18, 6.5, 4, ink)
        line([(18, 21), (20, 22), (22, 20), (24, 22), (26, 21)], ink, 1.7)
        for d: CGFloat in [-1, 1] {
            line([(22+d*11, 19), (22+d*18, 17)], ink, 1.6)
            line([(22+d*11, 21), (22+d*17, 22)], ink, 1.6)
        }

        let p = CGFloat(phase)
        if !frame.trick {
            // Bring a scallop up to the chin, keeping the ribs inside the fan.
            let y = 30-p*1.3
            let fan = CGMutablePath()
            fan.move(to: .init(x: 19, y: y+4))
            fan.addLine(to: .init(x: 13, y: y-2))
            for x: CGFloat in [13, 19, 25] {
                fan.addQuadCurve(to: .init(x:x+6, y:y-2), control: .init(x:x+3, y:y-(x == 19 ? 10 : 9)))
            }
            fan.addLine(to: .init(x: 25, y: y+4))
            fan.closeSubpath()
            paint(fan, 0xff9bb6, ink)
            for d: CGFloat in [-1, 1] { line([(22+d, y+2), (22+d*3.5, y-2)], 0xc34f73, 1.5) }
        }
        for d: CGFloat in [-1, 1] {
            let dx = frame.trick ? 11-p*1.5 : 11.5-p*0.55
            let y = frame.trick ? 29-p*5 : 29-p*0.9
            let paw = [(22+d*11, CGFloat(28)), (22+d*dx, y)]
            line(paw, ink, frame.trick ? 10 : 8)
            line(paw, fur, frame.trick ? 6 : 4.5)
            if frame.trick && phase == 3 { dot(22+d*dx, y, 4, 3.5, pink) }
        }
    }
}
