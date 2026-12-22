import Cocoa

/// "parade" remains the stored value for the default mode from 1.8.
enum Companion: String, CaseIterable {
    case parade, cat, puppy, bunny, panda, chick, whale, seal, octopus, smile
    case hamster, magicCat, fox, penguin, otter, owl, daylight

    static let preference = "statusCompanion"
    static let cast = allCases.filter { $0 != .parade && $0 != .daylight }

    var title: String {
        switch self {
        case .parade: return "随机出场"
        case .cat: return "橘猫摆尾"
        case .puppy: return "小狗抖耳"
        case .bunny: return "垂耳兔"
        case .panda: return "熊猫嚼竹"
        case .chick: return "小鸡扑翅"
        case .whale: return "鲸鱼喷水"
        case .seal: return "海豹顶球"
        case .octopus: return "章鱼起舞"
        case .smile: return "眨眼比心"
        case .hamster: return "仓鼠举铁"
        case .magicCat: return "黑猫魔法"
        case .fox: return "狐狸摇尾"
        case .penguin: return "企鹅滑冰"
        case .otter: return "海獭抱贝"
        case .owl: return "猫头鹰展翅"
        case .daylight: return "昼夜图标"
        }
    }

    init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .parade }

    enum Pose: CaseIterable { case rest, blink, turn, perk, cheer }
    typealias Beat = (pose: Pose, delay: TimeInterval)
    // Brief gestures interspersed with holds. Only re-schedule when the pose changes.
    static let rhythms: [[Beat]] = [
        [(.rest, 0.86), (.blink, 0.16), (.rest, 0.60),
         (.turn, 0.24), (.perk, 0.21), (.cheer, 0.65),
         (.perk, 0.22), (.turn, 0.24), (.rest, 0.72)],
        [(.rest, 0.71), (.turn, 0.22), (.perk, 0.18), (.cheer, 0.35),
         (.perk, 0.21), (.cheer, 0.58), (.perk, 0.18), (.turn, 0.20),
         (.rest, 0.49), (.blink, 0.15), (.rest, 0.50)],
        [(.rest, 0.94), (.blink, 0.14), (.rest, 0.21), (.blink, 0.16),
         (.rest, 0.43), (.turn, 0.34), (.perk, 0.23), (.cheer, 0.84),
         (.perk, 0.21), (.turn, 0.20), (.rest, 0.61)]
    ]

    /// Draw without replacement. A new shuffle can't start with the previous
    /// bag's last visitor. The menu refreshing or opening never draws a name.
    struct Show {
        private var bag: [Companion] = []
        private var secondAct = false
        // Alternate the two pairs when the cat next takes the stage.
        private var toyPair = true
        var catToys: Bool { character == .cat && toyPair }
        private var rhythm = 0
        private var step = 0
        private(set) var character: Companion
        private(set) var trick = false
        let style: Companion

        init(style: Companion, avoiding previous: Companion? = nil) {
            self.style = style
            character = style
            if style == .parade { choose(avoiding: previous) }
            rhythm = Int.random(in: rhythms.indices)
            trick = Bool.random()
        }

        private mutating func choose(avoiding previous: Companion?) {
            if bag.isEmpty {
                bag = cast.shuffled()
                if bag.count > 1, bag.last == previous {
                    bag.swapAt(bag.count - 1, Int.random(in: 0..<(bag.count - 1)))
                }
            }
            character = bag.removeLast()
        }

        var beat: Beat { rhythms[rhythm][step] }

        mutating func advance() {
            step += 1
            guard step == rhythms[rhythm].count else { return }
            step = 0
            rhythm = (rhythm + Int.random(in: 1..<rhythms.count)) % rhythms.count
            if secondAct && character == .cat { toyPair.toggle() }
            if secondAct && style == .parade {
                choose(avoiding: character)
                trick = Bool.random()
            } else {
                trick.toggle()
            }
            secondAct.toggle()
        }
    }

    struct Frame: Hashable {
        let character: Companion
        let pose: Pose
        let night: Bool
        let gentle: Bool
        var trick = false
        var catToys = false

        func image() -> NSImage {
            let image = NSImage(size: NSSize(width: 22, height: 18), flipped: true) { _ in
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                context.saveGState()
                context.scaleBy(x: 0.5, y: 0.5)
                Artist(frame: self, ctx: context).draw()
                context.restoreGState()
                return true
            }
            image.isTemplate = false
            image.accessibilityDescription = character.title
            return image
        }
    }
}

// Draw on a 44 × 36 grid, with 2-pixel outlines on a Retina menu bar.
struct Artist {
    let frame: Companion.Frame
    let ctx: CGContext
    var pose: Companion.Pose { frame.pose }
    let ink = 0x382332, milk = 0xfff6e3, pink = 0xff8789, gold = 0xffd447
    let orange = 0xffa734, stripe = 0xd86726

    func color(_ hex: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    func paint(_ path: CGPath, _ fill: Int?, _ stroke: Int? = nil, _ width: CGFloat = 2) {
        if let fill { ctx.setFillColor(color(fill)); ctx.addPath(path); ctx.fillPath() }
        if let stroke {
            ctx.setStrokeColor(color(stroke)); ctx.setLineWidth(width)
            ctx.addPath(path); ctx.strokePath()
        }
    }

    func dot(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ fill: Int, _ border: Int? = nil) {
        paint(CGPath(ellipseIn: CGRect(x: x - w/2, y: y - h/2, width: w, height: h),
                     transform: nil), fill, border)
    }

    func line(_ points: [(CGFloat, CGFloat)], _ stroke: Int, _ width: CGFloat = 2) {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        paint(path, nil, stroke, width)
    }

    /// From neutral to the high point of the gesture, and back.
    var phase: Int {
        switch pose {
        case .rest, .blink: return 0
        case .turn: return 1
        case .perk: return 2
        case .cheer: return 3
        }
    }

    func sparkle(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, fill: Int = 0xffed82) {
        let path = CGMutablePath()
        path.addLines(between: (0..<8).map { i in
            let a = CGFloat(i) * .pi / 4
            let r = i % 2 == 0 ? radius : radius * 0.37
            return CGPoint(x: x + r * cos(a), y: y + r * sin(a))
        })
        path.closeSubpath()
        paint(path, fill, ink, 1.5)
    }

    func eyes(_ x: CGFloat, _ y: CGFloat, gap: CGFloat, sleepy: Bool = false, wink: Bool = false) {
        for d: CGFloat in [-1, 1] {
            let cx = x + d * gap
            if pose == .blink || sleepy {
                line([(cx-2, y), (cx, y+1), (cx+2, y)], ink, 2.2)
            } else if (wink && d > 0) || (pose == .cheer && !wink) {
                line([(cx-2, y+1), (cx, y-1), (cx+2, y+1)], ink, 2.3)
            } else {
                dot(cx, y, 3.7, 5.2, ink)
                dot(cx+0.4, y-1.1, 1.2, 1.2, milk)
            }
            dot(cx+d*2, y+4, 4.8, 2.5, pink)
        }
    }

    func cat() {
        let sleepy = frame.night && !frame.catToys && !frame.trick && (pose == .perk || pose == .cheer)
        let tip: CGFloat = pose == .turn ? 38 : pose == .perk ? 35 : pose == .cheer ? 33 : 40
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 27, y: 29))
        tail.addCurve(to: CGPoint(x: tip, y: 15), control1: CGPoint(x: 38, y: 33),
                      control2: CGPoint(x: 41, y: 24))
        paint(tail, nil, ink, 8)
        paint(tail, nil, orange, 4.3)
        dot(tip, 15, 4.3, 4.3, milk)
        let face = CGMutablePath()
        face.move(to: CGPoint(x: 4, y: 16))
        face.addQuadCurve(to: CGPoint(x: 5, y: 4), control: CGPoint(x: 2, y: 7))
        face.addQuadCurve(to: CGPoint(x: 12, y: 9), control: CGPoint(x: 8, y: 4))
        face.addQuadCurve(to: CGPoint(x: 23, y: 9), control: CGPoint(x: 17, y: 7))
        face.addQuadCurve(to: CGPoint(x: 30, y: 4), control: CGPoint(x: 27, y: 4))
        face.addQuadCurve(to: CGPoint(x: 31, y: 16), control: CGPoint(x: 33, y: 9))
        face.addCurve(to: CGPoint(x: 17.5, y: 32), control1: CGPoint(x: 36, y: 27),
                      control2: CGPoint(x: 28, y: 32))
        face.addCurve(to: CGPoint(x: 4, y: 16), control1: CGPoint(x: 6, y: 32),
                      control2: CGPoint(x: -1, y: 27))
        face.closeSubpath()
        paint(face, orange, ink)
        line([(6, 11), (6, 8), (9, 11)], pink)
        line([(26, 11), (29, 8), (29, 11)], pink)
        for x: CGFloat in [14, 17.5, 21] { line([(x, 10), (x, x == 17.5 ? 14 : 12)], stripe, 2.1) }
        dot(17.5, 25, 18, 11.5, milk)
        eyes(17.5, 19, gap: 6.4, sleepy: sleepy)
        line([(14, 25), (15.5, 26), (17.5, 24), (19.5, 26), (21, 25)], ink, 1.8)
        dot(17.5, 23, 3, 2, ink)
        if frame.catToys {
            catToy()
        } else if frame.trick && phase > 0 {
            // A raised paw, with pads turned toward the viewer.
            let x: CGFloat = [0, 29, 32, 35][phase]
            let y: CGFloat = [0, 27, 22, 17][phase]
            let wrist: [(CGFloat,CGFloat)] = [(28, 28), (x, y)]
            line(wrist, ink, 12); line(wrist, orange, 8)
            dot(x, y, 13, 13, milk, ink)
            dot(x, y+1.5, 6.4, 4.7, 0xff7383)
            for dx: CGFloat in [-3,0,3] { dot(x+dx, y-(dx == 0 ? 3.2 : 2.1), 2.5, 2.8, pink) }
            if phase == 3 { sparkle(38, 5.5, radius: 4) }
        } else if sleepy {
            let y: CGFloat = pose == .cheer ? 3 : 5
            let z: [(CGFloat,CGFloat)] = [(35,y),(41,y),(35,y+6),(41,y+6)]
            line(z, ink, 3.8); line(z, 0xb5edff, 2)
        }
    }

    func bunny() {
        for d: CGFloat in [-1, 1] {
            let x = 22 + d*6
            let flop = d > 0 && (pose == .rest || pose == .blink)
            let offset: CGFloat = flop ? 10 : pose == .turn ? 7 : pose == .perk ? 4 : 2
            let ear = [(x, CGFloat(16)), (x+d*offset, flop ? 11 : 6)]
            line(ear, ink, 11); line(ear, milk, 7); line(ear, pink, 3)
        }
        dot(22, 22, 31, 22, milk, ink)
        eyes(22, 21, gap: 6.5)
        if pose == .cheer { dot(22, 26, 4, 4, pink, ink) }
        else { line([(20, 25), (22, 26.5), (24, 25)], ink, 1.8) }
        if frame.trick && phase > 0 {
            // The pointed end disappears as the rabbit takes a bite.
            let x: CGFloat = [0, 35, 32, 30][phase]
            let y: CGFloat = [0, 30, 28, 27][phase]
            for d: CGFloat in [-1,1] {
                let leaf = [(x, y), (x+5, y+d*3)]
                line(leaf, ink, 5); line(leaf, 0x77cd55, 2.5)
            }
            let carrot = CGMutablePath()
            carrot.move(to: CGPoint(x: x-(phase == 3 ? 8 : 12), y: y-1))
            carrot.addLine(to: CGPoint(x: x-2, y: y-5))
            carrot.addCurve(to: CGPoint(x: x-2, y: y+5), control1: CGPoint(x: x+3, y: y-6),
                            control2: CGPoint(x: x+3, y: y+6))
            carrot.closeSubpath()
            paint(carrot, 0xff9123, ink, 1.8)
            line([(x-4, y-3), (x-4, y)], stripe, 1.5)
            dot(31, 31, 7.5, 6, milk, ink)
        }
    }

    func chick() {
        for d: CGFloat in [-1, 1] {
            let dy: CGFloat = pose == .turn ? 1 : pose == .perk ? -3 : pose == .cheer ? -8 : 5
            let wing = [(22 + 11*d, CGFloat(22)), (22 + 17*d, 22+dy)]
            line(wing, ink, 9); line(wing, gold, 5)
        }
        line([(16, 4), (22, 9), (25, 4)], ink, 5)
        line([(16, 4), (22, 9), (25, 4)], orange, 2)
        dot(22, 20, 28, 26, gold, ink)
        eyes(22, 18, gap: 6.3)
        dot(22, frame.trick ? 22 : 23, 7.5, pose == .cheer ? 7 : 4, 0xff8b2a, ink)
        if frame.trick {
            // A cracked shell tips off to one side.
            let dy: CGFloat = [0, 0.5, 1.5, 2.5][phase]
            let shell = CGMutablePath()
            shell.move(to: CGPoint(x: 6, y: 24+dy))
            for n in 1...8 {
                shell.addLine(to: CGPoint(x: CGFloat(6+4*n), y: (n.isMultiple(of:2) ? 24 : 29)+dy))
            }
            shell.addCurve(to: CGPoint(x: 6, y: 24+dy), control1: CGPoint(x: 37, y: 38),
                           control2: CGPoint(x: 7, y: 38))
            paint(shell, 0xfffdf5, ink)
            if phase > 0 {
                ctx.translateBy(x: 21+CGFloat(phase)*2, y: 7)
                ctx.rotate(by: CGFloat(phase)*0.15)
                let hat = CGMutablePath()
                hat.move(to: .init(x: -8, y: 2))
                hat.addCurve(to: .init(x: 8, y: 2), control1: .init(x: -8, y: -6), control2: .init(x: 8, y: -6))
                for p in [(4,0), (0,3), (-4,0)] { hat.addLine(to: .init(x: p.0, y: p.1)) }
                hat.closeSubpath()
                paint(hat, milk, ink, 1.8)
            }
        }
    }

    func smile() {
        dot(18, 18, 30, 30, gold, ink)
        if frame.trick && phase > 0 {
            eyes(18, 15, gap: 6.3)
            line([(12, 22), (15, 25), (20, 25), (24, 22)], ink, 2.4)
            let y: CGFloat = [0, 5.5, 10, 15][phase]
            line([(3, y-2), (33, y-2)], ink, 3)
            for x: CGFloat in [10.5, 25.5] {
                let lens = CGPath(roundedRect: CGRect(x: x-6.3, y: y-3.8, width: 12.6, height: 9),
                                  cornerWidth: 3.7, cornerHeight: 3.7, transform: nil)
                paint(lens, 0x343051, ink, 1.8)
                line([(x-3, y+1.7), (x, y-1.4)], 0x9de2ff, 2)
            }
            if phase == 3 { sparkle(37, 9, radius: 5, fill: milk) }
            return
        }
        let kiss = pose == .perk || pose == .cheer
        eyes(18, 15, gap: 6.3, wink: kiss || pose == .turn)
        if kiss {
            line([(17, 21), (21, 22.5), (18, 24), (21, 25.5), (17, 27)], ink, 2.3)
        } else {
            line([(13, 22), (15, 25), (18, 26), (21, 25), (23, 22)], ink, 2.4)
        }
        if pose != .rest && pose != .blink {
            let x: CGFloat = pose == .cheer ? 35 : pose == .perk ? 32 : 28
            let y: CGFloat = pose == .cheer ? 11 : pose == .perk ? 17 : 22
            ctx.translateBy(x: x, y: y)
            let s: CGFloat = pose == .cheer ? 1 : pose == .perk ? 0.8 : 0.55
            ctx.scaleBy(x: s, y: s)
            let p = CGMutablePath()
            p.move(to: .init(x: 0, y: 7))
            for d: CGFloat in [-1, 1] {
                p.addCurve(to: .init(x: 0, y: -4), control1: .init(x: 14*d, y: -2),
                           control2: .init(x: 4*d, y: -10))
                p.move(to: .init(x: 0, y: 7))
            }
            paint(p, 0xff4369, ink, 2)
            dot(-3, -2.5, 2, 2, milk)
        }
    }

    func draw() {
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        if !frame.gentle && (pose == .perk || pose == .cheer) {
            ctx.translateBy(x: 0, y: pose == .perk ? -0.5 : -1.0)
        }
        switch frame.character {
        case .cat: cat()
        case .puppy: puppy()
        case .bunny: bunny()
        case .panda: panda()
        case .whale: whale()
        case .seal: seal()
        case .octopus: octopus()
        case .chick: chick()
        case .smile: smile()
        case .hamster: hamster()
        case .magicCat: magicCat()
        case .fox: fox()
        case .penguin: penguin()
        case .otter: otter()
        case .owl: owl()
        case .parade, .daylight: break
        }
    }
}

/// This timer advances the image only. It never polls launchd, the usage
/// collector or the network, and a status override stops it synchronously.
final class CompanionPlayer {
    private weak var button: NSStatusBarButton?
    private var cache: [Companion.Frame: NSImage] = [:]
    private var timer: Timer?
    private var show = Companion.Show(style: .parade)
    private var night = false
    private var sleeping = false
    private var override: NSImage?

    init(_ button: NSStatusBarButton?) {
        self.button = button
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        timer?.invalidate()
    }

    @objc private func sleep() {
        sleeping = true
        stop()
    }

    @objc private func wake() {
        sleeping = false
        draw()
    }

    func update(_ style: Companion, night: Bool, override: NSImage?) {
        if show.style != style {
            stop()
            show = Companion.Show(style: style, avoiding: show.character)
        }
        self.night = night
        self.override = override
        draw()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func draw() {
        guard let button, !sleeping else { return }
        guard override == nil, show.style != .daylight else {
            stop()
            button.image = override
            return
        }
        let beat = show.beat
        let character = show.character
        let frame = Companion.Frame(character: character, pose: beat.pose, night: character == .cat && night,
                                    gentle: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                    trick: show.trick, catToys: show.catToys)
        if cache[frame] == nil { cache[frame] = frame.image() }
        if button.image !== cache[frame] { button.image = cache[frame] }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: beat.delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.timer = nil
            self.show.advance()
            self.draw()
        }
        timer.tolerance = beat.delay * 0.08
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
