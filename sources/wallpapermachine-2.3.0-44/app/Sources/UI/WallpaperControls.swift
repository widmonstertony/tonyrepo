import SwiftUI

extension Color {
    static let wallpaperAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.38, green: 0.88, blue: 0.84, alpha: 1)
            : UIColor(red: 0, green: 0.41, blue: 0.43, alpha: 1)
    })
}

/// Keep the colored surface, its accessibility frame and the tap target together.
/// In particular, padding *outside* a SwiftUI button doesn't enlarge its label.
struct WallpaperActionStyle: ButtonStyle {
    var prominent = true
    var color: Color = .wallpaperAccent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(prominent ? (scheme == .dark ? Color.black : .white) : color)
            .background(prominent ? color : color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.65 : 1)
    }
}

/// The image is allowed to fill its crop, but must never measure the card or
/// intercept taps in the row below it (including while AsyncImage loads).
struct WallpaperPoster<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        Color(uiColor: .tertiarySystemFill)
            .aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay { content() }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .allowsHitTesting(false)
    }
}
