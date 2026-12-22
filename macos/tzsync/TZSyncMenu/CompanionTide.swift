import Cocoa

extension Artist {
    func note(_ x: CGFloat, _ y: CGFloat, _ hue: Int) {
        let stem = [(x, y), (x+1, y-8), (x+5, y-7)]
        line(stem, ink, 5)
        line(stem, hue, 2.3)
        dot(x-1.4, y, 6.8, 5.4, hue, ink)
    }

    func octopus() {
        let body = frame.trick ? [0xff8096, 0xff829a, 0xe58bdb, 0xb791ff][phase] : 0xff8096
        let lift: [CGFloat] = [0, 3, 9, 13]
        let dance: [CGFloat] = [0, 5, 10, 4]
        // Rounded tentacle tips overlap the dome. Alternate the leading arm.
        for d: CGFloat in [-1, 1] {
            let raised = d < 0 ? lift[phase] : dance[phase]
            let arm: [(CGFloat,CGFloat)] = [(22+d*9, 22), (22+d*14, 26-raised*0.4), (22+d*17, 26-raised)]
            line(arm, ink, 8.4); line(arm, body, 4.7)
            let leg: [(CGFloat,CGFloat)] = [(22+d*4, 23), (22+d*5, 29), (22+d*(6+raised*0.22), 30-raised*0.25)]
            line(leg, ink, 8.4); line(leg, body, 4.7)
        }
        dot(22, 16.5, 28, 24, body, ink)
        dot(16.3, 10.4, 5.1, 3, 0xffdfec)
        eyes(22, 16.8, gap: 6.8, wink: frame.trick && phase > 1)
        dot(22, 21.2, 6.4, phase >= 2 ? 7 : 4.8, 0xffb7ca, ink)
        dot(22, 21.2, 2.1, phase >= 2 ? 3 : 1.6, ink)
        if frame.trick && phase > 0 {
            let y: CGFloat = [0, 2, 1, 0][phase]
            let crown = CGMutablePath()
            crown.addLines(between: [CGPoint(x:15,y:3+y), CGPoint(x:19.5,y:6+y), CGPoint(x:22,y:2+y),
                                     CGPoint(x:25,y:6+y), CGPoint(x:29,y:3+y), CGPoint(x:27,y:10+y),
                                     CGPoint(x:17,y:10+y)])
            crown.closeSubpath()
            paint(crown, gold, ink, 1.8)
        } else if phase > 0 {
            note(34, [0, 16, 13, 11][phase], 0x99e4ff)
        }
    }
}
