import SwiftUI

enum StitchStyle {
    static let blue = Color(red: 0.05, green: 0.48, blue: 0.96)
    static let ink = Color(red: 0.10, green: 0.12, blue: 0.16)
    static let secondaryInk = Color(red: 0.42, green: 0.46, blue: 0.52)
    static let canvas = Color.white
}

struct StitchCard: ViewModifier {
    var radius: CGFloat = 21

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(Color.white))
            .overlay(shape.strokeBorder(Color.black.opacity(0.09), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.018), radius: 5, x: 0, y: 2)
    }
}

extension View {
    func stitchCard(radius: CGFloat = 24) -> some View { modifier(StitchCard(radius: radius)) }
}

struct StitchBackdrop: View {
    var body: some View {
        ZStack {
            StitchStyle.canvas
        }
        .ignoresSafeArea()
    }
}
