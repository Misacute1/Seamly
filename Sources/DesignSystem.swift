import SwiftUI

enum StitchStyle {
    static let blue = Color(red: 0.05, green: 0.48, blue: 0.96)
    static let ink = Color(red: 0.10, green: 0.12, blue: 0.16)
    static let secondaryInk = Color(red: 0.42, green: 0.46, blue: 0.52)
    static let canvas = Color(red: 0.965, green: 0.975, blue: 0.99)
}

struct StitchCard: ViewModifier {
    var radius: CGFloat = 21
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .background {
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                if reduceTransparency {
                    shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
                } else {
                    Color.clear.glassEffect(.regular, in: shape)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.92), .white.opacity(0.26), .white.opacity(0.7)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.035), radius: 13, x: 0, y: 5)
    }
}

extension View {
    func stitchCard(radius: CGFloat = 24) -> some View { modifier(StitchCard(radius: radius)) }
}

struct StitchBackdrop: View {
    var body: some View {
        ZStack {
            StitchStyle.canvas
            Circle().fill(StitchStyle.blue.opacity(0.09)).frame(width: 330).blur(radius: 80).offset(x: 150, y: -390)
            Circle().fill(Color.cyan.opacity(0.08)).frame(width: 260).blur(radius: 70).offset(x: -150, y: -80)
            Circle().fill(Color.purple.opacity(0.055)).frame(width: 280).blur(radius: 80).offset(x: 150, y: 450)
        }
        .ignoresSafeArea()
    }
}

struct GlassCapsule<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        content
            .padding(.horizontal, 15)
            .frame(minHeight: 44)
            .background {
                if reduceTransparency {
                    Capsule().fill(Color(uiColor: .secondarySystemGroupedBackground))
                } else {
                    Capsule().fill(.clear).glassEffect(.regular.interactive(), in: .capsule)
                }
            }
    }
}
