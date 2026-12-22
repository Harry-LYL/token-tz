import Cocoa

extension Artist {
    func panda() {
        let fur = 0x47394c
        let peek = frame.trick && pose == .cheer
        for d: CGFloat in [-1, 1] {
            dot(22 + d*11, 9, 12, 12, fur, ink)
            dot(22 + d*11, 9, 6.5, 6.5, 0x957383)
        }
        dot(22, 19.5, 33, 26, 0xfffdf5, ink)
        for d: CGFloat in [-1, 1] {
            let x = 22 + d*7
            ctx.saveGState()
            ctx.translateBy(x: x, y: 18)
            ctx.rotate(by: -d*0.52)
            dot(0, 0, 8.3, 11, ink)
            ctx.restoreGState()
            if pose == .blink || (pose == .cheer && !peek) {
                line([(x-2.1,18), (x, pose == .blink ? 19 : 16.5), (x+2.1,18)], milk, 1.8)
            } else {
                dot(x - d*0.8, 17, 3.4, 3.4, 0xffffff)
            }
            dot(x+d*2, 23.8, 4.6, 2.5, pink)
        }
        dot(22, 21, 4.3, 3, ink)
        if pose == .perk && !frame.trick {
            dot(22, 25, 4.4, 4.4, pink, ink)
        } else {
            line([(19.5,24), (22,25.5), (24.5,24)], ink, 1.8)
        }

        if frame.trick {
            // Raise both paws, then peek through on one side.
            for d: CGFloat in [-1, 1] {
                let raised = pose == .perk || (peek && d < 0)
                let x = 22 + d * (raised ? 7.5 : 10)
                let y: CGFloat = raised ? 18 : pose == .turn ? 25 : 29
                let arm = [(x,y), (22 + d*10, CGFloat(29))]
                line(arm, ink, 12)
                line(arm, fur, 8.5)
                dot(x, y+1, 5.2, 4, pink)
                for dx: CGFloat in [-2, 0, 2] {
                    dot(x+dx, y-(dx == 0 ? 3 : 2), 1.7, 1.7, pink)
                }
            }
        } else if pose != .rest && pose != .blink {
            // Bring a bamboo sprig up from the right, then take a bite.
            let x: CGFloat = pose == .turn ? 30 : pose == .perk ? 25 : 22
            let y: CGFloat = pose == .turn ? 29.5 : pose == .perk ? 27 : 25
            let stem = [(x,y), (CGFloat(36), y-3)]
            line(stem, ink, 5)
            line(stem, 0xbada50, 2.3)
            for d: CGFloat in [-1, 1] {
                let leaf = CGMutablePath()
                leaf.move(to: .init(x: 34, y: y-3))
                leaf.addQuadCurve(to: .init(x: 41, y: y-4+d*6), control: .init(x: 34, y: y-4+d*7))
                leaf.addQuadCurve(to: .init(x: 34, y: y-3), control: .init(x: 42, y: y-2))
                paint(leaf, d < 0 ? 0x8fe562 : 0x47bc72, ink, 1.6)
            }
            dot(31, y+1, 8, 7, fur, ink)
        }
    }

    func puppy() {
        let biscuit = 0xffc673, caramel = 0xc47138
        let action = pose != .rest && pose != .blink
        // One ear perks up before the other.
        for d: CGFloat in [-1, 1] {
            let y: CGFloat
            switch pose {
            case .turn: y = d < 0 ? 12 : 22
            case .perk: y = d < 0 ? 9 : 14
            case .cheer: y = frame.trick ? 20 : 8
            default: y = 21
            }
            let ear = [(22 + d*10, CGFloat(11)), (22 + d*15.5, y)]
            line(ear, ink, 11)
            line(ear, caramel, 7.3)
        }
        dot(22, 18, 29, 26, biscuit, ink)
        dot(22, 19, 6.5, 15, milk)
        dot(22, 24, 17, 12, milk)
        eyes(22, 16, gap: 6.6)
        if !frame.trick && action {
            let x: CGFloat = pose == .cheer ? 24 : pose == .perk ? 21 : 22
            let y: CGFloat = pose == .cheer ? 30.5 : pose == .perk ? 28 : 26
            let tongue = [(CGFloat(22), CGFloat(24)), (x,y)]
            line(tongue, ink, 8)
            line(tongue, 0xff7385, 4.5)
        }
        line([(17,23), (19,24.5), (22,22.5), (25,24.5), (27,23)], ink, 2)
        dot(22, 20.5, 6, 4, ink)
        if frame.trick && action {
            // Catch the bone and straighten it between the teeth.
            ctx.saveGState()
            ctx.translateBy(x: pose == .turn ? 26 : 22, y: pose == .turn ? 27.5 : 27)
            ctx.rotate(by: pose == .turn ? -0.12 : pose == .perk ? 0.1 : 0)
            for (color, width) in [(ink, CGFloat(7)), (0xfffce9, 3.4)] {
                line([(-10,0),(10,0)], color, width)
                for x: CGFloat in [-10,10] {
                    for y: CGFloat in [-2.5,2.5] { dot(x,y,width+0.4,width+0.4,color) }
                }
            }
            ctx.restoreGState()
        }
    }
}
