import AVFoundation
import AVKit
import AppKit

/// Miniplayer on macOS.
///
/// - Unprotected video (YouTube via its stream URL, local files, most anime sites): Isle plays it
///   itself with AVPlayer, so the miniplayer has full control and system PiP is available too.
/// - Protected video (Netflix, Disney+, Prime, Apple TV+): never capture pixels; DRM shows black.
///   Ask the owning player to enter its own PiP, then control it through MediaRemote.
final class VideoBridge: NSObject, AVPictureInPictureControllerDelegate {
    let player = AVPlayer()
    let layer = AVPlayerLayer()
    private var pip: AVPictureInPictureController?
    private var timeObserver: Any?

    /// Position, duration and playing state, for the scrubber and the compact pill.
    var onState: ((_ position: Double, _ duration: Double, _ playing: Bool) -> Void)?

    override init() {
        super.init()
        layer.player = player
        layer.videoGravity = .resizeAspect
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            guard let self, let item = self.player.currentItem else { return }
            self.onState?(time.seconds, item.duration.seconds, self.player.rate > 0)
        }
    }

    // MARK: Isle's own player

    func open(_ url: URL) {
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.play()
        if AVPictureInPictureController.isPictureInPictureSupported() {
            pip = AVPictureInPictureController(playerLayer: layer)
            pip?.delegate = self
        }
    }

    func togglePlay() { player.rate > 0 ? player.pause() : player.play() }
    func seek(to fraction: Double) {
        guard let duration = player.currentItem?.duration.seconds, duration.isFinite else { return }
        player.seek(to: CMTime(seconds: duration * fraction, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    func skip(_ seconds: Double) {
        let now = player.currentTime().seconds
        player.seek(to: CMTime(seconds: max(0, now + seconds), preferredTimescale: 600))
    }
    /// The Miniplayer chip can also hand off to the system PiP window when Isle is hidden.
    func systemPiP(_ on: Bool) { on ? pip?.startPictureInPicture() : pip?.stopPictureInPicture() }

    // MARK: Someone else's player (protected video)

    /// MediaRemote is the private framework behind the menu bar Now Playing widget. Every notch app
    /// uses it; load it dynamically so the app still runs if Apple changes it.
    private lazy var sendCommand: (@convention(c) (Int32, CFDictionary?) -> Bool)? = {
        guard let bundle = CFBundleCreate(kCFAllocatorDefault, NSURL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework")),
            let pointer = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteSendCommand" as CFString)
        else { return nil }
        return unsafeBitCast(pointer, to: (@convention(c) (Int32, CFDictionary?) -> Bool).self)
    }()

    enum RemoteCommand: Int32 { case play = 0, pause = 1, toggle = 2, skipForward = 17, skipBackward = 18 }
    func remote(_ command: RemoteCommand) { _ = sendCommand?(command.rawValue, nil) }

    /// Find a system PiP window (Safari, TV, QuickTime) so Isle can place it and frame it with controls.
    static func systemPiPWindowFrame() -> CGRect? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in windows where (window[kCGWindowOwnerName as String] as? String) == "PIPAgent" {
            if let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] {
                return CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
            }
        }
        return nil
    }
}
