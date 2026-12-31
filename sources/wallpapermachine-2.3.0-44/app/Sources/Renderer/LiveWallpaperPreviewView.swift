import SwiftUI
import UIKit
import AVFoundation
import Metal
import WebKit
import QuartzCore

// MARK: - Unified Live Preview (Scene via Metal Engine / Video via AVPlayer / Web via WKWebView)

struct LiveWallpaperPreviewView: View, Equatable {
    let entry: WallpaperEntry
    let propertyOverridesJSON: String?
    let targetFPS: Int
    let muted: Bool
    let volume: Double
    let fillMode: WallpaperFillMode

    var body: some View {
        ZStack {
            Color.black
            WallpaperArtwork(entry: entry, placeholder: true)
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
                    propertyOverridesJSON: propertyOverridesJSON,
                    muted: muted, volume: volume
                )
            case .unknown:
                if entry.previewURL == nil {
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .id(entry.folderURL)
    }
}

// MARK: - 1. Native Metal Scene Engine View (wescene-renderer + Rust naga GLSL->MSL!)

final class WMMetalHostUIView: UIView {
    // UIKit owns the backing layer. Keep the drawable layer independent
    // of SwiftUI's temporary layout proposals and its background clears.
    private let metalLayer = CAMetalLayer()
    private var generation = 0

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { setNeedsLayout() }
    }

    private func revealWhenPresented(_ ticket: Int, _ count: Int = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (count < 12 ? 0.08 : 0.35)) { [weak self] in
            guard let self, ticket == self.generation, let handle = self.sceneHandle else { return }
            var state = owe_surface_health()
            let rc = owe_scene_wallpaper_surface_health(UnsafeMutableRawPointer(handle), &state)
            if rc == 0 && state.frames_presented > 0 && state.stop_reason == 0 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.updateWeather()
                self.metalLayer.opacity = 1
                CATransaction.commit()
                AppLog.info("Preview presented \(state.frames_presented) frames at \(self.metalLayer.drawableSize)")
            } else if state.stop_reason == 0 && count < 70 {
                self.revealWhenPresented(ticket, count + 1)
            } else {
                var message = [CChar](repeating: 0, count: 512)
                _ = owe_scene_wallpaper_backend_failure_reason(UnsafeMutableRawPointer(handle), &message, message.count)
                AppLog.warn("Preview unavailable, reason \(state.stop_reason), failures \(state.failed_frames), \(String(cString: message))")
            }
        }
    }

    private var sceneHandle: OpaquePointer?
    private var initializedSurface = false
    private var lastAppliedSource: String = ""
    private var weatherTimer: Timer?
    private var weatherPhase = "original"
    private var pressOrigin: CGPoint?
    private func updateWeather() {
        weatherTimer?.invalidate()
        weatherTimer = nil
        guard let handle = sceneHandle else { return }
        let settings = WMWeatherSettings(lastAppliedOverrides)
        let phase = WMWeatherPhase(settings, Date().timeIntervalSince1970)
        if phase != "original" || weatherPhase != phase {
            if WMApplyWeather(handle, settings, phase) == 0 { weatherPhase = phase }
        }
        if settings?["mode"] as? String == "cycle" {
            let wait = 30 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 30)
            weatherTimer = Timer.scheduledTimer(withTimeInterval: wait + 0.05, repeats: false) { [weak self] _ in
                self?.updateWeather()
            }
        }
    }
    private var lastAppliedOverrides: String = ""
    private var appliedPlayback: (fps: UInt32, volume: Float, muted: Bool, mode: Int32)?
    private var lastSize: CGSize = .zero
    private var lastMuted: Bool?
    private var currentFillMode: WallpaperFillMode = .cover
    private var currentConfig: (source: String, assets: String, cache: String, fps: UInt32, volume: Float, muted: Bool, overrides: String?)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        metalLayer.opacity = 0
        layer.addSublayer(metalLayer)
        isMultipleTouchEnabled = false
        contentScaleFactor = UIScreen.main.scale
        if let dev = MTLCreateSystemDefaultDevice() {
            metalLayer.device = dev
        }
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.contentsScale = UIScreen.main.scale
        metalLayer.isOpaque = true
        metalLayer.framebufferOnly = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func configure(source: String, assets: String, cache: String, fps: Int, volume: Double, muted: Bool, fillMode: WallpaperFillMode, overridesJSON: String?) {
        currentFillMode = fillMode
        currentConfig = (source, assets, cache, UInt32(max(15, min(fps, 120))), Float(max(0, min(volume, 1))), muted, overridesJSON)
        if lastMuted != muted {
            configureAudioSession(muted: muted)
            if lastMuted != nil { AppLog.info("Preview audio muted=\(muted), volume=\(volume)") }
            lastMuted = muted
        }
        ensureStartedAndApplied(fillMode: fillMode)
    }

    private func configureAudioSession(muted: Bool) {
        let sess = AVAudioSession.sharedInstance()
        try? sess.setCategory(muted ? .ambient : .playback, options: [.mixWithOthers])
        if !muted {
            try? sess.setActive(true)
        }
    }

    private static func scalingModeInt(_ fillMode: WallpaperFillMode) -> Int32 {
        switch fillMode {
        case .cover: return 3   // WallpaperScalingMode::FILL
        case .contain: return 2 // WallpaperScalingMode::FIT
        case .stretch: return 1 // WallpaperScalingMode::STRETCH
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, bounds.width > 1, bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        CATransaction.commit()
        let scale = UIScreen.main.scale
        metalLayer.contentsScale = scale
        let pxW = max(1, Int((bounds.width * scale).rounded()))
        let pxH = max(1, Int((bounds.height * scale).rounded()))

        if bounds.width > 1 && bounds.height > 1 {
            if !initializedSurface {
                metalLayer.drawableSize = CGSize(width: pxW, height: pxH)
                ensureStartedAndApplied(fillMode: currentFillMode)
            } else if abs(bounds.width - lastSize.width) > 2 || abs(bounds.height - lastSize.height) > 2,
                      let handle = sceneHandle {
                lastSize = bounds.size
                _ = owe_scene_wallpaper_begin_surface_reconfigure(handle)
                metalLayer.drawableSize = CGSize(width: pxW, height: pxH)
                let layerPtr = Unmanaged.passUnretained(metalLayer).toOpaque()
                _ = owe_scene_wallpaper_finish_surface_reconfigure(
                    handle, layerPtr, UInt32(pxW), UInt32(pxH), 0, 0, Double(scale)
                )
            }
        }
    }

    private func ensureStartedAndApplied(fillMode: WallpaperFillMode) {
        guard let cfg = currentConfig, window != nil else { return }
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
            if metalLayer.device == nil { metalLayer.device = MTLCreateSystemDefaultDevice() }
            metalLayer.pixelFormat = .bgra8Unorm
            metalLayer.contentsScale = scale
            metalLayer.drawableSize = CGSize(width: Int(pxW), height: Int(pxH))
            owe_set_scene_resolution(Int32(OWE_SCENE_RESOLUTION_DISPLAY.rawValue))
            owe_set_scene_display_framing_enabled(true)
            let layerPtr = Unmanaged.passUnretained(metalLayer).toOpaque()
            if owe_scene_wallpaper_init_metal(handle, layerPtr, pxW, pxH, 0, 0, Double(scale)) == 0 {
                initializedSurface = true
                var quality = owe_scene_quality()
                quality.msaa = 2
                quality.shadows = Int32(OWE_QUALITY_HIGH.rawValue)
                quality.volumetrics = Int32(OWE_QUALITY_MEDIUM.rawValue)
                quality.reflection = true
                quality.post_processing = Int32(OWE_POST_PROCESSING_ENABLED.rawValue)
                _ = owe_scene_wallpaper_set_quality(handle, &quality)
                _ = owe_scene_wallpaper_set_render_scale(handle, 1.0)
                var options = owe_user_options()
                options.brightness = 50
                options.contrast = 50
                options.saturation = 50
                options.hue = 50
                options.lut_strength = 100
                options.playback_rate = 100
                options.mouse_parallax = true
                _ = owe_scene_wallpaper_set_user_options(handle, &options)
            } else {
                AppLog.warn("Metal scene init failed for \(cfg.source)")
                return
            }
        }

        let scalingInt = Self.scalingModeInt(fillMode)
        if lastAppliedSource != cfg.source || appliedPlayback?.mode != scalingInt {
            _ = owe_scene_wallpaper_set_property_int32(handle, owe_property_scaling_mode(), scalingInt)
        }

        let ov = cfg.overrides ?? ""
        if lastAppliedSource != cfg.source {
            generation += 1
            metalLayer.opacity = 0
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
                return
            }
            lastAppliedSource = cfg.source
            lastAppliedOverrides = ov
            revealWhenPresented(generation)
            _ = owe_scene_wallpaper_set_property_int32(handle, owe_property_scaling_mode(), scalingInt)
            _ = owe_scene_wallpaper_set_audio_muted(handle, cfg.muted)
            _ = owe_scene_wallpaper_set_audio_volume(handle, cfg.volume)
        } else {
            if appliedPlayback?.fps != cfg.fps { _ = owe_scene_wallpaper_set_target_fps(handle, cfg.fps) }
            if appliedPlayback?.muted != cfg.muted { _ = owe_scene_wallpaper_set_audio_muted(handle, cfg.muted) }
            if appliedPlayback?.volume != cfg.volume { _ = owe_scene_wallpaper_set_audio_volume(handle, cfg.volume) }
            if lastAppliedOverrides != ov {
                lastAppliedOverrides = ov
                updateWeather()
                if ov.isEmpty {
                    _ = owe_scene_wallpaper_set_property_bool(handle, "project_property_reset", true)
                } else {
                    ov.withCString { ovPtr in
                        _ = owe_scene_wallpaper_set_property_string(handle, "project_property_override_json", ovPtr)
                    }
                }
            }
        }
        appliedPlayback = (cfg.fps, cfg.volume, cfg.muted, scalingInt)
    }

    // Forward touch position & press to interactive Wallpaper Engine scenes!
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let handle = sceneHandle else { return }
        pressOrigin = touches.first?.location(in: self)
        _ = owe_scene_wallpaper_mouse_enter(handle, true)
        forwardTouch(touches.first)
        let rc = owe_scene_wallpaper_mouse_button(handle, 0, true)
        if rc != 0 { AppLog.warn("Preview pointer error \(rc)") }
    }

    private func forwardDrag(_ touch: UITouch?) {
        if let origin = pressOrigin, let p = touch?.location(in: self) {
            guard hypot(p.x - origin.x, p.y - origin.y) > 12 else { return }
            pressOrigin = nil
        }
        forwardTouch(touch)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardDrag(touches.first)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardDrag(touches.first)
        pressOrigin = nil
        if let handle = sceneHandle {
            _ = owe_scene_wallpaper_mouse_button(handle, 0, false)
            _ = owe_scene_wallpaper_mouse_enter(handle, false)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressOrigin = nil
        if let handle = sceneHandle {
            _ = owe_scene_wallpaper_mouse_enter(handle, false)
            _ = owe_scene_wallpaper_mouse_button(handle, 0, false)
        }
    }

    private func forwardTouch(_ touch: UITouch?) {
        guard let touch, let handle = sceneHandle, bounds.width > 1, bounds.height > 1 else { return }
        let pt = touch.location(in: self)
        let nx = Double(max(0, min(1, pt.x / bounds.width)))
        let ny = Double(max(0, min(1, pt.y / bounds.height)))
        _ = owe_scene_wallpaper_mouse_input(handle, nx, ny)
    }

    func teardown() {
        weatherTimer?.invalidate()
        pressOrigin = nil
        if let handle = sceneHandle {
            generation += 1
            lastAppliedSource = ""
            appliedPlayback = nil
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
        let effectiveVol = min(1, max(0, volume))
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
        let activate = !muted && (currentURL != url || queuePlayer?.isMuted == true)
        if currentURL != url {
            currentURL = url
            looper?.disableLooping()
            queuePlayer?.pause()
            let item = AVPlayerItem(url: url)
            let player = AVQueuePlayer()
            player.isMuted = muted
            player.volume = Float(volume)
            player.actionAtItemEnd = .advance
            let loop = AVPlayerLooper(player: player, templateItem: item)
            playerLayer.player = player
            queuePlayer = player
            looper = loop
            player.play()
        }
        if activate {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, options: [.mixWithOthers])
            try? session.setActive(true)
        }
        if queuePlayer?.isMuted != muted { queuePlayer?.isMuted = muted }
        if queuePlayer?.volume != Float(volume) { queuePlayer?.volume = Float(volume) }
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

struct WebWallpaperPreviewRepresentable: UIViewRepresentable {
    let entry: WallpaperEntry
    let propertyOverridesJSON: String?

    let muted: Bool
    let volume: Double
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        context.coordinator.schemeHandler.baseDir = entry.folderURL.path
        cfg.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: "wmfile")
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.isOpaque = false
        webView.alpha = 0.01
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = context.coordinator
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.pendingOverridesJSON = propertyOverridesJSON
        context.coordinator.muted = muted
        context.coordinator.volume = max(0, min(1, volume))
        context.coordinator.folder = entry.folderURL
        context.coordinator.schemeHandler.baseDir = entry.folderURL.path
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
        let schemeHandler = WMFileSchemeHandler()
        var loadedURL: URL?
        var pendingOverridesJSON: String?
        var muted = true
        var volume = 0.0
        var folder: URL?
        var fileRetry = false
        private var pictures: [URL] = []
        private var page = 0
        private weak var imageView: UIImageView?
        private var timer: Timer?
        private var galleryLoad: Task<Void, Never>?

        deinit {
            galleryLoad?.cancel()
            timer?.invalidate()
        }

        @objc private func advance(_ sender: UIGestureRecognizer? = nil) {
            guard !pictures.isEmpty, let imageView else { return }
            let step = (sender as? UISwipeGestureRecognizer)?.direction == .right ? -1 : 1
            page = (page + pictures.count + step) % pictures.count
            galleryLoad?.cancel()
            let path = pictures[page].path
            galleryLoad = Task { @MainActor [weak imageView] in
                let image = await Task.detached(priority: .userInitiated) {
                    UIImage(contentsOfFile: path)?.preparingForDisplay()
                }.value
                guard !Task.isCancelled, let image else { return }
                imageView?.image = image
            }
        }

        private func showGallery(in webView: WKWebView) {
            guard imageView == nil, let folder, let loadedURL,
                let html = try? String(contentsOf: loadedURL, encoding: .utf8),
                let regex = try? NSRegularExpression(pattern: #"<img\s+[^>]*?src\s*=\s*['"]([^'"]+\.(?:jpg|jpeg|png|webp))['"]"#,
                                                     options: .caseInsensitive) else { return }
            let root = folder.resolvingSymlinksInPath().path + "/"
            pictures = regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).prefix(128).compactMap {
                guard let range = Range($0.range(at: 1), in: html) else { return nil }
                let file = folder.appendingPathComponent(String(html[range])).resolvingSymlinksInPath()
                return file.path.hasPrefix(root) && FileManager.default.fileExists(atPath: file.path) ? file : nil
            }
            guard pictures.count > 1 else { return }
            let view = UIImageView(frame: webView.bounds)
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.contentMode = .scaleAspectFill
            view.clipsToBounds = true
            view.isUserInteractionEnabled = true
            for dir in [UISwipeGestureRecognizer.Direction.left, .right] {
                let swipe = UISwipeGestureRecognizer(target: self, action: #selector(advance(_:)))
                swipe.direction = dir
                view.addGestureRecognizer(swipe)
            }
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(advance(_:))))
            webView.addSubview(view)
            imageView = view
            page = -1
            advance()
            webView.alpha = 1
            AppLog.info("Preview local gallery: \(pictures.count) images")
            timer = Timer.scheduledTimer(withTimeInterval: 7, repeats: true) { [weak self] _ in
                self?.advance()
            }
        }

        func retryFile(_ webView: WKWebView) {
            guard imageView == nil else { return }
            webView.alpha = 0.01
            guard !fileRetry, let url = loadedURL, let folder else {
                showGallery(in: webView)
                return
            }
            fileRetry = true
            webView.loadFileURL(url, allowingReadAccessTo: folder)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            AppLog.warn("Preview WebContent exited")
            retryFile(webView)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { retryFile(webView) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyProperties(in: webView)
            webView.alpha = 1
            AppLog.info("Preview WebContent loaded")
        }

        func applyProperties(in webView: WKWebView) {
            webView.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){m.muted=\(muted);m.volume=\(volume);});", completionHandler: nil)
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
