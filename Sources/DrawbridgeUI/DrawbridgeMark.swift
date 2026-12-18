import SwiftUI

/// The same arch and keyhole identify the browser action, the picker, and the app bundle.
package struct DrawbridgeMark: View {
    package init() {}

    package var body: some View {
        Canvas { context, size in
            let unit = size.width / 48
            context.scaleBy(x: unit, y: unit)
            let outline = Path(
                roundedRect: CGRect(x: 0, y: 0, width: 48, height: 48), cornerRadius: 13,
                style: .continuous
            )
            context.fill(
                outline,
                with: .linearGradient(
                    Gradient(colors: [Color(rgb: 0x438BF2), Color(rgb: 0x1647AC)]),
                    startPoint: CGPoint(x: 8, y: 0), endPoint: CGPoint(x: 37, y: 48)
                ))
            var arch = Path()
            arch.move(to: CGPoint(x: 10, y: 34))
            arch.addLine(to: CGPoint(x: 10, y: 24))
            arch.addArc(
                center: CGPoint(x: 24, y: 24), radius: 14,
                startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            arch.addLine(to: CGPoint(x: 38, y: 34))
            context.stroke(
                arch, with: .color(.white), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            var keyhole = Path(ellipseIn: CGRect(x: 19, y: 19, width: 10, height: 10))
            keyhole.addRoundedRect(
                in: CGRect(x: 22, y: 26, width: 4, height: 10),
                cornerSize: CGSize(width: 2, height: 2))
            context.fill(keyhole, with: .color(.white))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(
            red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255)
    }
}
