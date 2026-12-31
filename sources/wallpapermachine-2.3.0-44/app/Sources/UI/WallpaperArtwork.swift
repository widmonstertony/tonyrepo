import SwiftUI
import ImageIO
import AVFoundation

// Only catalog artwork and the transient placeholder use this loader.
// Metal, web and native video surfaces retain their original drawable sizes.
private actor ArtworkStore {
    static let shared = ArtworkStore()
    private let images = NSCache<NSString, UIImage>()
    init() {
        images.totalCostLimit = 28 * 1024 * 1024
        images.countLimit = 64
    }

    func load(_ url: URL, version: Date, size: CGSize, movie: Bool) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let key = "\(url.path)|\(version.timeIntervalSince1970)|\(size)|\(movie)" as NSString
        if let ready = images.object(forKey: key) { return ready }
        let image: CGImage?
        if movie {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: max(size.width, size.height) * 2,
                                           height: max(size.width, size.height) * 2)
            image = try? generator.copyCGImage(at: .zero, actualTime: nil)
        } else {
            guard let source = CGImageSourceCreateWithURL(url as CFURL,
                    [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            var width = CGFloat(info?[kCGImagePropertyPixelWidth] as? Int ?? 1)
            var height = CGFloat(info?[kCGImagePropertyPixelHeight] as? Int ?? 1)
            if (info?[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 { swap(&width, &height) }
            let scale = min(1, max(size.width / max(1,width), size.height / max(1,height)))
            let cap = min(4096, max(1, ceil(scale * max(width, height))))
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(cap)
            ] as CFDictionary)
        }
        guard let image, !Task.isCancelled else { return nil }
        let value = UIImage(cgImage: image)
        images.setObject(value, forKey: key, cost: image.bytesPerRow * image.height)
        return value
    }
}

struct WallpaperArtwork: View {
    let entry: WallpaperEntry
    var placeholder = false
    @Environment(\.displayScale) private var scale
    @State private var loaded: (String, UIImage)?

    var body: some View {
        GeometryReader { proxy in
            let pixels = CGSize(width: ceil(proxy.size.width * scale / 64) * 64,
                                height: ceil(proxy.size.height * scale / 64) * 64)
            let movie = entry.previewURL == nil && entry.kind == .video
            let url = entry.previewURL ?? (movie ? entry.entryFileURL : nil)
            let identity = "\(url?.path ?? entry.id)|\(entry.modifiedAt.timeIntervalSince1970)"
            ZStack {
                if let loaded, loaded.0 == identity {
                    Image(uiImage: loaded.1).resizable().scaledToFill()
                } else if !placeholder {
                    LinearGradient(colors: [entry.kind.badgeColor, Color.indigo.opacity(0.65), Color.black],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: entry.kind.systemImage).font(.largeTitle).foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .task(id: "\(identity)|\(pixels)") {
                guard let url, pixels.width > 0, pixels.height > 0, !(placeholder && movie) else { return }
                if let image = await ArtworkStore.shared.load(url, version: entry.modifiedAt, size: pixels, movie: movie),
                   !Task.isCancelled { loaded = (identity, image) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension WallpaperGlobalSettings {
    var destinationName: String {
        if showOnHomeScreen && showOnLockScreen { return "主屏幕与锁屏" }
        if showOnHomeScreen { return "主屏幕" }
        return showOnLockScreen ? "锁屏" : "未选择屏幕"
    }
}

struct CurrentWallpaper: View {
    let entry: WallpaperEntry
    let settings: WallpaperGlobalSettings
    let open: () -> Void
    let toggle: () -> Void
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        let running = settings.enabled && (settings.showOnHomeScreen || settings.showOnLockScreen)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(running ? Color.mint : .orange).frame(width: 7, height: 7)
                    Text(running ? "当前壁纸" : "已停用").font(.caption.bold())
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.black.opacity(0.52), in: Capsule())
                Spacer()
                if settings.showOnHomeScreen || settings.showOnLockScreen {
                    Button(action: toggle) {
                        Image(systemName: settings.enabled ? "pause.fill" : "play.fill")
                            .frame(width: 44, height: 44).background(.black.opacity(0.48), in: Circle())
                    }
                    .accessibilityLabel(settings.enabled ? "停用动态壁纸" : "启用动态壁纸")
                    .accessibilityIdentifier("library.playback")
                }
            }
            Spacer(minLength: 20)
            Button(action: open) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(entry.title).font(width == .compact ? .title3.bold() : .title.bold())
                        .multilineTextAlignment(.leading).lineLimit(2)
                    HStack(spacing: 6) {
                        Text(settings.destinationName).foregroundStyle(.white.opacity(0.9))
                        Spacer(minLength: 2)
                        Text("预览与设置").fontWeight(.semibold)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.font(.subheadline)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.accessibilityIdentifier("library.current")
        }
        .foregroundStyle(.white).buttonStyle(.plain)
        .padding(width == .compact ? 16 : 22)
        .frame(minHeight: width == .compact ? 184 : 238)
        .background {
            WallpaperArtwork(entry: entry)
                .overlay(LinearGradient(colors: [.black.opacity(0.07), .black.opacity(0.12), .black.opacity(0.88)],
                                        startPoint: .top, endPoint: .bottom))
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
