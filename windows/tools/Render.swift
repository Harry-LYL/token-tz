import Cocoa

@main
struct Render {
    static let output = URL(fileURLWithPath:CommandLine.arguments[1])
    static func png(_ name: String, side: Int = 88, draw: (CGContext) -> Void) throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,
                     bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                     colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.clear(CGRect(x:0,y:0,width:side,height:side))
        ctx.scaleBy(x:CGFloat(side)/88,y:CGFloat(side)/88)
        ctx.setLineCap(.round)
        draw(ctx)
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
    }

    static func main() throws {
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let rhythm = Companion.rhythms.map { list in
            list.map { b in [Companion.Pose.allCases.firstIndex(of:b.pose)!,Int((1000*b.delay).rounded())] }
        }
        let pets = Companion.allCases.map { ["id":$0 == .parade ? "random" : $0.rawValue,"name":$0.title] }
        let meta = try JSONSerialization.data(withJSONObject:["pets":pets,"rhythms":rhythm],options:.sortedKeys)
        try meta.write(to:output.appendingPathComponent("cast.json"))
        for c in Companion.cast {
            for act in 0..<(c == .cat ? 5 : 2) {
                for (i,pose) in Companion.Pose.allCases.enumerated() {
                    let frame = Companion.Frame(character:c,pose:pose,night:act==4,gentle:false,
                        trick:act%2==1,catToys:act==2 || act==3)
                    try png("\(c.rawValue)-\(act)-\(i)") { _ in
                        frame.image().draw(in:NSRect(x:0,y:8,width:88,height:72))
                    }
                }
            }
        }
        let blue = NSColor(srgbRed:0.11,green:0.33,blue:0.84,alpha:1)
        let gold = NSColor(srgbRed:1,green:0.72,blue:0.11,alpha:1)
        try png("day") { ctx in
            ctx.setFillColor(gold.cgColor)
            ctx.fillEllipse(in:CGRect(x:21,y:21,width:46,height:46))
            ctx.translateBy(x:44,y:44)
            ctx.setStrokeColor(gold.cgColor)
            ctx.setLineWidth(7)
            for _ in 0..<8 {
                ctx.move(to:CGPoint(x:0,y:32)); ctx.addLine(to:CGPoint(x:0,y:40));ctx.strokePath()
                ctx.rotate(by:CGFloat.pi/4)
            }
        }
        try png("night") { ctx in
            ctx.setFillColor(NSColor(srgbRed:0.5,green:0.7,blue:1,alpha:1).cgColor)
            ctx.fillEllipse(in:CGRect(x:5,y:5,width:77,height:77))
            ctx.setBlendMode(.clear);ctx.fillEllipse(in:CGRect(x:32,y:32,width:66,height:66))
            ctx.setBlendMode(.normal);ctx.setFillColor(gold.cgColor)
            ctx.fillEllipse(in:CGRect(x:56,y:54,width:20,height:20))
        }
        for side in [16,24,32,48,64,128,256] {
            try png("mark\(side)", side:side) { ctx in
                NSBezierPath(roundedRect:NSRect(x:1,y:1,width:86,height:86),xRadius:21,yRadius:21).addClip()
                NSGradient(starting:blue,ending:NSColor(srgbRed:0.23,green:0.65,blue:0.98,alpha:1))!
                    .draw(in:NSRect(x:0,y:0,width:88,height:88),angle:72)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in:CGRect(x:9,y:10,width:69,height:69))
                ctx.setStrokeColor(blue.cgColor); ctx.setLineWidth(5)
                ctx.move(to:CGPoint(x:25,y:54));ctx.addLine(to:CGPoint(x:43,y:44));ctx.addLine(to:CGPoint(x:63,y:62));ctx.strokePath()
                ctx.setFillColor(gold.cgColor);ctx.fillEllipse(in:CGRect(x:38,y:39,width:10,height:10))
                Companion.Frame(character:.cat,pose:.rest,night:false,gentle:false)
                   .image().draw(in:NSRect(x:37,y:0,width:51,height:42))
            }
        }
    }
}
