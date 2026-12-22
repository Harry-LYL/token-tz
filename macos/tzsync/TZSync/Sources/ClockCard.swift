import SwiftUI

extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255, opacity: 1)
    }
}

enum ZoneLabel {
    static let cities = ["Asia/Shanghai":"上海", "Asia/Singapore":"新加坡", "Asia/Tokyo":"东京",
                         "Asia/Seoul":"首尔", "Asia/Taipei":"台北", "Asia/Hong_Kong":"香港",
                         "Asia/Bangkok":"曼谷", "Asia/Kuala_Lumpur":"吉隆坡", "Asia/Dubai":"迪拜",
                         "Europe/Paris":"巴黎", "Europe/London":"伦敦", "Europe/Berlin":"柏林",
                         "America/Los_Angeles":"洛杉矶", "America/New_York":"纽约",
                         "America/Chicago":"芝加哥", "America/Toronto":"多伦多",
                         "Australia/Sydney":"悉尼", "Pacific/Auckland":"奥克兰"]

    static func offset(_ zone: TimeZone, _ date: Date) -> String {
        let seconds = zone.secondsFromGMT(for: date)
        if seconds == 0 { return "UTC" }
        let minutes = abs(seconds) / 60
        let suffix = minutes % 60 == 0 ? "" : String(format: ":%02d", minutes % 60)
        return "UTC" + (seconds > 0 ? "+" : "−") + String(minutes / 60) + suffix
    }
}

struct ClockCard: View {
    let application: Bool
    let identifier: String?
    let expected: String?
    let active: Bool
    var compact = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.periodic(from: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)), by: 1)) { tick in
            let zone = identifier.flatMap(TimeZone.init(identifier:))
            var calendar: Calendar {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = zone ?? .gmt
                return cal
            }
            let c = calendar.dateComponents([.hour, .minute, .second, .month, .day, .weekday], from: tick.date)
            let night = zone != nil && !(6..<19).contains(c.hour ?? 12)
            let dim = night || scheme == .dark
            let ink = dim ? Color.white : Color(rgb: application ? 0x102f54 : 0x532e20)
            let warn = active && expected != nil && expected != identifier
            ZStack(alignment: .topLeading) {
                Skyline(city: identifier ?? "", cool: application, dim: dim, night: night)
                    .equatable().accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: application ? "square.grid.2x2.fill" : "clock.fill")
                        Text(application ? "应用时区" : "本地时钟")
                        Spacer()
                        if let zone {
                            Text(ZoneLabel.offset(zone, tick.date)).font(.system(size: 12, weight: .medium))
                        }
                    }
                    .font(.system(size: 13, weight: .semibold)).opacity(0.86)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(zone == nil ? "––:––" : String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0))
                            .font(.system(size: compact ? 36 : 43, weight: .medium, design: .rounded))
                        if zone != nil {
                            Text(String(format: ":%02d", c.second ?? 0))
                                .font(.system(size: compact ? 17 : 21, weight: .medium, design: .rounded)).opacity(0.68)
                        }
                    }
                    .monospacedDigit().padding(.top, 6)
                    Text(identifier ?? (active ? "未设置" : "等待启用"))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.78).help(identifier ?? "")
                    if warn {
                        Label("应为 " + (expected ?? ""), systemImage: "exclamationmark.triangle.fill")
                            .lineLimit(1).minimumScaleFactor(0.75).font(.system(size: 12, weight: .medium))
                            .padding(.top, 5).help("目标时区 " + (expected ?? ""))
                    } else if let id = identifier, zone != nil {
                        let place = ZoneLabel.cities[id].map { $0 + "  ·  " } ?? ""
                        let day = ["日","一","二","三","四","五","六"][(c.weekday ?? 1) - 1]
                        Text("\(place)\(c.month ?? 1)月\(c.day ?? 1)日 周\(day)")
                            .font(.system(size: compact ? 11 : 12)).opacity(0.79).padding(.top, 5)
                    }
                }
                .foregroundStyle(ink).padding(.horizontal, 18).padding(.top, 16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(ink.opacity(0.08)))
        }
        .frame(maxWidth: .infinity).frame(height: 218)
        .accessibilityElement(children: .combine)
    }
}

// 由实际 IANA 时区选择地标。其他城市使用通用天际线。
struct Skyline: View, Equatable {
    let city: String
    let cool: Bool
    let dim: Bool
    let night: Bool

    var body: some View {
        let palette: [UInt32] = dim
            ? (cool ? [0x172945, 0x284e80, 0x548ec0, 0x3773a6, 0x225882, 0x153656, 0x0f2843]
                    : [0x33263f, 0x664261, 0xe89279, 0xb56866, 0x8e5364, 0x59374e, 0x38263f])
            : (cool ? [0xcde6ff, 0xe0f2ff, 0xfff5dc, 0xa8cfea, 0x75a8d3, 0x477daf, 0x2e5f8d]
                    : [0xffe1c1, 0xffead2, 0xfff2cd, 0xf8c29f, 0xec9c79, 0xcb7055, 0x994d44])
        let p = palette.map(Color.init(rgb:))
        return Canvas { context, size in
            context.scaleBy(x: size.width / 280, y: size.height / 218)
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
                context.fill(Path(CGRect(x:x, y:y, width:w, height:h)), with: .color(color))
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
                context.fill(Path(ellipseIn: CGRect(x:x-r,y:y-r,width:2*r,height:2*r)), with: .color(color))
            }
            func poly(_ points: [(CGFloat,CGFloat)], _ color: Color, line: CGFloat = 0) {
                var path = Path()
                path.addLines(points.map { CGPoint(x:$0.0,y:$0.1) })
                if line > 0 { context.stroke(path, with: .color(color), lineWidth: line) }
                else { path.closeSubpath(); context.fill(path, with: .color(color)) }
            }
            func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color, _ width: CGFloat) {
                context.stroke(Path(ellipseIn: CGRect(x:x-r,y:y-r,width:2*r,height:2*r)),
                               with: .color(color), lineWidth: width)
            }
            context.fill(Path(CGRect(x:0,y:0,width:280,height:218)), with: .linearGradient(
                Gradient(colors:[p[0],p[1],p[2]]), startPoint: .zero, endPoint: CGPoint(x:0,y:197)))
            let skyTransform = context.transform
            let circleScale = min(1.65, (size.width / 280) / (size.height / 218))
            context.translateBy(x: 0, y: 74 * (1 - circleScale))
            context.scaleBy(x: 1, y: circleScale)
            let sun = Color(rgb: night ? 0xfff1c7 : (cool ? 0xfffcdf : 0xffb153))
            if night {
                for i in 1...19 {
                    dot(CGFloat(151 + i*47 % 124), CGFloat(41 + i*23 % 90), i%4 == 0 ? 1 : 0.55, .white.opacity(0.75))
                }
                var moon = Path()
                moon.addArc(center: CGPoint(x:225,y:73), radius: 15, startAngle:.degrees(-95),
                            endAngle:.degrees(24), clockwise:true)
                moon.addQuadCurve(to: CGPoint(x:223.7,y:58), control: CGPoint(x:215,y:82))
                context.fill(moon, with:.color(sun))
            } else {
                dot(224,74,31,sun.opacity(0.16)); dot(224,74,23,sun.opacity(0.27)); dot(224,74,16,sun)
                for (x,y) in [(189,84),(200,91),(183,94)] {
                    let a = CGFloat(x), b = CGFloat(y)
                    poly([(a-3,b-1),(a,b+0.6),(a+3,b-1.7)],p[5].opacity(0.66),line:1)
                }
            }
            context.transform = skyTransform
            let cloud = Color.white.opacity(dim ? 0.09 : 0.44)
            for (x,y) in [(252,103),(170,128),(43,154)] {
                let a = CGFloat(x), b = CGFloat(y)
                var path = Path()
                path.move(to:CGPoint(x:a-26,y:b))
                path.addQuadCurve(to:CGPoint(x:a-12,y:b-4),control:CGPoint(x:a-22,y:b-8))
                path.addCurve(to:CGPoint(x:a+12,y:b-6),control1:CGPoint(x:a-8,y:b-20),control2:CGPoint(x:a+7,y:b-19))
                path.addQuadCurve(to:CGPoint(x:a+27,y:b),control:CGPoint(x:a+22,y:b-10))
                context.fill(path,with:.color(cloud))
            }

            // 远岸、近岸与受光立面
            let light = Color(rgb: dim ? 0xffd792 : 0xffffff)
            func tower(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ color: Color, _ windows: Bool) {
                rect(x,y,w,197-y,color)
                rect(x,y,w*0.26,197-y,Color.white.opacity(0.15))
                if windows {
                    for j in 0..<Int((196-y)/4) where j % 4 != 1 {
                        rect(x+w*0.36,y+2+CGFloat(j*4),w*0.48,0.75,light.opacity(dim ? 0.55 : 0.32))
                    }
                }
            }
            for i in 0...34 {
                let y = CGFloat(154 + (i*19+i*i*3)%30)
                tower(CGFloat(i*8),y,CGFloat(7+i%7),p[3],false)
            }
            for i in 0...24 {
                tower(CGFloat(i*12),CGFloat(169+(i*13)%16),CGFloat(9+i%6),p[4],false)
            }
            if city == "Asia/Singapore" {
                // 滨海湾金沙、摩天轮与艺术科学博物馆
                for i in 0..<3 {
                    let x = CGFloat(132+i*22)
                    poly([(x,142),(x+14,142),(x+10,193),(x-5,193)],p[5])
                    poly([(x,144),(x+3,144),(x+1,193),(x-8,193)],p[4])
                    for j in 0..<13 { rect(x+3-CGFloat(j)*0.25,146+CGFloat(j)*3,9,0.65,light.opacity(0.46)) }
                }
                poly([(122,139),(149,137),(200,135),(195,141),(187,143),(134,145),(127,144)],p[6])
                rect(136,135,18,2.5,p[5]); rect(173,134,13,2,p[5])
                for x in [161,165,169] { dot(CGFloat(x),135,2,p[5]) }
                poly([(218,194),(231,158),(245,194)],p[5],line:2)
                for j in 0..<22 {
                    let a = Double(j)*Double.pi/11
                    let x = 231+24*cos(a), y = 158+24*sin(a)
                    poly([(231,158),(x,y)],p[5].opacity(0.53),line:0.52)
                    dot(x,y,1.4,p[5])
                }
                ring(231,158,24,p[5],1.2); dot(231,158,2.4,p[6])
                poly([(99,177),(111,181),(110,171),(119,180),(125,173),(127,182),(140,178),(130,189),(112,189)],p[6])
                rect(114,187,12,8,p[6])
                for i in 0...7 {
                    let y = CGFloat([171,159,166,152,147,163,158,172][i])
                    tower(CGFloat(i*12),y,10,p[5],true)
                }
            } else if city == "Asia/Shanghai" {
                // 陆家嘴、东方明珠与上海中心
                poly([(228,193),(230,121),(245,112),(249,193)],p[5])
                poly([(236,193),(244,114),(246,138),(245,193)],p[6].opacity(0.54))
                for j in 0..<15 { rect(231,124+CGFloat(j*4),12,0.6,light.opacity(0.32)) }
                poly([(202,194),(209,134),(223,134),(225,194)],p[5])
                poly([(211,137),(220,137),(221,144),(210,144)],p[2])
                rect(215,146,2,47,p[4])
                for i in 0..<6 {
                    let w = CGFloat(6+i*2)
                    tower(194-w/2,CGFloat(144+i*6),w,p[5],false)
                }
                rect(193.5,132,1,17,p[6])
                let x: CGFloat = 162
                for offset: CGFloat in [-3,0,3] { rect(x+offset-0.85,143,1.7,47,p[6]) }
                rect(x-0.8,112,1.6,36,p[6]); rect(x-0.4,102,0.8,15,p[6])
                for (y,r): (CGFloat,CGFloat) in [(118,2.5),(141,7),(173,9.5)] {
                    dot(x,y,r,p[6]); rect(x-r-1,y-0.8,2*r+2,1.6,p[5])
                    dot(x-0.3*r,y-0.42*r,r*0.23,light.opacity(0.43))
                }
                poly([(149,195),(162,173),(175,195)],p[6],line:3)
                for i in 0...8 {
                    tower(CGFloat(i*14),CGFloat(158+(i*17)%23),12,p[5],true)
                }
            } else {
                for i in 0...15 {
                    let y = CGFloat(148+(i*17)%34)
                    tower(CGFloat(i*19),y,16,p[5],true)
                }
                tower(183,127,15,p[5],true); tower(187,121,7,p[6],false)
                rect(190,109,1.3,16,p[6]); tower(208,142,18,p[5],true)
                tower(235,135,17,p[6],true)
            }
            for i in 0...31 {
                let x = CGFloat(i*9)
                let y = CGFloat(186+(i*7)%8)
                rect(x,y,10,197-y,p[6])
                if i%3 != 1 { dot(x,y,CGFloat(i%4+1),p[6]) }
                if i%4 == 0 { rect(x+2,y+2,5,1,light.opacity(0.7)) }
            }
            rect(0,196,280,22,p[4])
            rect(0,196,280,1.8,p[6])
            for i in 1...39 {
                let x = CGFloat(i*37%280), y = CGFloat(198+i*13%20)
                rect(x,y,CGFloat(3+i*13%21),0.9,(i%3==0 ? p[6] : light).opacity(0.32))
            }
            poly([(51,204),(75,204),(71,207),(55,207)],p[6]); rect(57,201.5,12,2.5,p[6])
            rect(60,199.5,3,2,p[6])
        }
    }
}
