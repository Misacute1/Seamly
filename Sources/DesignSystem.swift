import SwiftUI
import UIKit

extension Font {
    /// 浪漫雅圆 Serif (bundled, registered in Info.plist UIAppFonts).
    /// Single weight; hierarchy comes from size and ink color.
    static func seam(_ size: CGFloat) -> Font {
        .custom("YaYuanSerif-Medium", size: size, relativeTo: .body)
    }
}

enum SeamStyle {
    static let pink = Color(red: 0.93, green: 0.36, blue: 0.62)
    // Text ink follows the backdrop. On the default pale wash
    // the original near-black ink (unchanged since build68)
    // reads best; over the user's own pink picture background
    // that same black/gray sat harsh and muddy on the photo —
    // perceived as "the font colour changed" after the
    // single-weight YaYuan swap (build69) and the thinner
    // white veil (build93: fixed 0.24 became ~0.17 at the
    // default blur, letting more pink through). With a custom
    // background the ink is white / white-alpha instead, and
    // SeamBackdrop lays a soft dark gradient under it (see
    // below) plus seamReadableShadow on key labels.
    static var onCustomBackground: Bool {
        // Decodable, not merely present: a corrupt/truncated
        // background file left SeamBackdrop on the pale default
        // wash while ink stayed white — white text on near-white.
        // load() is stamp-cached, so this is a stat, not a decode.
        UserDefaults.standard.integer(forKey: "customBackgroundRevision") > 0
            && SeamBackgroundStore.load() != nil
    }
    static var ink: Color {
        onCustomBackground ? .white : Color(white: 0.10)
    }
    // Explicit grays, not semantic .secondary/.tertiary: inside the Gnoix
    // host the environment can stay dark, which turned semantic secondary
    // text near-white on our white canvas.
    static var secondaryInk: Color {
        onCustomBackground ? Color.white.opacity(0.88) : Color(white: 0.36)
    }
    static var tertiaryInk: Color {
        onCustomBackground ? Color.white.opacity(0.72) : Color(white: 0.52)
    }
    /// Settings form rows: fully transparent — the backdrop
    /// shows straight through, no translucent white/black
    /// slab over the user's picture. White ink + the
    /// backdrop gradient keep the labels readable.
    static var rowBackground: Color { .clear }
    static let canvas = Color.white
}

extension View {
    /// Soft dark shadow for white labels over a custom picture
    /// background; a no-op on the default pale backdrop.
    func seamReadableShadow() -> some View {
        shadow(color: SeamStyle.onCustomBackground
                   ? Color.black.opacity(0.45) : .clear,
               radius: 2, y: 1)
    }
}

/// Custom background image chosen by the user in 拼图设置.
/// Stored downscaled in Documents; SeamBackdrop reads it and frosts it
/// so the clear liquid-glass cards refract it like the system menu
/// capsules (保存到照片 / 分享 / 删除) refract whatever is behind them.
enum SeamBackgroundStore {
    static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("custom-background.jpg")
    }

    /// Decoded-image cache keyed by file size + mtime. Every
    /// SeamBackdrop (home, history, settings) re-decoded the
    /// 1600px background on each appearance; the push transition
    /// paid that decode every time history opened.
    private static var cached: (stamp: String, image: UIImage)?
    private static let cacheLock = NSLock()

    static func load() -> UIImage? {
        let values = try? fileURL.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard let size = values?.fileSize,
              let modified = values?.contentModificationDate else {
            cacheLock.lock(); cached = nil; cacheLock.unlock()
            return nil
        }
        let stamp = "\(size)|\(modified.timeIntervalSince1970)"
        cacheLock.lock()
        if let cached, cached.stamp == stamp {
            let image = cached.image
            cacheLock.unlock()
            return image
        }
        cacheLock.unlock()
        guard let image = UIImage(contentsOfFile: fileURL.path) else {
            cacheLock.lock(); cached = nil; cacheLock.unlock()
            return nil
        }
        cacheLock.lock(); cached = (stamp, image); cacheLock.unlock()
        return image
    }

    @discardableResult
    static func save(_ data: Data) -> Bool {
        guard let jpeg = preparedJPEG(data) else { return false }
        return writePrepared(jpeg)
    }

    /// Decode + downscale + encode, split from the write so the
    /// caller can run this heavy part off the main actor and
    /// still re-check that its pick is current before the file
    /// actually lands (a detached whole-save could overwrite a
    /// second pick that saved while the first was encoding).
    static func preparedJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1600
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxSide ? maxSide / longest : 1
        // At least 1px per side: an extreme-aspect pick
        // (1x10000 panorama strip) scaled the short side to
        // 0.16pt, and the renderer produced an empty/failed
        // background instead of a thin one.
        let target = CGSize(width: max(1, image.size.width * scale),
                            height: max(1, image.size.height * scale))
        // scale 1: the default renderer scale is the screen scale
        // (3x), which silently stored a 4800px background instead of
        // the intended 1600px cap.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // JPEG has no alpha: a transparent PNG background rendered
        // onto black instead of the white canvas it sits on.
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let resized = renderer.image { context in
            // Opaque renderer starts black; without this fill a
            // transparent PNG background came out black, not the
            // white canvas the comment above promises.
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.85)
    }

    @discardableResult
    static func writePrepared(_ jpeg: Data) -> Bool {
        do {
            try jpeg.write(to: fileURL, options: .atomic)
            cacheLock.lock(); cached = nil; cacheLock.unlock()
            return true
        } catch {
            return false
        }
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        cacheLock.lock(); cached = nil; cacheLock.unlock()
    }
}

/// Liquid-glass card: the same clear glass as the system menu capsules.
/// No opaque white fill and no white tint — those killed the refraction
/// and made the cards read as plain white slabs. The backdrop (frosted
/// gradient or the user's own image) shows through and bends at the edges.
struct SeamCard: ViewModifier {
    var radius: CGFloat = 24
    var interactive: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .glassEffect(interactive ? .clear.interactive() : .clear, in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.40),
                                            Color(red: 0.96, green: 0.45, blue: 0.72, opacity: 0.28),
                                            Color(red: 0.62, green: 0.50, blue: 0.98, opacity: 0.22),
                                            Color.black.opacity(0.06)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    lineWidth: 1)
                .allowsHitTesting(false)
            }
            // 粉紫-tinted shadow instead of neutral black, so the
            // glass cards sit in the pink/lavender backdrop light.
            .shadow(color: Color(red: 0.72, green: 0.42, blue: 0.78).opacity(0.10),
                    radius: 14, x: 0, y: 5)
    }
}

extension View {
    func seamCard(radius: CGFloat = 24, interactive: Bool = false) -> some View {
        modifier(SeamCard(radius: radius, interactive: interactive))
    }
}

/// Section heading with a small 粉紫 gradient bar, so the home
/// sections （最近一批 / 更多工具 / 录屏拼长图） share one accent
/// instead of plain black text at three sizes.
struct SeamSectionTitle: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(LinearGradient(
                    colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                             Color(red: 0.62, green: 0.50, blue: 0.98)],
                    startPoint: .top, endPoint: .bottom))
                .frame(width: 4, height: 18)
            Text(title).font(.seam(20)).foregroundStyle(SeamStyle.ink)
                .seamReadableShadow()
            Image(systemName: "sparkle")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(LinearGradient(
                    colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                             Color(red: 0.62, green: 0.50, blue: 0.98)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .accessibilityHidden(true)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// Scroll-direction chrome visibility: browsing down (offset growing)
/// collapses the floating chrome, scrolling back up shows it again.
/// Near the top it is always visible. A small accumulated threshold
/// keeps jitter and rubber-banding from flickering the button.
struct ScrollChromeTracker {
    private(set) var visible = true
    private var accumulated: CGFloat = 0

    mutating func update(oldOffset: CGFloat, newOffset: CGFloat) {
        if newOffset < 70 {
            visible = true
            accumulated = 0
            return
        }
        let delta = newOffset - oldOffset
        if delta == 0 { return }
        if (delta > 0) != (accumulated > 0) { accumulated = 0 }
        accumulated += delta
        if accumulated > 18 {
            visible = false
            accumulated = 0
        } else if accumulated < -18 {
            visible = true
            accumulated = 0
        }
    }
}

/// Single floating square glass button (48×48, rounded square — not a
/// capsule, not a circle). Shown/hidden by ScrollChromeTracker.
struct FloatingSquareButtonLabel: View {
    let icon: String

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(SeamStyle.ink)
            .seamReadableShadow()
            .frame(width: 48, height: 48)
            .seamCard(radius: 14, interactive: true)
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.75),
                                     Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.75)],
                            startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.2)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: "sparkle")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(red: 0.96, green: 0.45, blue: 0.72))
                    .offset(x: 3, y: -3)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Frosted backdrop. Default is a quiet pale wash (soft pink / blue /
/// lavender blobs under frost, deliberately not busy) so the clear
/// cards have something to refract. With a custom image the image is
/// blurred by the user's 磨砂程度 and lightly veiled in white, keeping
/// black text readable while the picture still shows through the glass.
struct SeamBackdrop: View {
    @AppStorage("customBackgroundRevision") private var revision = 0
    @AppStorage("customBackgroundBlur") private var blur = 18.0
    @State private var customImage: UIImage?

    var body: some View {
        ZStack {
            if let customImage {
                Image(uiImage: customImage)
                    .resizable()
                    .scaledToFill()
                    // Scale with the blur so heavy frost (40) does
                    // not pull transparent edges into the corners.
                    .scaleEffect(1.10 + blur / 160)
                    .blur(radius: blur)
                // Soft dark gradient, not the old white veil:
                // ink over a custom background is white now
                // (see SeamStyle), and a white wash only
                // lowered its contrast on the pink picture.
                // The gradient is strongest at the top/bottom
                // where the header and links sit.
                LinearGradient(
                    colors: [Color.black.opacity(0.22),
                             Color.black.opacity(0.06),
                             Color.black.opacity(0.24)],
                    startPoint: .top, endPoint: .bottom)
            } else {
                Color(white: 0.97)
                Circle()
                    .fill(Color(red: 0.98, green: 0.82, blue: 0.90).opacity(0.55))
                    .frame(width: 420, height: 420)
                    .blur(radius: 70)
                    .offset(x: -150, y: -320)
                Circle()
                    .fill(Color(red: 0.78, green: 0.88, blue: 0.99).opacity(0.60))
                    .frame(width: 460, height: 460)
                    .blur(radius: 80)
                    .offset(x: 170, y: 330)
                Circle()
                    .fill(Color(red: 0.88, green: 0.84, blue: 0.98).opacity(0.45))
                    .frame(width: 340, height: 340)
                    .blur(radius: 70)
                    .offset(x: 140, y: -60)
                Rectangle().fill(.ultraThinMaterial).opacity(0.55)
                // 粉紫星光: a few soft sparkles under the frost,
                // spread by screen fraction — fixed point offsets
                // clustered them mid-screen on taller phones and
                // left the top/bottom bands bare.
                GeometryReader { geo in
                    ForEach(0..<14, id: \.self) { i in
                        Image(systemName: "sparkle")
                            .font(.system(size: CGFloat(8 + (i * 7) % 14)))
                            .foregroundStyle(Color(red: 0.96, green: 0.55, blue: 0.78)
                                .opacity(0.18 + Double(i % 4) * 0.06))
                            // Inset from the edges: i=0 landed at
                            // (0,0) and i=8 at 96% width, so those
                            // sparkles were clipped half off-screen.
                            .position(
                                x: geo.size.width * (0.06 + 0.88 * CGFloat((i * 37) % 100) / 100),
                                y: geo.size.height * (0.05 + 0.90 * CGFloat((i * 61) % 100) / 100))
                    }
                }
            }
        }
        .clipped()
        .ignoresSafeArea()
        .onAppear { customImage = SeamBackgroundStore.load() }
        .onChange(of: revision) { _, _ in
            customImage = SeamBackgroundStore.load()
        }
    }
}
