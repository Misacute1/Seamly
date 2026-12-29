import SwiftUI

enum SeamStyle {
    static let blue = Color(red: 0.05, green: 0.48, blue: 0.96)
    static let ink = Color(white: 0.10)
    // Explicit grays, not semantic .secondary/.tertiary: inside the Gnoix
    // host the environment can stay dark, which turned semantic secondary
    // text near-white on our white canvas.
    static let secondaryInk = Color(white: 0.36)
    static let tertiaryInk = Color(white: 0.52)
    static let canvas = Color.white
}

struct SeamCard: ViewModifier {
    var radius: CGFloat = 21

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(Color.white))
            .overlay(shape.strokeBorder(Color.black.opacity(0.14), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.06), radius: 8, x: 0, y: 3)
    }
}

extension View {
    func seamCard(radius: CGFloat = 24) -> some View { modifier(SeamCard(radius: radius)) }
}

struct SeamBackdrop: View {
    var body: some View {
        ZStack {
            SeamStyle.canvas
        }
        .ignoresSafeArea()
    }
}
