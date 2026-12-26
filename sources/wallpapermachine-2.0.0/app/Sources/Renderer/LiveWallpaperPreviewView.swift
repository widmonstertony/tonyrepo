import SwiftUI
import UIKit
import AVFoundation
import WebKit
import QuartzCore

// MARK: - Unified Live Preview (Scene via Metal Engine / Video via AVPlayer / Web via WKWebView)

struct LiveWallpaperPreviewView: View {
    let entry: WallpaperEntry
    let propertyOverridesJSON: String?
    let targetFPS: Int
    let muted: Bool
    let volume: Double
    let fillMode: WallpaperFillMode

    var body: some View {
        ZStack {
            Color.black
            switch entry.kind {
            case .scene:
                MetalScenePreviewRepresentable(
                    entry: entry,
                    propertyOverridesJSON: propertyOverridesJSON,
                    targetFPS: targetFPS,
                    muted: muted,
                    volume: volume,
                    fillMode: fillMode
                )
            case .video:
                if entry.entryFile.lowercased().hasSuffix(".webm") {
                    // Use the native Metal + VideoToolbox engine for WebM (AVFoundation doesn't play WebM!)
                    MetalScenePreviewRepresentable(
                        entry: entry,
                        propertyOverridesJSON: propertyOverridesJSON,
                        targetFPS: targetFPS,
                        muted: muted,
                        volume: volume,
                        fillMode: fillMode
                    )
                } else {
                    VideoWallpaperPreviewRepresentable(
                        url: entry.entryFileURL,
                        muted: muted,
                        volume: volume,
                        fillMode: fillMode
                    )
                }
            case .web:
                WebWallpaperPreviewRepresentable(
                    entry: entry,
                    propertyOverridesJSON: propertyOverridesJSON
                )
            case .unknown:
                if let previewURL = entry.previewURL, let img = UIImage(contentsOfFile: previewURL.path) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
        }
        .clipped()
    }
}

// MARK: - 1. Native Metal Scene Engine View (wescene-renderer + Rust naga GLSL->MSL!)

final class WMMetalHostUIView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    private var sceneHandle: OpaquePointer?
    private var initializedSurface = false
    private var lastAppliedSource: String = ""
    private var lastAppliedOverrides: String = ""
    private var lastSize: CGSize = .zero
    private var currentConfig: (source: String, assets: String, cache: String, fps: UInt32, volume: Float, muted: Bool, overrides: String?)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = false
        contentScaleFactor = UIScreen.main.scale
        metalLayer.contentsScale = UIScreen.main.scale
        metalLayer.framebufferOnly = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func configure(source: String, assets: String, cache: String, fps: Int, volume: Double, muted: Bool, fillMode: WallpaperFillMode, overridesJSON: String?) {
        currentConfig = (source, assets, cache, UInt32(max(15, min(fps, 120))), Float(max(0, min(volume, 1))), muted, overridesJSON)
        ensureStartedAndApplied(fillMode: fillMode)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = UIScreen.main.scale
        metalLayer.contentsScale = scale
        let pxW = max(1, Int((bounds.width * scale).rounded()))
        let pxH = max(1, Int((bounds.height * scale).rounded()))
        metalLayer.drawableSize = CGSize(width: pxW, height: pxH)

        if bounds.width > 1 && bounds.height > 1 {
            if !initializedSurface {
                ensureStartedAndApplied(fillMode: .cover)
            } else if abs(bounds.width - lastSize.width) > 2 || abs(bounds.height - lastSize.height) > 2,
                      let handle = sceneHandle {
                lastSize = bounds.size
                _ = owe_scene_wallpaper_begin_surface_reconfigure(handle)
                let layerPtr = Unmanaged.passUnretained(metalLayer).toOpaque()
                _ = owe_scene_wallpaper_finish_surface_reconfigure(
                    handle, layerPtr, UInt32(pxW), UInt32(pxH), UInt32(pxW), UInt32(pxH), Double(scale)
                )
            }
        }
    }

    private func ensureStartedAndApplied(fillMode: WallpaperFillMode) {
        guard let cfg = currentConfig else { return }
        guard bounds.width > 1 && bounds.height > 1 else { return }

        if sceneHandle == nil {
            var handle: OpaquePointer?
            if owe_scene_wallpaper_new(&handle) == 0, let handle {
                if owe_scene_wallpaper_init(handle) == 0 {
                    sceneHandle = handle
                } else {
                    owe_scene_wallpaper_delete(handle)
                }
            }
        }
        guard let handle = sceneHandle else { return }

        let scale = UIScreen.main.scale
        let pxW = max(1, UInt32((bounds.width * scale).rounded()))
        let pxH = max(1, UInt32((bounds.height * scale).rounded()))
        if !initializedSurface {
            lastSize = bounds.size
            let layerPtr = Unmanaged.passUnretained(metalLayer).toOpaque()
            if owe_scene_wallpaper_init_metal(handle, layerPtr, pxW, pxH, pxW, pxH, Double(scale)) == 0 {
                initializedSurface = true
            } else {
                AppLog.warn("Metal scene init failed for \(cfg.source)")
                return
            }
        }

        let fillInt: Int32 = {
            switch fillMode {
            case .cover: return 2
            case .contain: return 1
            case .stretch: return 0
            }
        }()
        _ = owe_scene_wallpaper_set_property_int32(handle, "fillmode", fillInt)

        let ov = cfg.overrides ?? ""
        if lastAppliedSource != cfg.source {
            lastAppliedSource = cfg.source
            lastAppliedOverrides = ov
            let rc = cfg.source.withCString { srcPtr in
                cfg.assets.withCString { assetsPtr in
                    cfg.cache.withCString { cachePtr in
                        if let overrides = cfg.overrides {
                            return overrides.withCString { ovPtr in
                                owe_scene_wallpaper_apply_config(handle, srcPtr, assetsPtr, cachePtr, cfg.fps, false, cfg.volume, cfg.muted, false, ovPtr)
                            }
                        } else {
                            return owe_scene_wallpaper_apply_config(handle, srcPtr, assetsPtr, cachePtr, cfg.fps, false, cfg.volume, cfg.muted, false, nil)
                        }
                    }
                }
            }
            if rc != 0 {
                AppLog.warn("owe_scene_wallpaper_apply_config returned \(rc) for \(cfg.source)")
            }
        } else {
            _ = owe_scene_wallpaper_set_target_fps(handle, cfg.fps)
            _ = owe_scene_wallpaper_set_audio_muted(handle, cfg.muted)
            _ = owe_scene_wallpaper_set_audio_volume(handle, cfg.volume)
            if lastAppliedOverrides != ov {
                lastAppliedOverrides = ov
                if ov.isEmpty {
                    _ = owe_scene_wallpaper_set_property_bool(handle, "project_property_reset", true)
                } else {
                    ov.withCString { ovPtr in
                        _ = owe_scene_wallpaper_set_property_string(handle, "project_property_override_json", ovPtr)
                    }
                }
            }
        }
    }

    // Forward touch position & press to interactive Wallpaper Engine scenes!
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardTouch(touches.first)
        if let handle = sceneHandle { _ = owe_scene_wallpaper_mouse_button(handle, 0, true) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardTouch(touches.first)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardTouch(touches.first)
        if let handle = sceneHandle { _ = owe_scene_wallpaper_mouse_button(handle, 0, false) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let handle = sceneHandle { _ = owe_scene_wallpaper_mouse_button(handle, 0, false) }
    }

    private func forwardTouch(_ touch: UITouch?) {
        guard let touch, let handle = sceneHandle, bounds.width > 1, bounds.height > 1 else { return }
        let pt = touch.location(in: self)
        let nx = Double(max(0, min(1, pt.x / bounds.width)))
        let ny = Double(max(0, min(1, pt.y / bounds.height)))
        _ = owe_scene_wallpaper_mouse_input(handle, nx, ny)
    }

    func teardown() {
        if let handle = sceneHandle {
            sceneHandle = nil
            initializedSurface = false
            owe_scene_wallpaper_delete(handle)
        }
    }

    deinit {
        teardown()
    }
}

struct MetalScenePreviewRepresentable: UIViewRepresentable {
    let entry: WallpaperEntry
    let propertyOverridesJSON: String?
    let targetFPS: Int
    let muted: Bool
    let volume: Double
    let fillMode: WallpaperFillMode

    func makeUIView(context: Context) -> WMMetalHostUIView {
        WMMetalHostUIView(frame: .zero)
    }

    func updateUIView(_ uiView: WMMetalHostUIView, context: Context) {
        let assetsPath = WMPaths.hasSharedSceneAssets ? WMPaths.sharedAssetsDir.path : ""
        let projURL = entry.folderURL.appendingPathComponent("project.json")
        let sourcePath = FileManager.default.fileExists(atPath: projURL.path) ? projURL.path : entry.entryFileURL.path
        let effectiveVol = (!muted && volume < 0.05) ? 0.65 : volume
        uiView.configure(
            source: sourcePath,
            assets: assetsPath,
            cache: WMPaths.shaderCacheDir.path,
            fps: targetFPS,
            volume: effectiveVol,
            muted: muted,
            fillMode: fillMode,
            overridesJSON: propertyOverridesJSON
        )
    }

    static func dismantleUIView(_ uiView: WMMetalHostUIView, coordinator: ()) {
        uiView.teardown()
    }
}

// MARK: - 2. Native AVPlayer Video Preview

final class WMVideoPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private var queuePlayer: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var currentURL: URL?

    func configure(url: URL, muted: Bool, volume: Double, fillMode: WallpaperFillMode) {
        switch fillMode {
        case .cover: playerLayer.videoGravity = .resizeAspectFill
        case .contain: playerLayer.videoGravity = .resizeAspect
        case .stretch: playerLayer.videoGravity = .resize
        }
        if currentURL != url {
            currentURL = url
            looper?.disableLooping()
            queuePlayer?.pause()
            let item = AVPlayerItem(url: url)
            let player = AVQueuePlayer(playerItem: item)
            player.actionAtItemEnd = .none
            let loop = AVPlayerLooper(player: player, templateItem: item)
            playerLayer.player = player
            queuePlayer = player
            looper = loop
            player.play()
        }
        queuePlayer?.isMuted = muted
        queuePlayer?.volume = Float(volume)
    }

    func teardown() {
        looper?.disableLooping()
        looper = nil
        queuePlayer?.pause()
        queuePlayer = nil
        playerLayer.player = nil
    }

    deinit { teardown() }
}

struct VideoWallpaperPreviewRepresentable: UIViewRepresentable {
    let url: URL
    let muted: Bool
    let volume: Double
    let fillMode: WallpaperFillMode

    func makeUIView(context: Context) -> WMVideoPlayerUIView { WMVideoPlayerUIView() }
    func updateUIView(_ uiView: WMVideoPlayerUIView, context: Context) {
        uiView.configure(url: url, muted: muted, volume: volume, fillMode: fillMode)
    }
    static func dismantleUIView(_ uiView: WMVideoPlayerUIView, coordinator: ()) { uiView.teardown() }
}

// MARK: - 3. Web Wallpaper WKWebView Preview (with wmfile:// scheme handler for iOS 16.1 sandbox + WE Property API!)

final class WMPreviewSchemeHandler: NSObject, WKURLSchemeHandler {
    var baseDir: URL?

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let baseDir else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        var rel = url.path
        while rel.hasPrefix("/") { rel.removeFirst() }
        if rel.isEmpty { rel = "index.html" }
        let baseStd = baseDir.standardizedFileURL.path
        let target = baseDir.appendingPathComponent(rel).standardizedFileURL
        guard target.path.hasPrefix(baseStd), let data = try? Data(contentsOf: target) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let mime: String = {
            switch target.pathExtension.lowercased() {
            case "html", "htm": return "text/html"
            case "js", "mjs": return "application/javascript"
            case "css": return "text/css"
            case "json": return "application/json"
            case "png": return "image/png"
            case "jpg", "jpeg": return "image/jpeg"
            case "gif": return "image/gif"
            case "webp": return "image/webp"
            case "svg": return "image/svg+xml"
            case "mp4": return "video/mp4"
            case "webm": return "video/webm"
            default: return "application/octet-stream"
            }
        }()
        let isText = mime.hasPrefix("text/") || mime == "application/javascript" || mime == "application/json"
        let headers: [String: String] = [
            "Content-Type": isText ? "\(mime); charset=utf-8" : mime,
            "Content-Length": "\(data.count)",
            "Access-Control-Allow-Origin": "*",
        ]
        let resp: URLResponse = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)
            ?? URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: isText ? "utf-8" : nil)
        urlSchemeTask.didReceive(resp)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

struct WebWallpaperPreviewRepresentable: UIViewRepresentable {
    let entry: WallpaperEntry
    let propertyOverridesJSON: String?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        context.coordinator.schemeHandler.baseDir = entry.folderURL
        cfg.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: "wmfile")
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = context.coordinator
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.pendingOverridesJSON = propertyOverridesJSON
        context.coordinator.schemeHandler.baseDir = entry.folderURL
        if context.coordinator.loadedURL != entry.entryFileURL {
            context.coordinator.loadedURL = entry.entryFileURL
            let encoded = entry.entryFile.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "index.html"
            if let url = URL(string: "wmfile://local/\(encoded)") {
                webView.load(URLRequest(url: url))
            } else {
                webView.loadFileURL(entry.entryFileURL, allowingReadAccessTo: entry.folderURL)
            }
        } else {
            context.coordinator.applyProperties(in: webView)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let schemeHandler = WMPreviewSchemeHandler()
        var loadedURL: URL?
        var pendingOverridesJSON: String?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyProperties(in: webView)
        }

        func applyProperties(in webView: WKWebView) {
            guard let json = pendingOverridesJSON, !json.isEmpty else { return }
            let js = """
            (function() {
              try {
                var raw = \(json);
                var wrapped = {};
                Object.keys(raw).forEach(function(k) { wrapped[k] = { value: raw[k] }; });
                if (window.wallpaperPropertyListener && window.wallpaperPropertyListener.applyUserProperties) {
                  window.wallpaperPropertyListener.applyUserProperties(wrapped);
                }
              } catch (e) {}
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}
