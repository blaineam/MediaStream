import SwiftUI
import AVKit

#if canImport(UIKit)
import UIKit
#endif

/// Helper extension for conditional view modifiers
extension View {
    @ViewBuilder
    func `if`<Transform: View>(_ condition: Bool, transform: (Self) -> Transform) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}

/// Custom action button configuration
public struct MediaGalleryAction: Identifiable {
    public let id = UUID()
    public let icon: String
    public let action: (Int) -> Void

    public init(icon: String, action: @escaping (Int) -> Void) {
        self.icon = icon
        self.action = action
    }
}

/// Loop mode for slideshow playback
public enum LoopMode: Int, CaseIterable {
    case off      // Stop at end of slideshow
    case all      // Loop entire slideshow
    case one      // Repeat current media item

    var icon: String {
        switch self {
        case .off: return "repeat.circle"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    var label: String {
        switch self {
        case .off: return String(localized: "Loop Off", bundle: .module)
        case .all: return String(localized: "Loop All", bundle: .module)
        case .one: return String(localized: "Loop One", bundle: .module)
        }
    }

    /// Cycle to next mode
    func next() -> LoopMode {
        let allCases = LoopMode.allCases
        let currentIndex = allCases.firstIndex(of: self) ?? 0
        let nextIndex = (currentIndex + 1) % allCases.count
        return allCases[nextIndex]
    }
}

/// Configuration for the media gallery
public struct MediaGalleryConfiguration {
    public var slideshowDuration: TimeInterval
    public var showControls: Bool
    public var backgroundColor: Color
    public var customActions: [MediaGalleryAction]
    /// Called when the user changes the VR projection override for a media item.
    /// Parameters: (mediaItem, newProjection) — newProjection is nil when clearing the override.
    public var onVRProjectionChange: ((any MediaItem, VRProjection?) -> Void)?
    /// Initial VR projection overrides keyed by media item index, loaded from persistent storage.
    public var initialVRProjectionOverrides: [Int: VRProjection]
    /// Optional sensitive-content overlay controller. When set, the gallery
    /// grid/slideshow render the REAL image and lay a SwiftUI blur OVERLAY on
    /// top for any `SensitiveOverlayItem` the controller flags — instead of the
    /// host baking a blurred bitmap. A verified adult's reveal removes the
    /// overlay and the sharp image is already on screen (no cache rebuild).
    /// Sensitive items are never persisted to the disk thumbnail cache.
    public var sensitiveOverlay: SensitiveOverlayController?
    /// Loop mode the gallery STARTS in. Seeds the initial value only — the
    /// in-gallery loop button and the short-clip auto-`.one` rule still take
    /// over at runtime.
    public var slideshowInitialLoopMode: LoopMode
    /// Whether the gallery STARTS shuffled. Seeds the initial value only — the
    /// in-gallery shuffle button still toggles it at runtime.
    public var slideshowShuffled: Bool
    /// Whether the slideshow starts playing as soon as the gallery appears.
    public var slideshowAutoStart: Bool
    /// Whether the current slide's video/audio starts playing on its own,
    /// WITHOUT starting the slideshow.
    ///
    /// These are two different wants and used to be the same flag: playback was
    /// gated on `isSlideshowPlaying`, which only `startSlideshow()` sets, so the
    /// only way to autoplay a video was to also auto-advance the album. Set this
    /// for "play the video when its slide opens, but stay on this slide" —
    /// media plays, and nothing advances when it ends.
    ///
    /// Orthogonal to `slideshowAutoStart`, which keeps its exact meaning. With
    /// both set the slideshow runs and advances as before.
    public var autoPlayVideoOnOpen: Bool
    /// Called when the user changes the loop mode with the in-gallery loop
    /// button, so the host can persist the choice. NOT called for the seed or
    /// for the short-clip auto-`.one` rule.
    public var onLoopModeChange: ((LoopMode) -> Void)?
    /// Called when the user toggles shuffle with the in-gallery shuffle button,
    /// so the host can persist the choice. NOT called for the seed.
    public var onShuffleChange: ((Bool) -> Void)?
    /// Whether the gallery offers its built-in Share affordance at all —
    /// the slideshow's Share button and the grid's per-item context-menu and
    /// multi-select Share.
    ///
    /// A plain host opt-out, deliberately INDEPENDENT of `sensitiveOverlay`.
    /// Hiding Share used to require wiring the whole sensitive-content guard,
    /// which is backwards: "don't offer sharing from this gallery" is a product
    /// decision, not a content-safety one, and a host that gates nothing had no
    /// way to express it. Hosts that supply their own share flow via
    /// `customActions`, or that must not export at all, set this false.
    ///
    /// Defaults true — existing hosts are unaffected.
    public var showShareButton: Bool

    /// Whether a Share affordance should be offered, given whether the item is
    /// export-blocked by the sensitive-content gate.
    ///
    /// The AND of both gates, and the ONLY place the two are combined. Either
    /// can withhold Share and neither can force it back on: the host's opt-out
    /// does not care why an item is shielded, and a revealed item does not
    /// override a host that said no. Pure, so the matrix is unit-testable.
    public func shouldOfferShareButton(blocksExport: Bool) -> Bool {
        showShareButton && !blocksExport
    }

    public init(
        slideshowDuration: TimeInterval = 5.0,
        showControls: Bool = true,
        backgroundColor: Color = .black,
        customActions: [MediaGalleryAction] = [],
        onVRProjectionChange: ((any MediaItem, VRProjection?) -> Void)? = nil,
        initialVRProjectionOverrides: [Int: VRProjection] = [:],
        sensitiveOverlay: SensitiveOverlayController? = nil,
        slideshowInitialLoopMode: LoopMode = .all,
        slideshowShuffled: Bool = false,
        slideshowAutoStart: Bool = false,
        autoPlayVideoOnOpen: Bool = false,
        onLoopModeChange: ((LoopMode) -> Void)? = nil,
        onShuffleChange: ((Bool) -> Void)? = nil,
        showShareButton: Bool = true
    ) {
        self.slideshowDuration = slideshowDuration
        self.showControls = showControls
        self.backgroundColor = backgroundColor
        self.customActions = customActions
        self.onVRProjectionChange = onVRProjectionChange
        self.initialVRProjectionOverrides = initialVRProjectionOverrides
        self.sensitiveOverlay = sensitiveOverlay
        self.slideshowInitialLoopMode = slideshowInitialLoopMode
        self.slideshowShuffled = slideshowShuffled
        self.slideshowAutoStart = slideshowAutoStart
        self.autoPlayVideoOnOpen = autoPlayVideoOnOpen
        self.onLoopModeChange = onLoopModeChange
        self.onShuffleChange = onShuffleChange
        self.showShareButton = showShareButton
    }
}

/// Main media gallery view with slideshow, zoom, and navigation support
public struct MediaGalleryView: View {
    let mediaItems: [any MediaItem]
    let initialIndex: Int
    let configuration: MediaGalleryConfiguration
    let onDismiss: () -> Void
    let onBackToGrid: (() -> Void)?
    let onIndexChange: ((Int) -> Void)?

    /// Background playback service for audio/video
    @ObservedObject private var playbackService = MediaPlaybackService.shared
    /// Download manager for observing download state
    @ObservedObject private var downloadManager = MediaDownloadManager.shared

    @State private var currentIndex: Int
    @State private var isSlideshowPlaying = false
    @State private var isZoomed = false
    @State private var isRequestingSlideshowVerification = false
    /// Set while a drag overlaps a controls interaction (scrubbing), so that same
    /// drag cannot also page the gallery. See the navigation DragGesture.
    @State private var dragTouchedControls = false

    /// Observe the sensitive overlay controller so the slideshow reveal button +
    /// blur re-render the instant a verified adult reveals (and reset on dismiss).
    @ObservedObject private var observedOverlay: SensitiveOverlayController

    /// Clamp an index to the valid range for `count` items. Returns 0 for an
    /// empty collection so the result is never negative (count - 1 would be -1).
    static func clampedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, index), count - 1)
    }

    // MARK: - Holding the user's place when the item list changes

    /// A key that identifies an item ACROSS rebuilds of the host's array.
    ///
    /// `id` is not that key: hosts commonly rebuild their `[any MediaItem]`
    /// from their own model (a new message arrives, a thumbnail is revealed)
    /// and hand out freshly minted UUIDs for the very same files. `diskCacheKey`
    /// is derived from the file itself, which is exactly the stability wanted
    /// here; `id` is the fallback for items that opt out of caching.
    static func identityKey(for item: any MediaItem) -> String {
        item.diskCacheKey ?? item.id.uuidString
    }

    /// Where the user's slide now lives after the item list changed.
    ///
    /// The bug this fixes: a dataset that GAINS an item while the slideshow is
    /// open (Ari generating the next picture into the conversation) moved the
    /// viewer off the slide they were watching. Clamping — the old behaviour —
    /// only ever helped a SHRINKING list; for an insert it keeps a positional
    /// index that no longer points at the same picture.
    ///
    /// - Returns: the index of `anchorKey` in the new list when it survived,
    ///   otherwise `currentIndex` clamped into range.
    static func reanchorIndex(
        anchorKey: String?,
        keys: [String],
        currentIndex: Int
    ) -> Int {
        if let anchorKey, let found = keys.firstIndex(of: anchorKey) {
            return found
        }
        return clampedIndex(currentIndex, count: keys.count)
    }

    /// Fraction of the slide's width/height treated as "edge" rather than
    /// centre, per side. 0.2 leaves the middle 60% × 60% as the centre.
    static let centerTapInsetFraction: CGFloat = 0.2

    /// Whether a tap at `location` counts as a CENTRE tap of a slide of `size`.
    ///
    /// The controls are reachable ONLY from the centre now, so that a tap aimed
    /// at the edge of a picture — or a stray thumb while watching — can't put
    /// the chrome back over content the user is enjoying. A zero/degenerate
    /// size means layout hasn't reported yet: treat it as centre, so there is
    /// never a state in which the controls cannot be summoned at all.
    static func isCenterTap(_ location: CGPoint, in size: CGSize) -> Bool {
        guard size.width > 0, size.height > 0 else { return true }
        let insetX = size.width * centerTapInsetFraction
        let insetY = size.height * centerTapInsetFraction
        return location.x >= insetX && location.x <= size.width - insetX
            && location.y >= insetY && location.y <= size.height - insetY
    }

    // MARK: - Swipe Navigation Thresholds

    /// Finger travel before the navigation drag engages at all.
    ///
    /// The old value was 100pt, which — combined with the 100pt end-translation
    /// test below — meant a fast flick never even STARTED the gesture: the
    /// finger lifts after ~30-60pt of travel and all the distance is momentum.
    /// Low enough to catch a flick, high enough that a tap never becomes a drag.
    static let swipeMinimumDistance: CGFloat = 20

    /// Actual travel that commits a slide change on its own, for a deliberate
    /// slow drag where there is no momentum to predict.
    static let swipeCommitDistance: CGFloat = 50

    /// Momentum-projected travel that commits a slide change for a quick flick
    /// that never covers `swipeCommitDistance` under the finger. Higher than
    /// the committed distance because a predicted end is cheap to reach —
    /// it takes a deliberately fast horizontal throw, not a drifting finger.
    static let swipeFlickDistance: CGFloat = 120

    /// How much more horizontal than vertical the drag must be. This is what
    /// keeps a vertical scroll or a diagonal zoom-pan from changing slides, and
    /// it is the guard doing the real work now that the distances are lower —
    /// so it stays strict rather than relaxing alongside them.
    static let swipeHorizontalDominance: CGFloat = 1.5

    /// Decide whether a drag is a slide-changing swipe, and in which direction.
    ///
    /// - Returns: `-1` for a leftward swipe (next item), `1` for rightward
    ///   (previous item), or nil when the drag is not a navigation swipe.
    static func swipeDirection(translation: CGSize, predictedEndTranslation: CGSize) -> CGFloat? {
        let horizontal = abs(translation.width)
        let vertical = abs(translation.height)

        // Must be clearly horizontal — rejects vertical scrolls and zoom-pans.
        guard horizontal > vertical * swipeHorizontalDominance else { return nil }

        // Either a committed drag, or a flick whose momentum carries it far
        // enough. The flick arm is what the old end-translation test missed.
        let committed = horizontal >= swipeCommitDistance
        let flicked = abs(predictedEndTranslation.width) >= swipeFlickDistance
        guard committed || flicked else { return nil }

        // Direction comes from real travel; a flick measured at zero falls back
        // to where the momentum was heading.
        let dx = translation.width != 0 ? translation.width : predictedEndTranslation.width
        guard dx != 0 else { return nil }
        return dx < 0 ? -1 : 1
    }

    #if !os(tvOS)
    /// `swipeDirection(translation:predictedEndTranslation:)` for a live drag.
    static func swipeDirection(for value: DragGesture.Value) -> CGFloat? {
        swipeDirection(
            translation: value.translation,
            predictedEndTranslation: value.predictedEndTranslation
        )
    }
    #endif

    /// Whether a finished drag should page the gallery.
    ///
    /// Pure so the precedence is testable without a view: the gesture closure
    /// only supplies the inputs.
    ///
    /// `touchedControls` is the fix for scrubbing paging the gallery. Scrubbing
    /// is a horizontal drag, so it also reaches the simultaneous navigation
    /// gesture. Consulting only the live `controlsInteracting` flag at drag-end
    /// was a race: the Slider clears it from onEditingChanged(false) on touch-up,
    /// the same instant the drag ends, and whichever ran first decided whether
    /// the gallery jumped. `touchedControls` records that the flag was seen true
    /// at any point DURING this drag, which cannot be raced away.
    static func shouldNavigate(
        isZoomed: Bool,
        isVRSphere: Bool,
        touchedControls: Bool,
        controlsInteracting: Bool
    ) -> Bool {
        if isZoomed { return false }          // panning a zoomed image
        if isVRSphere { return false }        // dragging the VR camera
        if touchedControls { return false }   // this drag was a scrub
        if controlsInteracting { return false }
        return true
    }

    /// `currentIndex` clamped to the current `mediaItems` range. The caller can
    /// pass a shorter array on a later update (item deleted) while @State still
    /// holds the old index, so subscripts must use this instead of `currentIndex`.
    /// Only valid for subscripting when `mediaItems` is non-empty.
    private var safeIndex: Int {
        Self.clampedIndex(currentIndex, count: mediaItems.count)
    }

    /// The currently displayed item, or nil when the gallery is empty.
    private var currentItem: (any MediaItem)? {
        mediaItems.isEmpty ? nil : mediaItems[safeIndex]
    }

    /// Whether the current item is using a VR sphere projection (disables swipe navigation so drag controls the VR camera).
    /// Flat crop projections (SBS/TB/HSBS/HTB) are NOT sphere-based — swipe navigation stays enabled.
    private var isCurrentItemVRSphere: Bool {
        guard !mediaItems.isEmpty else { return false }
        let proj = effectiveVRProjection(for: safeIndex)
        return proj?.requiresSphere == true
    }

    /// Whether ANY VR projection is active (sphere or flat crop). Used for 3D/2D button state.
    private var isCurrentItemVRActive: Bool {
        guard !mediaItems.isEmpty else { return false }
        let proj = effectiveVRProjection(for: safeIndex)
        return proj != nil
    }

    /// Whether the current item is in 2D flat crop mode (non-sphere, non-nil, non-.flat).
    /// .flat means "off" for auto-detected VR items, flat crop means showing single eye.
    private var isCurrentItem2DMode: Bool {
        guard !mediaItems.isEmpty else { return false }
        guard let proj = effectiveVRProjection(for: safeIndex) else { return false }
        return !proj.requiresSphere && proj != .flat
    }

    /// The effective VR projection for the current item (auto-detected or manual override)
    private func effectiveVRProjection(for index: Int) -> VRProjection? {
        guard mediaItems.indices.contains(index) else { return nil }
        return vrProjectionOverrides[index] ?? mediaItems[index].vrProjection
    }
    @State private var wasPlayingBeforeZoom = false
    @State private var slideshowTimer: Timer?
    @State private var showControls = true
    /// Identity of the slide the user is actually looking at, so a host that
    /// APPENDS to (or deletes from) `mediaItems` while the gallery is open
    /// doesn't move them. See `identityKey(for:)` / `reanchorIndex(...)`.
    @State private var anchorKey: String?
    /// Size of the slide area, for the centre-tap test. Zero until the first
    /// layout pass, which `isCenterTap` treats as "centre" so the controls are
    /// never unreachable.
    @State private var containerSize: CGSize = .zero
    @State private var shareItem: Any?
    @State private var showShareSheet = false
    @State private var showFlatProjectionPicker = false
    @State private var currentCaption: String?
    @State private var showCaption = false
    @State private var hideControlsTimer: Timer?
    @State private var controlsHoverTimer: Timer?
    @State private var customSlideshowDuration: TimeInterval?
    @State private var videoSlideStartTime: Date?
    @State private var videoLoopCount: Int = 0
    @State private var isFullscreen = false
    @State private var loopMode: LoopMode = .all
    @State private var autoLoopApplied = false
    /// Guards `slideshowAutoStart` so it fires once per gallery, not on every
    /// re-appear (returning from the fullscreen cover re-runs `.onAppear`).
    @State private var autoStartApplied = false
    @State private var isShuffled = false
    @State private var shuffledIndices: [Int] = []
    @State private var shuffledPosition: Int = 0  // Current position in shuffled order
    /// Manual VR projection override — keyed by item index. Allows treating any video as VR.
    @State private var vrProjectionOverrides: [Int: VRProjection]
    @FocusState private var isFocused: Bool

    /// Scene phase — RE-GUARDS sensitive reveals when the app is backgrounded
    /// while the slideshow stays open (privacy: foregrounding must re-blur).
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    /// Local NSEvent keyDown monitor for arrow/space navigation. SwiftUI's
    /// onKeyPress needs focus that sheets/windows don't reliably grant on
    /// macOS, so the gallery listens at the event level while it's on screen.
    @State private var keyMonitor: Any?
    #endif

    /// Number of adjacent items to preload on each side
    private let preloadCount = 1

    /// Returns indices for current item plus adjacent items for preloading
    /// This limits memory usage by only rendering ~3 items instead of all 600+
    private var visibleIndices: [Int] {
        guard !mediaItems.isEmpty else { return [] }

        var indices: [Int] = []
        let count = mediaItems.count
        let current = safeIndex

        // Add previous items (with wrapping)
        for offset in (1...preloadCount).reversed() {
            let idx = (current - offset + count) % count
            if !indices.contains(idx) {
                indices.append(idx)
            }
        }

        // Add current
        indices.append(current)

        // Add next items (with wrapping)
        for offset in 1...preloadCount {
            let idx = (current + offset) % count
            if !indices.contains(idx) {
                indices.append(idx)
            }
        }

        return indices
    }

    public init(
        mediaItems: [any MediaItem],
        initialIndex: Int = 0,
        configuration: MediaGalleryConfiguration = MediaGalleryConfiguration(),
        onDismiss: @escaping () -> Void,
        onBackToGrid: (() -> Void)? = nil,
        onIndexChange: ((Int) -> Void)? = nil
    ) {
        self.mediaItems = mediaItems
        self.initialIndex = Self.clampedIndex(initialIndex, count: mediaItems.count)
        self.configuration = configuration
        self.onDismiss = onDismiss
        self.onBackToGrid = onBackToGrid
        self.onIndexChange = onIndexChange
        let startIndex = Self.clampedIndex(initialIndex, count: mediaItems.count)
        _currentIndex = State(initialValue: startIndex)
        _vrProjectionOverrides = State(initialValue: configuration.initialVRProjectionOverrides)
        // Seed the slideshow's transport state from the host's configuration.
        // These are INITIAL values: the in-gallery buttons and the short-clip
        // auto-`.one` rule still own the state once the gallery is running.
        _loopMode = State(initialValue: configuration.slideshowInitialLoopMode)
        _isShuffled = State(initialValue: configuration.slideshowShuffled)
        // A gallery that STARTS shuffled needs the same index bookkeeping
        // `toggleShuffle()` builds, or next/previous would walk an empty order.
        _shuffledIndices = State(
            initialValue: configuration.slideshowShuffled
                ? Self.shuffledOrder(count: mediaItems.count, startingAt: startIndex)
                : []
        )
        _shuffledPosition = State(initialValue: 0)
        self.observedOverlay = configuration.sensitiveOverlay ?? .inactive
    }

    /// A shuffled walk over `count` items with `startIndex` pinned to the front,
    /// so shuffling never jumps away from the item that's already on screen.
    static func shuffledOrder(count: Int, startingAt startIndex: Int) -> [Int] {
        guard count > 0 else { return [] }
        var order = Array(0..<count).shuffled()
        if let pos = order.firstIndex(of: startIndex) {
            order.remove(at: pos)
            order.insert(startIndex, at: 0)
        }
        return order
    }

    /// Stable sensitive key for the currently displayed slideshow item, or nil.
    private var currentSensitiveKey: String? {
        (currentItem as? SensitiveOverlayItem)?.sensitiveOverlayKey
    }

    /// Overlay verdict for the current slideshow item (live as the controller publishes).
    private var currentOverlayVerdict: SensitiveOverlayVerdict {
        guard let key = currentSensitiveKey, let overlay = configuration.sensitiveOverlay else { return .none }
        return overlay.overlayVerdict(key)
    }

    /// Stable sensitive keys for EVERY item the slideshow holds (nil-filtered).
    /// The slideshow is opened with the SAME filtered list the grid showed, so
    /// these keys match the grid's — driving an identical bulk-block decision.
    private var sensitiveKeys: [String] {
        mediaItems.compactMap { ($0 as? SensitiveOverlayItem)?.sensitiveOverlayKey }
    }

    /// Whether the WHOLE slideshow should be covered by one persistent bulk
    /// block + Reveal-All. Uses the controller's SHARED `shouldBulkBlock(forKeys:totalCount:)`
    /// gate — the SAME gate the grid uses — so a fully sensitive gallery that
    /// opens straight into the slideshow (Ari / Enter Space) is blocked exactly
    /// like the grid: a persistent, always-on-top Done that is never auto-hidden,
    /// plus an adult-gated Reveal All. Without this the user was STUCK — the
    /// auto-hiding Close sat UNDER the shield with no way out (critical for minors).
    private var shouldBulkBlock: Bool {
        guard let overlay = configuration.sensitiveOverlay else { return false }
        return overlay.shouldBulkBlock(forKeys: sensitiveKeys, totalCount: mediaItems.count)
    }

    /// True when the CURRENT item is sensitive and NOT yet revealed — used to
    /// HARD-BLOCK leak paths (Share / per-item Download) so unrevealed sensitive
    /// media can never be exfiltrated. Non-sensitive items, or items revealed by
    /// a verified adult, share / download normally.
    private var currentItemBlocksExport: Bool {
        currentOverlayVerdict.isShielded
    }

    /// Pure decision for whether the media caption should render, decoupled from
    /// the auto-hiding transport controls. The caption is a host-authored text
    /// description (not media bytes), shown ONLY when the user has toggled it on
    /// and the current slide actually has one. It is suppressed while the whole
    /// gallery is bulk blocked — in that state the transport chrome is suppressed
    /// too and a single block owns the screen, so a floating caption would be
    /// inconsistent. An INDIVIDUALLY shielded item is intentionally NOT gated
    /// here: the transport controls (and their caption toggle) already show for
    /// that case, so the caption stays available exactly where it always was.
    static func shouldShowCaption(showCaption: Bool, caption: String?, shouldBulkBlock: Bool) -> Bool {
        showCaption && caption != nil && !shouldBulkBlock
    }

    /// Bottom inset that places the decoupled caption just ABOVE the transport
    /// controls' footprint — the same spot it held when it lived inside the
    /// controls VStack — WHETHER OR NOT the controls are currently visible. It
    /// mirrors that VStack's bottom composition: the transport row's bottom
    /// padding (140 for video/audio to clear the media transport, else 20), an
    /// approximate transport-row height, and the caption's own 20pt gap above it.
    /// The row height is an estimate (the row is laid out by SwiftUI at runtime),
    /// so the on-screen match is approximate — but the position no longer depends
    /// on the controls being on screen.
    private var captionBottomInset: CGFloat {
        let isAVItem = mediaItems.indices.contains(safeIndex)
            && (mediaItems[safeIndex].type == .video || mediaItems[safeIndex].type == .audio)
        let controlsRowBottomPadding: CGFloat = isAVItem ? 140 : 20
        let approxControlsRowHeight: CGFloat = 56
        let captionGapAboveControls: CGFloat = 20
        return controlsRowBottomPadding + approxControlsRowHeight + captionGapAboveControls
    }

    /// The slide stack: the current item plus its neighbours, with their
    /// swipe gesture. Split out of `body` — see `observingGalleryState`.
    private var slideLayer: some View {
        // Only render current and adjacent items to save memory
        // For 600+ items, rendering all would cause OOM
        ZStack {
            ForEach(visibleIndices, id: \.self) { index in
                let item = mediaItems[index]
                ZoomableMediaView(
                    mediaItem: item,
                    onZoomChanged: { zoomed in
                        handleZoomChanged(zoomed)
                    },
                    isSlideshowPlaying: isSlideshowPlaying,
                    autoPlayVideoOnOpen: configuration.autoPlayVideoOnOpen,
                    showControls: showControls,
                    isCurrentSlide: safeIndex == index,
                    videoLoopCount: safeIndex == index ? videoLoopCount : 0,
                    onVideoComplete: {
                        handleVideoComplete()
                    },
                    onManualPlayTriggered: {
                        // Start slideshow when user manually plays media
                        if !isSlideshowPlaying {
                            startSlideshow()
                        }
                    },
                    vrProjectionOverride: vrProjectionOverrides[index],
                    onVRProjectionChange: { newProjection in
                        vrProjectionOverrides[index] = newProjection
                        configuration.onVRProjectionChange?(mediaItems[index], newProjection)
                    },
                    onVRTapToggleControls: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControls.toggle()
                        }
                        if showControls {
                            scheduleHideControls()
                        } else {
                            cancelHideControls()
                        }
                    },
                    onNextItem: { nextItem(); resetControlsTimer() },
                    onPreviousItem: { previousItem(); resetControlsTimer() },
                    onVRDurationKnown: { dur in
                        guard !autoLoopApplied, dur > 0, dur < 120 else { return }
                        autoLoopApplied = true
                        if loopMode != .one {
                            loopMode = .one
                            syncLoopModeToService()
                        }
                    }
                )
                // OVERLAY-not-baked (slideshow): the full-screen viewer shows
                // the REAL image and lays a blur OVERLAY on top while shielded;
                // a verified adult's reveal removes it instantly (the observed
                // controller publishes). Mirrors the grid cell.
                .modifier(SlideshowSensitiveOverlay(
                    overlay: configuration.sensitiveOverlay,
                    key: (item as? SensitiveOverlayItem)?.sensitiveOverlayKey
                ))
                .opacity(safeIndex == index ? 1 : 0)
                .zIndex(safeIndex == index ? 1 : 0)
                .allowsHitTesting(safeIndex == index)
                #if !os(tvOS)
                .simultaneousGesture(
                    // Navigation gesture - horizontal swipes when not zoomed
                    // Disabled for VR items so drag controls the VR camera instead
                    DragGesture(minimumDistance: Self.swipeMinimumDistance, coordinateSpace: .global)
                        .onChanged { value in
                            // Sample the controls flag DURING the drag, not
                            // just at its end.
                            //
                            // Scrubbing is a horizontal drag, so it also
                            // feeds this simultaneous navigation gesture. The
                            // flag is reliably true while a scrub is in
                            // flight — but the Slider clears it from
                            // onEditingChanged(false) on touch-up, the same
                            // instant onEnded fires here, with no ordering
                            // guarantee between the two. Whenever the slider
                            // won that race, onEnded read `false` and a scrub
                            // paged the gallery: the reported "scrubbing a
                            // little jumps to the next video". Latching
                            // during the drag cannot lose the race, because
                            // the flag is unambiguously true then.
                            if MediaControlsInteractionState.shared.isInteracting {
                                dragTouchedControls = true
                            }
                            // Independent of the flag: a drag that began on
                            // the playback bar is a scrub even if the Slider
                            // never reported editing (iOS 26+ timing).
                            if currentItem?.type == .video || currentItem?.type == .audio,
                               MediaControlsInteractionState.shared
                                .isInsideControls(value.startLocation) {
                                dragTouchedControls = true
                            }
                        }
                        .onEnded { value in
                            let touchedControls = dragTouchedControls
                            dragTouchedControls = false
                            guard Self.shouldNavigate(
                                isZoomed: isZoomed,
                                isVRSphere: isCurrentItemVRSphere,
                                touchedControls: touchedControls,
                                controlsInteracting:
                                    MediaControlsInteractionState.shared.isInteracting
                            ) else { return }
                            guard let direction = Self.swipeDirection(for: value) else { return }
                            if direction < 0 {
                                nextItem()
                            } else {
                                previousItem()
                            }
                        }
                )
                #endif
            }
        }
        .animation(.easeInOut(duration: 0.3), value: currentIndex)
        .transition(.opacity)
        .ignoresSafeArea()
    }

    /// The state observers (index, item list, slideshow interval, playback
    /// service, download state), applied to the slide stack.
    ///
    /// A generic function of its own, not modifiers chained inline in `body`:
    /// `body` is already at the type checker's limit and tvOS's gives up
    /// ("unable to type-check this expression in reasonable time" — hit by
    /// MediaStream 2.15.0 on Enter Space's tvOS archive, and by the same chain
    /// before it). A function body is checked on its own.
    private func observingGalleryState<Content: View>(_ content: Content) -> some View {
        content
        .onChange(of: currentIndex) { _, newIndex in
            handleIndexChanged(newIndex)
        }
        .onChange(of: mediaItems.count) { _, newCount in
            handleItemListChanged(newCount: newCount)
        }
        .onChange(of: configuration.slideshowDuration) { _, _ in
            // The host moved its own interval picker. Drop the in-gallery
            // override so the host's new value actually takes effect —
            // otherwise one use of the play-button context menu would
            // shadow the host for the rest of the gallery's life. The menu
            // keeps its intent: the override still wins until the host
            // changes the value again.
            guard customSlideshowDuration != nil else { return }
            customSlideshowDuration = nil
        }
        .onChange(of: playbackService.currentIndex) { _, newServiceIndex in
            // Sync local index when playback service changes (e.g., from lock screen controls)
            guard playbackService.externalPlaybackMode else { return }
            // Map the service index (within cached items) to the full media items index
            let cachedItems = mediaItems.filter { item in
                (item.type == .video || item.type == .audio) &&
                MediaDownloadManager.shared.isBackgroundPlayable(mediaItem: item)
            }
            guard newServiceIndex < cachedItems.count else { return }
            let cachedItem = cachedItems[newServiceIndex]
            if let fullIndex = mediaItems.firstIndex(where: { $0.id == cachedItem.id }), fullIndex != currentIndex {
                currentIndex = fullIndex
            }
        }
        .onChange(of: playbackService.duration) { _, newDuration in
            guard !autoLoopApplied, newDuration > 0, newDuration < 120 else { return }
            autoLoopApplied = true
            if loopMode != .one {
                loopMode = .one
                syncLoopModeToService()
            }
        }
        .onChange(of: downloadManager.downloadState) { _, newState in
            holdControlsOpenWhileDownloading(newState)
        }
    }

    public var body: some View {
        ZStack {
            configuration.backgroundColor
                .ignoresSafeArea()

            observingGalleryState(slideLayer)

            // Empty state — nothing to render, just a way back out
            if mediaItems.isEmpty {
                emptyStateView
            }

            // Controls on top so they receive taps. SUPPRESSED entirely while the
            // gallery is bulk blocked: the blocked content isn't interactable, and
            // hiding the transport chrome (counter, Share, Download, transport row,
            // auto-hiding Close) guarantees the bulk overlay's persistent Done is
            // the ONLY top-right control — so it can never be shadowed (hittable)
            // and there is exactly ONE Done.
            if configuration.showControls && showControls && !mediaItems.isEmpty && !shouldBulkBlock {
                VStack(spacing: 0) {
                    // Top: Slide counter and buttons
                    HStack {
                        // Slide counter on the left
                        Text("\(safeIndex + 1) / \(mediaItems.count)", bundle: .module)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .mediaStreamGlassCapsule()

                        Spacer()

                        // Right side buttons
                        HStack(spacing: 12) {
                            // Download button for current item only (slideshow mode).
                            // HARD-BLOCK leak path: hidden while the current item is
                            // sensitive and not revealed — unrevealed sensitive media
                            // must never be exported to disk / share.
                            if !currentItemBlocksExport {
                                MediaDownloadButton(
                                    mediaItems: [mediaItems[safeIndex]],
                                    headerProvider: { url in await MediaStreamConfiguration.headersAsync(for: url) }
                                )
                            }

                            // Custom action buttons
                            ForEach(configuration.customActions) { customAction in
                                MediaStreamGlassButton(action: { customAction.action(safeIndex); resetControlsTimer() }) {
                                    Image(systemName: customAction.icon)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.primary)
                                }
                            }

                            // VR mode toggle for video items
                            // Three states: 3D (sphere VR, lit) → 2D (flat crop, lit) → Off (gray)
                            if mediaItems[safeIndex].type == .video {
                                MediaStreamGlassButton(action: {
                                    guard let item = currentItem else { return }
                                    if isCurrentItemVRSphere {
                                        // 3D sphere → 2D flat crop (SBS by default)
                                        let flatProj: VRProjection = {
                                            // If file was auto-detected as SBS/TB, use that flat equivalent
                                            if let autoProj = item.vrProjection {
                                                if autoProj.isSBS { return .sbs }
                                                if autoProj.isTB { return .tb }
                                            }
                                            return .sbs
                                        }()
                                        vrProjectionOverrides[safeIndex] = flatProj
                                        configuration.onVRProjectionChange?(item, flatProj)
                                    } else if isCurrentItem2DMode {
                                        // 2D flat crop → Off
                                        if item.vrProjection != nil {
                                            // Auto-detected as VR — force off with .flat override
                                            vrProjectionOverrides[safeIndex] = .flat
                                            configuration.onVRProjectionChange?(item, .flat)
                                        } else {
                                            // Manually enabled — just clear the override
                                            vrProjectionOverrides.removeValue(forKey: safeIndex)
                                            configuration.onVRProjectionChange?(item, nil)
                                        }
                                    } else {
                                        // Off → 3D sphere (enable with default 360 projection)
                                        vrProjectionOverrides[safeIndex] = .equirectangular360
                                        configuration.onVRProjectionChange?(item, .equirectangular360)
                                    }
                                    resetControlsTimer()
                                }) {
                                    if isCurrentItem2DMode {
                                        // 2D mode: show "2D" label, lit
                                        Text("2D", bundle: .module)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(Color.accentColor)
                                    } else {
                                        // 3D or Off: show 3D icon
                                        Image(systemName: "view.3d")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(isCurrentItemVRSphere ? Color.accentColor : .primary)
                                    }
                                }

                                // Long-press / secondary: projection picker for fine-grained control
                                if isCurrentItemVRActive, let proj = effectiveVRProjection(for: safeIndex), !proj.requiresSphere, proj != .flat {
                                    Button {
                                        showFlatProjectionPicker = true
                                        resetControlsTimer()
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "chevron.up.chevron.down")
                                                .font(.system(size: 10, weight: .semibold))
                                            Text(proj.shortLabel)
                                                .font(.system(size: 12, weight: .medium))
                                        }
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                    }
                                    .buttonStyle(.plain)
                                    .mediaStreamGlassCapsule()
                                }
                            }

                            // Share button. HARD-BLOCK leak path: ABSENT whenever the
                            // current item is sensitive and not revealed, so unrevealed
                            // sensitive media can never be exfiltrated via the share
                            // sheet. Reappears for non-sensitive items or after a
                            // verified adult reveals the current item.
                            if configuration.shouldOfferShareButton(blocksExport: currentItemBlocksExport) {
                                MediaStreamGlassButton(action: { shareCurrentItem(); resetControlsTimer() }) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.primary)
                                }
                                .accessibilityIdentifier("sca.slideshow.share")
                            }

                            // Close/Back button. When a grid exists this is the
                            // Back-to-grid arrow; otherwise a full-dismiss xmark.
                            MediaStreamGlassButton(action: {
                                if let onBackToGrid = onBackToGrid {
                                    onBackToGrid()
                                } else {
                                    onDismiss()
                                }
                            }) {
                                Image(systemName: onBackToGrid != nil ? "arrow.left" : "xmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                            }
                            .accessibilityIdentifier(onBackToGrid != nil ? "sca.slideshow.backToGrid" : "sca.slideshow.close")
                        }
                    }
                    .padding(.leading)
                    .padding(.top)
                    .padding(.trailing)

                    Spacer()

                    // Controls at bottom with extra padding for video/audio controls
                    controlsView
                        .padding(.bottom, (mediaItems[safeIndex].type == .video || mediaItems[safeIndex].type == .audio) ? 140 : 20)
                }
                .allowsHitTesting(true)
            }

            // CAPTION — DECOUPLED from the auto-hiding controls. Once the user
            // toggles the caption on (the toggle still lives inside the controls,
            // `text.bubble`), it STAYS visible on its own layer until they toggle
            // it off, independent of the idle controls timer. It is pinned to the
            // BOTTOM at `captionBottomInset` so it lands in the same place it held
            // when it sat above the transport row — whether or not the controls
            // are currently showing. Visibility is the single pure gate
            // `shouldShowCaption(...)`, which also suppresses the caption while the
            // gallery is bulk blocked (mirroring the controls above, which are
            // likewise suppressed then). An individually shielded item is not
            // gated here — the caption is text, not media bytes, and the controls
            // already show for that case, so behavior is unchanged there.
            if Self.shouldShowCaption(showCaption: showCaption, caption: currentCaption, shouldBulkBlock: shouldBulkBlock),
               let caption = currentCaption {
                VStack(spacing: 0) {
                    Spacer()
                    captionView(caption: caption)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .padding(.bottom, captionBottomInset)
                }
                .allowsHitTesting(true)
            }

            // SLIDESHOW REVEAL CONTROL (the Bug-3 fix): a reveal / verify-age
            // affordance for the shielded full-screen item, pinned to the
            // VERTICAL CENTER of the screen. The transport controls live at the
            // BOTTOM, so the reveal button's frame can never intersect them and
            // both stay independently hittable. Once revealed the verdict flips
            // to `.none` and this overlay disappears.
            //
            // Suppressed while the WHOLE gallery is bulk blocked — that state
            // owns the single Reveal-All + persistent Done in `bulkBlockOverlay`
            // below, so there is exactly ONE reveal affordance and ONE Done.
            if currentOverlayVerdict.isShielded, !mediaItems.isEmpty, !shouldBulkBlock {
                slideshowRevealOverlay
            }

            // Flat crop shield-state MARKER (XCUITest): a zero-size, hidden
            // element carrying the current item's shield state. Kept as its OWN
            // leaf (NOT a modifier on the root ZStack) so it does not turn the
            // whole gallery into a single accessibility element and shadow the
            // reveal button beneath it.
            if let key = currentSensitiveKey {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier(
                        "sca.slideshow.\(key).\(currentOverlayVerdict.isShielded ? "shielded" : "revealed")")
                    .allowsHitTesting(false)
            }

            // Flat crop projection picker overlay
            if showFlatProjectionPicker {
                flatProjectionPickerOverlay
            }

            // BULK BLOCK (v2.7.2 — the slideshow gap): when a majority/threshold
            // of the gallery's items are still shielded, ONE persistent block
            // covers the slideshow with a single adult-gated Reveal-All AND an
            // always-on-top Done. This MIRRORS the grid's `bulkBlockOverlay`
            // (same `sca.bulk.done` / `sca.bulk.revealAll` ids, same block
            // visuals) and is layered LAST so it sits above the per-item shield
            // and the auto-hiding transport chrome — the user (including a minor
            // who can NEVER reveal) can always leave even without revealing.
            if shouldBulkBlock, !mediaItems.isEmpty {
                bulkBlockOverlay
            }

            // PERSISTENT SHIELDED NAV (the per-item-stuck fix): WHENEVER the
            // current item is shielded OR the whole gallery is bulk blocked, a
            // never-auto-hidden top nav bar is layered ABOVE every shield so the
            // user can ALWAYS get out — either Back-to-grid (when a grid exists,
            // `onBackToGrid != nil`) or a full Dismiss. Without this, an
            // individually shielded item (minority sensitive, NOT bulk blocked)
            // covered the auto-hiding transport Close and left the user STUCK
            // with no way out — v2.7.2 only added a persistent Done for the bulk
            // case. The dismiss is an xmark (NOT labelled "Done"), so the bulk
            // case still has EXACTLY ONE element labelled "Done" (sca.bulk.done).
            // Share/Download stay gated off while shielded (no leak).
            if currentOverlayVerdict.isShielded || shouldBulkBlock, !mediaItems.isEmpty {
                persistentShieldedNav
            }
        }
        .contentShape(Rectangle())
        .background(
            // Slide size for the centre-tap test.
            GeometryReader { proxy in
                Color.clear
                    .onAppear { containerSize = proxy.size }
                    .onChange(of: proxy.size) { _, newSize in containerSize = newSize }
            }
        )
        #if os(tvOS)
        // No touch surface on tvOS: a select press has no location, so there
        // is no centre to test — it toggles as it always did.
        .onTapGesture {
            toggleControlsFromTap()
        }
        #else
        .onTapGesture(coordinateSpace: .local) { location in
            // A SINGLE TAP IN THE CENTRE is the one way to toggle the controls.
            // Taps nearer the edges are left alone: they're where a thumb lands
            // while holding the device, and putting the chrome back over the
            // picture is exactly what the user asked to stop happening.
            guard Self.isCenterTap(location, in: containerSize) else { return }
            toggleControlsFromTap()
        }
        #endif
        #if os(macOS)
        .onContinuousHover { phase in
            switch phase {
            case .active:
                if configuration.showControls && !showControls {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showControls = true
                    }
                }
                if configuration.showControls {
                    scheduleHideControls()
                }
            case .ended:
                break
            }
        }
        #endif
        #if os(iOS)
        .statusBar(hidden: true)
        .sheet(isPresented: Binding(
            get: { showShareSheet && shareItem != nil },
            set: { showShareSheet = $0 }
        )) {
            if let item = shareItem {
                ShareSheet(items: [item])
            }
        }
        .fullScreenCover(isPresented: $isFullscreen) {
            // Recreate the full gallery view in fullscreen mode
            MediaGalleryView(
                mediaItems: mediaItems,
                initialIndex: currentIndex,
                configuration: configuration,
                onDismiss: {
                    isFullscreen = false
                },
                onBackToGrid: nil
            )
        }
        #elseif os(macOS)
        .background(
            Group {
                if showShareSheet, let item = shareItem {
                    ShareSheetMac(items: [item], isPresented: $showShareSheet)
                }
            }
        )
        #endif
        .onAppear {
            // Anchor on the opening slide, so the very first insert into the
            // host's list already holds the user's place.
            if anchorKey == nil {
                anchorKey = currentItem.map { Self.identityKey(for: $0) }
            }
            checkAndHandleVideo()
            loadCaption()
            scheduleHideControls()
            setupPlaybackService()
            // Push the seeded transport state onto the playback service — the
            // state itself is seeded in init, but the service is a shared
            // singleton that only learns about it here.
            syncLoopModeToService()
            syncShuffleToService()
            if configuration.slideshowAutoStart && !autoStartApplied {
                autoStartApplied = true
                startSlideshow()
            }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: MediaPlaybackService.shouldPauseForBackgroundNotification)) { _ in
            // Only continue background playback for cached media when background audio is enabled
            guard let currentItem = currentItem else { return }
            guard !MediaDownloadManager.shared.isBackgroundPlayable(mediaItem: currentItem) || !MediaStreamConfiguration.backgroundAudioEnabled else {
                return // Don't stop slideshow for cached media with background audio enabled
            }

            if isSlideshowPlaying {
                stopSlideshow()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: MediaPlaybackService.externalTrackChangedNotification)) { notification in
            // Handle track changes from lock screen/Control Center controls
            guard playbackService.externalPlaybackMode else { return }
            guard let userInfo = notification.userInfo,
                  let cachedIndex = userInfo["index"] as? Int else { return }

            // Map the cached items index to the full media items index
            let cachedItems = mediaItems.filter { item in
                (item.type == .video || item.type == .audio) &&
                MediaDownloadManager.shared.isBackgroundPlayable(mediaItem: item)
            }
            guard cachedIndex < cachedItems.count else { return }
            let cachedItem = cachedItems[cachedIndex]

            if let fullIndex = mediaItems.firstIndex(where: { $0.id == cachedItem.id }), fullIndex != currentIndex {
                // Check if this is a restart request
                let isRestart = userInfo["restart"] as? Bool ?? false
                if isRestart && fullIndex == currentIndex {
                    // Just need to restart current video/audio - increment loop count
                    videoLoopCount += 1
                } else {
                    // Ensure slideshow is "playing" so the new track auto-plays
                    if !isSlideshowPlaying {
                        isSlideshowPlaying = true
                    }
                    withAnimation(.easeInOut(duration: 0.3)) {
                        currentIndex = fullIndex
                    }
                    // No onIndexChange here — assigning currentIndex above
                    // routes through handleIndexChanged, which fires it. Calling
                    // it here too would notify the host twice for one change.
                }
            } else if userInfo["restart"] as? Bool == true {
                // Restart current item
                videoLoopCount += 1
            }
        }
        #endif
        .onDisappear {
            stopSlideshow()
            cancelHideControls()
            cleanupPlaybackService()

            // A scrub-drag that was in flight when the gallery went away never
            // gets its Slider's `onEditingChanged(false)`, so the shared
            // interaction flag would stay raised for the rest of the PROCESS
            // and silently kill swipe navigation in every later gallery.
            // Release it on the way out.
            MediaControlsInteractionState.shared.endInteraction()

            // Ensure idle timer is re-enabled when gallery is dismissed
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
        }
        // BACKGROUND RE-GUARD (privacy): if the app is BACKGROUNDED while the
        // slideshow stays open, drop any view-scoped reveals so returning to the
        // foreground shows sensitive content blurred again. Gate strictly on
        // `.background` — NOT `.inactive` (Control Center pull-down / app
        // switcher peek) — to avoid over-aggressive re-blurring.
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                configuration.sensitiveOverlay?.resetReveals()
            }
        }
        #if os(iOS)
        .onKeyPress(.space) {
            toggleSlideshowFromControl()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            previousItem()
            resetControlsTimer()
            return .handled
        }
        .onKeyPress(.rightArrow) {
            nextItem()
            resetControlsTimer()
            return .handled
        }
        .focusable()
        .focused($isFocused)
        #endif
        .onAppear {
            #if os(iOS)
            isFocused = true
            #endif
            #if os(macOS)
            setupKeyboardNotifications()
            #endif
        }
        .onDisappear {
            #if os(macOS)
            removeKeyboardNotifications()
            #endif
        }
    }

    #if os(macOS)
    // The old implementation observed "mediaGallery*" NotificationCenter
    // names, but nothing ever posted them — macOS keyboard navigation was
    // dead. A local keyDown monitor works regardless of SwiftUI focus.
    private func setupKeyboardNotifications() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Leave modified keys (⌘/⌃/⌥ shortcuts) and text editing alone.
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
                return event
            }
            if NSApp.keyWindow?.firstResponder is NSTextView {
                return event
            }
            switch event.keyCode {
            case 123: // left arrow
                previousItem()
                resetControlsTimer()
                return nil
            case 124: // right arrow
                nextItem()
                resetControlsTimer()
                return nil
            case 49: // space — play/pause the slideshow
                toggleSlideshowFromControl()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyboardNotifications() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }
    #endif

    /// Shown when `mediaItems` is empty — none of the gallery controls are safe
    /// to build without at least one item, so just offer a way back out.
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            Text("No Media", bundle: .module)
                .font(.headline)
                .foregroundStyle(.primary)

            MediaStreamGlassButton(action: {
                if let onBackToGrid = onBackToGrid {
                    onBackToGrid()
                } else {
                    onDismiss()
                }
            }) {
                Image(systemName: onBackToGrid != nil ? "arrow.left" : "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
            }
        }
    }

    /// Projection picker overlay for flat crop VR modes (SBS/TB/HSBS/HTB).
    /// Mirrors VRVideoPlayerView's projectionPickerOverlay but works outside the sphere renderer.
    private var flatProjectionPickerOverlay: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showFlatProjectionPicker = false
                    }
                }

            VStack(spacing: 2) {
                Text("Projection", bundle: .module)
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding(.bottom, 8)

                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(VRProjection.allCases, id: \.self) { proj in
                            let currentProj = effectiveVRProjection(for: safeIndex) ?? .equirectangular360
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showFlatProjectionPicker = false
                                }
                                guard let item = currentItem else { return }
                                vrProjectionOverrides[safeIndex] = proj
                                configuration.onVRProjectionChange?(item, proj)
                            } label: {
                                HStack {
                                    Text(proj.displayName)
                                        .foregroundColor(.white)
                                    Spacer()
                                    if proj == currentProj {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(.cyan)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(proj == currentProj ? Color.white.opacity(0.15) : Color.clear)
                                )
                            }
                            #if os(macOS)
                            .buttonStyle(.plain)
                            #endif
                        }
                    }
                }
            }
            .padding(20)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
            )
            .frame(maxWidth: 260, maxHeight: 420)
        }
    }

    /// Full-slideshow sensitive block with a single Reveal-All AND an
    /// always-on-top Done — the slideshow counterpart to the grid's
    /// `bulkBlockOverlay`. The block visuals + touch-absorber sit BELOW the Done
    /// chip in the ZStack so the dismiss affordance is never captured, and the
    /// whole block is layered ABOVE the per-item shield and the auto-hiding
    /// transport chrome. The Reveal-All button is adult-gated by the controller
    /// (`canRevealKey`), so a minor sees only the block + Done and can always
    /// leave without revealing (essential for minors). Carries the SAME
    /// accessibility ids as the grid (`sca.bulk.done` / `sca.bulk.revealAll`).
    private var bulkBlockOverlay: some View {
        let overlay = configuration.sensitiveOverlay ?? .inactive
        let canReveal = sensitiveKeys.contains { overlay.canRevealKey($0) }
        return ZStack {
            // Visual blur + scrim. The absorber catches stray taps on the hidden
            // slideshow content (including the transport chrome beneath), but the
            // Done chip drawn AFTER it in the ZStack stays hittable on top.
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            Rectangle().fill(Color.black.opacity(0.05)).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityIdentifier("sca.bulk.absorber")

            VStack(spacing: 14) {
                Image(systemName: "eye.slash.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Sensitive Content", bundle: .module)
                    .font(.headline)
                Text(canReveal
                     ? "This gallery contains sensitive media. Tap Reveal All to view it."
                     : "This gallery contains sensitive media and can't be revealed on this account.",
                     bundle: .module)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                if canReveal {
                    Button {
                        overlay.revealAllAction()
                        // The transport is suppressed while the block is up (see
                        // the `!shouldBulkBlock` gate on the controls overlay),
                        // but its idle countdown keeps running behind the shield —
                        // so a user who reads the warning for longer than
                        // `controlsIdleTimeout` used to clear the block and land
                        // on a slideshow with NO controls at all. Revealing is an
                        // interaction with an on-screen control, so restart the
                        // countdown and bring the chrome back, exactly as every
                        // other control's action does.
                        resetControlsTimer()
                    } label: {
                        Label(String(localized: "Reveal All", bundle: .module), systemImage: "eye.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("sca.bulk.revealAll")
                }
            }
            .padding(20)

            // Always-reachable Done — ON TOP of the block so it is never captured
            // by the touch-absorber. This is the ONLY way out of a fully sensitive
            // slideshow (the auto-hiding Close sits under the shield). It calls
            // `onDismiss` to fully LEAVE the gallery rather than `onBackToGrid` —
            // a fully-blocked gallery has nothing un-shielded to return to in the
            // grid (which would just be bulk blocked too), so the user exits
            // outright instead of being bounced to a second identical block.
            VStack {
                HStack {
                    Spacer()
                    Button(String(localized: "Done", bundle: .module)) { onDismiss() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("sca.bulk.done")
                }
                Spacer()
            }
            // Keep the Done clear of the status-bar / notch region and the
            // slideshow's auto-hiding Close button so its hit center is always
            // in-bounds and on top (the slideshow hides its status bar, so a
            // top-edge button can otherwise land under the unsafe area and read
            // as not-hittable to XCUITest).
            .padding(.top, 56)
            .padding(.trailing, 16)
        }
        .transition(.opacity)
    }

    /// ALWAYS-VISIBLE, never-auto-hidden top nav bar shown whenever the current
    /// item is shielded (per-item) OR the whole gallery is bulk blocked. Layered
    /// ABOVE the sensitive shield so the user can ALWAYS leave: a Back-to-grid
    /// arrow when a grid exists (`onBackToGrid != nil`) and a Dismiss xmark that
    /// calls `onDismiss`. This is the fix for an individually shielded item that
    /// previously hid the auto-hiding transport Close beneath the shield, leaving
    /// the user stuck. The dismiss uses an xmark icon (NOT labelled "Done") so
    /// the bulk-block state still exposes exactly ONE element labelled "Done"
    /// (the block's `sca.bulk.done`). No Share/Download here — leak gating holds.
    private var persistentShieldedNav: some View {
        VStack {
            HStack(spacing: 12) {
                // Back-to-grid — ONLY when there is a grid to return to. Returns
                // to the thumbnail grid rather than fully dismissing.
                if let onBackToGrid = onBackToGrid {
                    MediaStreamGlassButton(action: { onBackToGrid() }) {
                        Image(systemName: "arrow.left")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .accessibilityIdentifier("sca.slideshow.persistentBack")
                }

                Spacer()

                // Dismiss — fully LEAVE the gallery. Present whenever the user
                // is under a per-item shield so they are never stuck. In the
                // BULK case the `bulkBlockOverlay` already owns the top-right
                // dismiss (`sca.bulk.done`); suppressing this xmark there keeps
                // exactly ONE top-right exit and avoids shadowing that Done.
                if !shouldBulkBlock {
                    MediaStreamGlassButton(action: { onDismiss() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .accessibilityIdentifier("sca.slideshow.persistentDismiss")
                }
            }
            .padding(.leading)
            .padding(.top)
            .padding(.trailing)

            Spacer()
        }
        .transition(.opacity)
    }

    /// Reveal / verify-age control for a shielded full-screen item. Pinned to
    /// the VERTICAL CENTER so it never collides with the bottom transport row
    /// (Bug-3). A SINGLE tap reveals the current item (verified adult) or
    /// launches the age request (undetermined). Carries a stable accessibility
    /// identifier so an XCUITest can tap it and assert no overlap with controls.
    @ViewBuilder
    private var slideshowRevealOverlay: some View {
        let overlay = configuration.sensitiveOverlay ?? .inactive
        let key = currentSensitiveKey ?? ""
        VStack {
            Spacer()
            if overlay.canRevealKey(key) {
                Button {
                    overlay.revealKey(key)
                } label: {
                    Text("Show Anyway", bundle: .module)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(.ultraThinMaterial))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sca.slideshow.reveal")
            } else if overlay.canVerifyKey(key) {
                Button {
                    isRequestingSlideshowVerification = true
                    Task {
                        let verified = await overlay.requestVerification()
                        isRequestingSlideshowVerification = false
                        if verified { overlay.revealAllAction() }
                    }
                } label: {
                    Text(isRequestingSlideshowVerification ? "…" : "Verify Age", bundle: .module)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(.ultraThinMaterial))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .disabled(isRequestingSlideshowVerification)
                .accessibilityIdentifier("sca.slideshow.verify")
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controlsView: some View {
        // All controls in one row
        HStack(spacing: 16) {
            // Previous button
            MediaStreamGlassButton(action: { previousItem(); resetControlsTimer() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
            }

            // Shuffle toggle button
            MediaStreamGlassButton(action: { toggleShuffle(); resetControlsTimer() }) {
                Image(systemName: isShuffled ? "shuffle" : "shuffle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isShuffled ? Color.accentColor : .primary)
            }

            // Loop mode toggle button
            MediaStreamGlassButton(action: { cycleLoopMode(); resetControlsTimer() }) {
                Image(systemName: loopMode.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(loopMode == .off ? .primary : Color.accentColor)
            }

            // Slideshow Play/Pause button with duration context menu
            MediaStreamGlassButton(action: { toggleSlideshowFromControl() }, size: 44) {
                Image(systemName: isSlideshowPlaying ? "stop.fill" : "play.square.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .contextMenu {
                Text("Slideshow Duration", bundle: .module)
                Divider()
                Button(String(localized: "3 seconds", bundle: .module)) {
                    customSlideshowDuration = 3.0
                    if !isSlideshowPlaying {
                        startSlideshow()
                    }
                }
                Button(String(localized: "5 seconds", bundle: .module)) {
                    customSlideshowDuration = 5.0
                    if !isSlideshowPlaying {
                        startSlideshow()
                    }
                }
                Button(String(localized: "7 seconds", bundle: .module)) {
                    customSlideshowDuration = 7.0
                    if !isSlideshowPlaying {
                        startSlideshow()
                    }
                }
                Button(String(localized: "10 seconds", bundle: .module)) {
                    customSlideshowDuration = 10.0
                    if !isSlideshowPlaying {
                        startSlideshow()
                    }
                }
                Button(String(localized: "20 seconds", bundle: .module)) {
                    customSlideshowDuration = 20.0
                    if !isSlideshowPlaying {
                        startSlideshow()
                    }
                }
                Button(String(localized: "30 seconds", bundle: .module)) {
                    customSlideshowDuration = 30.0
                    if !isSlideshowPlaying {
                        startSlideshow()
                    }
                }
                Button(String(localized: "1 minute", bundle: .module)) {
                    customSlideshowDuration = 60.0
                    if !isSlideshowPlaying {
                        startSlideshow()
                    }
                }
                if customSlideshowDuration != nil {
                    Divider()
                    Button(String(localized: "Reset to Default", bundle: .module)) { customSlideshowDuration = nil }
                }
            }

            // PiP toggle button - only show for video when cached and background enabled
            #if canImport(UIKit) && !os(macOS)
            let showPiP = currentItem.map { item in
                item.type == .video
                    && MediaDownloadManager.shared.isCached(mediaItem: item)
                    && MediaStreamConfiguration.backgroundAudioEnabled
                    && !MediaStreamConfiguration.encryptDownloads
            } ?? false
            if showPiP {
                MediaStreamGlassButton(action: { playbackService.togglePiP(); resetControlsTimer() }) {
                    Image(systemName: playbackService.isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            #endif

            // Caption toggle button (if caption exists)
            if currentCaption != nil {
                MediaStreamGlassButton(action: { withAnimation { showCaption.toggle() }; resetControlsTimer() }) {
                    Image(systemName: showCaption ? "text.bubble.fill" : "text.bubble")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }

            // Next button
            MediaStreamGlassButton(action: { nextItem(); resetControlsTimer() }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
            }
        }
    }

    private func toggleShuffle() {
        isShuffled.toggle()
        if isShuffled {
            // Create shuffled indices starting from current position
            shuffledIndices = Self.shuffledOrder(count: mediaItems.count, startingAt: currentIndex)
            shuffledPosition = 0
        } else {
            shuffledIndices = []
            shuffledPosition = 0
        }
        // Sync with playback service
        playbackService.toggleShuffle()
        // Let the host persist the user's choice
        configuration.onShuffleChange?(isShuffled)
    }

    private func cycleLoopMode() {
        loopMode = loopMode.next()
        // Sync with playback service
        syncLoopModeToService()
        // Let the host persist the user's choice
        configuration.onLoopModeChange?(loopMode)
    }

    /// Re-shuffle indices for next loop iteration (doesn't start with current)
    private func reshuffleIndices() {
        shuffledIndices = Array(0..<mediaItems.count).shuffled()
    }

    // MARK: - Background Playback Service Integration
    // Background playback is only enabled for locally cached media.
    // iOS kills the rclone rc server when backgrounded, so remote URLs don't work.
    // See MediaDownloadManager for local caching support.

    /// Setup the playback service for background audio/video playback
    /// Only includes cached items when background audio is enabled
    private func setupPlaybackService() {
        guard let currentItem = currentItem else {
            playbackService.externalPlaybackMode = false
            return
        }

        // Only enable background playback for cached items when background audio is enabled
        // Background audio is disabled when encryptDownloads is true
        guard MediaDownloadManager.shared.isBackgroundPlayable(mediaItem: currentItem) && MediaStreamConfiguration.backgroundAudioEnabled else {
            playbackService.externalPlaybackMode = false
            return
        }

        // Filter to only cached video/audio items
        let cachedItems = mediaItems.filter { item in
            (item.type == .video || item.type == .audio) &&
            MediaDownloadManager.shared.isBackgroundPlayable(mediaItem: item)
        }

        guard !cachedItems.isEmpty else {
            playbackService.externalPlaybackMode = false
            return
        }

        // Find the start index within cached items
        let startIndex = cachedItems.firstIndex(where: { $0.id == currentItem.id }) ?? 0

        // Set up the playlist with cached items
        playbackService.setPlaylist(cachedItems, startIndex: startIndex)
        playbackService.externalPlaybackMode = true

        // Track changes from external controls will be observed via playbackService.currentIndex
        // The onChange handler for playbackService.currentIndex syncs our local state
        playbackService.onTrackChanged = nil

        // Update Now Playing info with artwork for lock screen/Control Center
        Task {
            await playbackService.updateNowPlayingForCurrentItem()
        }
    }

    /// Cleanup playback service when gallery is dismissed
    private func cleanupPlaybackService() {
        playbackService.externalPlaybackMode = false
        playbackService.onTrackChanged = nil
    }

    /// Sync local loop mode to the playback service
    private func syncLoopModeToService() {
        let serviceMode: PlaybackLoopMode
        switch loopMode {
        case .off: serviceMode = .off
        case .all: serviceMode = .all
        case .one: serviceMode = .one
        }
        playbackService.loopMode = serviceMode
    }

    /// Sync local shuffle state to the playback service. The service only
    /// exposes a *toggle*, so drive it to the value we hold rather than
    /// flipping it blind.
    private func syncShuffleToService() {
        guard playbackService.isShuffled != isShuffled else { return }
        playbackService.toggleShuffle()
    }

    private func captionView(caption: String) -> some View {
        ScrollView {
            Text(caption)
                .font(.body)
                .foregroundStyle(.primary)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                #if !os(tvOS)
                .textSelection(.enabled)
                #endif
        }
        .frame(maxHeight: 150) // Limit height to make it scrollable
        .mediaStreamGlassCard(cornerRadius: 8)
        .padding(.horizontal)
    }

    private func handleZoomChanged(_ zoomed: Bool) {
        isZoomed = zoomed

        if zoomed {
            // Zooming in - save state and stop slideshow
            if isSlideshowPlaying {
                wasPlayingBeforeZoom = true
                stopSlideshow()
            }
        } else {
            // Zooming out - resume slideshow if it was playing before
            if wasPlayingBeforeZoom {
                wasPlayingBeforeZoom = false
                startSlideshow()
            }
        }
    }

    private func handleVideoComplete() {
        print("📺 handleVideoComplete called. isSlideshowPlaying: \(isSlideshowPlaying)")

        guard isSlideshowPlaying else {
            print("📺 Not advancing - slideshow not playing")
            return
        }

        print("📺 Video completed - ALWAYS waiting for full completion before advancing")

        // Add a delay after video completes to ensure last frame is visible
        // AND to prevent the crossfade from cutting off the video
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second pause to let video fully finish

            await MainActor.run {
                guard self.isSlideshowPlaying else { return } // Check again in case stopped

                // ALWAYS advance after video completes - videos must play to completion
                print("📺 ✅ Video fully completed - advancing to next slide after pause")
                self.videoSlideStartTime = nil
                // Don't reset videoLoopCount here - nextItemAfterVideoCompletion will increment it
                // Resetting then incrementing synchronously (1→0→1) causes SwiftUI onChange to miss the change

                // Now animate the transition after the pause
                self.nextItemAfterVideoCompletion()
            }
        }
    }

    /// Show or hide the controls in response to a tap the caller has already
    /// decided counts (centre tap on touch platforms, any select on tvOS).
    private func toggleControlsFromTap() {
        guard configuration.showControls else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
        if showControls {
            scheduleHideControls()
        } else {
            cancelHideControls()
        }
    }

    /// Hold the controls open for the duration of a download so the progress
    /// stays readable — but don't RAISE them: the download was started from the
    /// controls, and if the user has since dismissed them they asked for the
    /// content, not the chrome.
    ///
    /// A method with nested conditions, not an inline `if case …, showControls`:
    /// that combined pattern inside the body's modifier chain is what the tvOS
    /// type checker gave up on ("unable to type-check this expression in
    /// reasonable time", MediaStream 2.15.0).
    private func holdControlsOpenWhileDownloading(_ state: DownloadState) {
        guard showControls else { return }
        if case .downloading = state {
            cancelHideControls()
        }
    }

    /// The item list changed under the gallery. HOLD THE USER'S PLACE: find the
    /// slide they were on by identity and follow it to its new index, rather
    /// than keeping a positional index that an insert has already invalidated.
    /// Clamping (the old behaviour, now the fallback) is only right when the
    /// anchored item is gone, e.g. it was the one deleted.
    ///
    /// A method, not an inline closure: the body's modifier chain is already at
    /// the type checker's limit on tvOS, and this handler grew past it.
    private func handleItemListChanged(newCount: Int) {
        let keys = mediaItems.map { Self.identityKey(for: $0) }
        let resolved = Self.reanchorIndex(
            anchorKey: anchorKey,
            keys: keys,
            currentIndex: currentIndex
        )
        // A shuffled walk is a permutation of the OLD count, so it can't
        // survive a resize: rebuild it around where the user is.
        if isShuffled {
            shuffledIndices = Self.shuffledOrder(count: newCount, startingAt: resolved)
            shuffledPosition = 0
        }
        if resolved != currentIndex {
            currentIndex = resolved
        } else {
            // Same index, but the item under it may have changed (the anchor
            // was deleted) — keep the anchor truthful.
            anchorKey = currentItem.map { Self.identityKey(for: $0) } ?? anchorKey
        }
    }

    private func handleIndexChanged(_ newIndex: Int) {
        autoLoopApplied = false
        // THE index-change notification, fired from the one place every index
        // change funnels through (`.onChange(of: currentIndex)`).
        //
        // It was previously called ad-hoc from four movement functions
        // (nextItem, nextItemAfterVideoCompletion, previousItem, the
        // remote-command handler). Those cover deliberate navigation, but not
        // every way the index actually moves: the count-change CLAMP and the
        // playback-service SYNC both assign `currentIndex` and notified nobody,
        // so a host driving per-item UI off this — say a favorite button
        // reflecting the current slide — silently went stale whenever the index
        // moved for either of those reasons.
        //
        // Firing from the choke point instead makes the contract simple and
        // total: the host is told exactly once, for every change, whatever
        // caused it. The four ad-hoc calls are gone; they all assign
        // `currentIndex`, so they still notify — through here.
        onIndexChange?(newIndex)
        // Follow the new slide, so a later insert/delete re-anchors on THIS one.
        anchorKey = currentItem.map { Self.identityKey(for: $0) } ?? anchorKey
        checkAndHandleVideo()
        loadCaption()
        // A slide change is not the user's interaction: it neither brings the
        // controls back nor restarts their auto-hide countdown. Restarting it
        // here meant that with slides shorter than the countdown, controls that
        // were up when a slideshow was running never went away.

        // Sync current index to the playback service (for background controls)
        if playbackService.externalPlaybackMode, mediaItems.indices.contains(newIndex) {
            // Find the index within the cached items playlist
            let cachedItems = mediaItems.filter { item in
                (item.type == .video || item.type == .audio) &&
                MediaDownloadManager.shared.isBackgroundPlayable(mediaItem: item)
            }
            let currentItem = mediaItems[newIndex]
            if let cachedIndex = cachedItems.firstIndex(where: { $0.id == currentItem.id }) {
                // Update the service's current index to match our gallery position
                playbackService.currentIndex = cachedIndex
            }
        }

        // Update Now Playing info for the new media item
        Task {
            await playbackService.updateNowPlayingForCurrentItem()
        }
    }

    private func loadCaption() {
        // Capture values to avoid referencing self in detached task
        let index = safeIndex
        guard mediaItems.indices.contains(index) else {
            // Clear the caption TEXT, but PERSIST the user's showCaption choice:
            // the toggle survives slide changes, so a captioned slide reached
            // later re-shows automatically. A slide with no caption simply shows
            // nothing (currentCaption == nil), per `shouldShowCaption`.
            currentCaption = nil
            return
        }
        let item = mediaItems[index]
        let itemId = item.id

        // Use detached task to ensure caption loading doesn't block UI
        Task.detached(priority: .userInitiated) {
            let caption = await item.getCaption()

            await MainActor.run {
                // Only update if we're still on the same item (user may have swiped
                // or the items array may have changed underneath us)
                guard self.mediaItems.indices.contains(index),
                      self.safeIndex == index,
                      self.mediaItems[index].id == itemId else {
                    return
                }

                if let caption = caption {
                    self.currentCaption = caption
                } else {
                    // No caption on this slide: clear the TEXT only. The user's
                    // showCaption choice persists across slides, so swiping past a
                    // caption-less slide no longer dismisses the caption — it
                    // reappears on the next slide that has one.
                    self.currentCaption = nil
                }
            }
        }
    }

    private func checkAndHandleVideo() {
        // Video/audio playback is handled by ZoomableMediaView
        // Just track slideshow state for videos and audio
        guard let currentItem = currentItem else { return }
        if currentItem.type == .video || currentItem.type == .audio {
            if isSlideshowPlaying {
                videoSlideStartTime = Date()
                videoLoopCount = 0
                print("📺 Video/audio slide started during slideshow")
            }
        }
    }

    private func toggleSlideshow() {
        if isSlideshowPlaying {
            stopSlideshow()
        } else {
            startSlideshow()
        }
    }

    /// The play button and the space bar. Starting hides the controls and must
    /// leave them hidden (`resetControlsTimer()` after the toggle put them
    /// straight back over the slideshow); stopping brings them up. A start that
    /// didn't take (zoomed in) counts as stopped, so the controls stay reachable.
    private func toggleSlideshowFromControl() {
        toggleSlideshow()
        if !isSlideshowPlaying {
            resetControlsTimer()
        }
    }

    private func startSlideshow() {
        guard !isZoomed, let currentItem = currentItem else { return }
        isSlideshowPlaying = true

        // Disable idle timer to prevent device from sleeping during slideshow
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif

        // Auto-hide controls when slideshow starts
        withAnimation(.easeOut(duration: 0.3)) {
            showControls = false
        }
        cancelHideControls()

        // For videos and audio, record start time for duration tracking
        if currentItem.type == .video || currentItem.type == .audio {
            videoSlideStartTime = Date()
            videoLoopCount = 0
            print("📺 Slideshow started on video/audio - will play to completion")
        } else if currentItem.type == .image || currentItem.type == .animatedImage {
            // Only schedule timer for images and animated images
            Task {
                await scheduleSlideshowTimer()
            }
        }
    }

    private func pauseSlideshow() {
        slideshowTimer?.invalidate()
        slideshowTimer = nil
    }

    private func stopSlideshow() {
        isSlideshowPlaying = false
        pauseSlideshow()
        videoSlideStartTime = nil
        videoLoopCount = 0

        // Re-enable idle timer when slideshow stops
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    private func scheduleSlideshowTimer() async {
        slideshowTimer?.invalidate()

        guard let currentItem = currentItem else { return }
        let baseDuration = customSlideshowDuration ?? configuration.slideshowDuration
        var duration = baseDuration

        // Videos and audio handle their own completion via onVideoComplete callback
        // Don't schedule a timer for videos or audio
        if currentItem.type == .video || currentItem.type == .audio {
            return
        }

        if currentItem.type == .animatedImage {
            if let animDuration = await currentItem.getAnimatedImageDuration() {
                duration = AnimatedImageHelper.calculateSlideshowDuration(
                    animationDuration: animDuration,
                    minimumDuration: baseDuration
                )
            }
        }

        await MainActor.run {
            slideshowTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { _ in
                Task { @MainActor [self] in
                    if self.isSlideshowPlaying && !self.isZoomed {
                        self.nextItem()
                    }
                }
            }
        }
    }

    private func nextItem() {
        guard !mediaItems.isEmpty else { return }
        let newIndex: Int

        if isShuffled {
            // In shuffle mode, advance through shuffled order
            let nextPosition = shuffledPosition + 1

            if nextPosition >= shuffledIndices.count {
                // Reached end of shuffled list
                switch loopMode {
                case .off:
                    stopSlideshow()
                    return
                case .all:
                    // Re-shuffle for next loop iteration
                    reshuffleIndices()
                    shuffledPosition = 0
                    newIndex = shuffledIndices[0]
                case .one:
                    // Stay on current item (will be handled by video completion separately)
                    return
                }
            } else {
                shuffledPosition = nextPosition
                newIndex = shuffledIndices[nextPosition]
            }
        } else {
            // Normal sequential order
            let nextIndex = currentIndex + 1

            if nextIndex >= mediaItems.count {
                // Reached end of list
                switch loopMode {
                case .off:
                    stopSlideshow()
                    return
                case .all:
                    newIndex = 0
                case .one:
                    // Stay on current item
                    return
                }
            } else {
                newIndex = nextIndex
            }
        }

        // If the new index is the same as current (single item with loop all),
        // for images/animated images: just reschedule the timer to show again
        // for videos/audio: increment videoLoopCount to trigger replay
        if newIndex == currentIndex {
            let item = mediaItems[safeIndex]
            if item.type == .video || item.type == .audio {
                videoLoopCount += 1
            }
            // For images, reschedule timer to continue the slideshow on same item
            if isSlideshowPlaying {
                scheduleNextItemTimer()
            }
            return
        }

        withAnimation(.easeInOut(duration: 0.3)) {
            currentIndex = newIndex
        }

        // Notification happens in handleIndexChanged — assigning currentIndex
        // above routes through it. Calling it here too would double-notify.

        if isSlideshowPlaying {
            scheduleNextItemTimer()
        }
    }

    private func nextItemAfterVideoCompletion() {
        guard !mediaItems.isEmpty else { return }
        // Loop one mode: replay the same video/audio
        if loopMode == .one {
            videoLoopCount += 1
            return
        }

        // Special transition for videos that doesn't start animation until called
        // This ensures video plays to completion before crossfade starts
        let newIndex: Int

        if isShuffled {
            let nextPosition = shuffledPosition + 1

            if nextPosition >= shuffledIndices.count {
                switch loopMode {
                case .off:
                    stopSlideshow()
                    return
                case .all:
                    // Re-shuffle for next loop iteration
                    reshuffleIndices()
                    shuffledPosition = 0
                    newIndex = shuffledIndices[0]
                case .one:
                    return
                }
            } else {
                shuffledPosition = nextPosition
                newIndex = shuffledIndices[nextPosition]
            }
        } else {
            let nextIndex = currentIndex + 1

            if nextIndex >= mediaItems.count {
                switch loopMode {
                case .off:
                    stopSlideshow()
                    return
                case .all:
                    newIndex = 0
                case .one:
                    return
                }
            } else {
                newIndex = nextIndex
            }
        }

        // If the new index is the same as current (single item with loop all),
        // increment videoLoopCount to trigger replay instead of setting same index
        if newIndex == currentIndex {
            videoLoopCount += 1
            return
        }

        withAnimation(.easeInOut(duration: 0.3)) {
            currentIndex = newIndex
        }

        // Notification happens in handleIndexChanged — assigning currentIndex
        // above routes through it. Calling it here too would double-notify.

        if isSlideshowPlaying {
            scheduleNextItemTimer()
        }
    }

    private func previousItem() {
        guard !mediaItems.isEmpty else { return }
        let newIndex: Int

        if isShuffled {
            let prevPosition = shuffledPosition - 1

            if prevPosition < 0 {
                switch loopMode {
                case .off:
                    // Can't go back further
                    return
                case .all:
                    shuffledPosition = shuffledIndices.count - 1
                    newIndex = shuffledIndices[shuffledPosition]
                case .one:
                    return
                }
            } else {
                shuffledPosition = prevPosition
                newIndex = shuffledIndices[prevPosition]
            }
        } else {
            let prevIndex = currentIndex - 1

            if prevIndex < 0 {
                switch loopMode {
                case .off:
                    return
                case .all:
                    newIndex = mediaItems.count - 1
                case .one:
                    return
                }
            } else {
                newIndex = prevIndex
            }
        }

        withAnimation(.easeInOut(duration: 0.3)) {
            currentIndex = newIndex
        }

        // Notification happens in handleIndexChanged — assigning currentIndex
        // above routes through it. Calling it here too would double-notify.

        if isSlideshowPlaying {
            scheduleNextItemTimer()
        }
    }

    /// Helper to schedule timer based on current item type
    private func scheduleNextItemTimer() {
        guard let item = currentItem else { return }
        // Schedule timer for images and animated images
        // Videos/audio handle their own completion via onVideoComplete
        if item.type == .image || item.type == .animatedImage {
            Task {
                await scheduleSlideshowTimer()
            }
        }
        // Videos and audio will play automatically via shouldAutoplay
        // No timer needed - completion callback will advance
    }

    private func shareCurrentItem() {
        guard let currentItem = currentItem else { return }
        // Gate the PATH as well as the button, so a caller that reaches this
        // directly can't bypass either gate. The button above was already
        // hidden; this is the defense-in-depth half that was missing.
        guard configuration.shouldOfferShareButton(blocksExport: currentItemBlocksExport) else {
            print("🛡️ Slideshow share blocked — host opted out or item is shielded")
            return
        }
        Task {
            // First try getShareableItem() which should return original format
            if let shareableItem = await currentItem.getShareableItem() {
                // Check if it's already a file URL (original format preserved)
                if let url = shareableItem as? URL {
                    print("📤 Slideshow share - File URL (original format): \(url.path)")
                    print("📤 File extension: \(url.pathExtension)")
                    await MainActor.run {
                        shareItem = url
                        showShareSheet = true
                    }
                    return
                }

                // If it returned an image object, we need to create a temp file
                #if os(iOS) || os(tvOS)
                if let image = shareableItem as? UIImage {
                    print("📤 Slideshow share - Got UIImage, creating temp file")
                    if let tempURL = await createTemporaryImageFile(from: image, isAnimated: currentItem.type == .animatedImage) {
                        await MainActor.run {
                            shareItem = tempURL
                            showShareSheet = true
                        }
                    }
                    return
                }
                #elseif os(macOS)
                if let image = shareableItem as? NSImage {
                    print("📤 Slideshow share - Got NSImage, creating temp file")
                    if let tempURL = await createTemporaryImageFile(from: image, isAnimated: currentItem.type == .animatedImage) {
                        await MainActor.run {
                            shareItem = tempURL
                            showShareSheet = true
                        }
                    }
                    return
                }
                #endif

                // Unknown type, share as-is
                print("📤 Slideshow share - Unknown type: \(type(of: shareableItem))")
                await MainActor.run {
                    shareItem = shareableItem
                    showShareSheet = true
                }
            } else {
                print("⚠️ getShareableItem() returned nil, cannot share")
            }
        }
    }

    private func createTemporaryImageFile(from image: PlatformImage, isAnimated: Bool) async -> URL? {
        let tempDir = FileManager.default.temporaryDirectory
        let filename = "\(UUID().uuidString).png"
        let tempURL = tempDir.appendingPathComponent(filename)

        #if os(iOS) || os(tvOS)
        guard let data = image.pngData() else {
            print("⚠️ Failed to create PNG data from UIImage")
            return nil
        }
        #elseif os(macOS)
        guard let tiffData = image.tiffRepresentation,
              let bitmapRep = NSBitmapImageRep(data: tiffData),
              let data = bitmapRep.representation(using: .png, properties: [:]) else {
            print("⚠️ Failed to create PNG data from NSImage")
            return nil
        }
        #endif

        do {
            try data.write(to: tempURL, options: [.atomic, .completeFileProtection])
            print("✅ Created temporary PNG file: \(tempURL.path) (\(data.count) bytes)")
            return tempURL
        } catch {
            print("⚠️ Failed to write temporary image file: \(error)")
            return nil
        }
    }

    /// How long the controls stay up with no interaction before they hide
    /// themselves. The content is the point of the slideshow, so this is short
    /// enough to get out of the way on its own.
    static let controlsIdleTimeout: TimeInterval = 10.0

    private func scheduleHideControls() {
        cancelHideControls()
        // Don't start auto-dismiss timer while projection picker is open
        guard !showFlatProjectionPicker else { return }
        hideControlsTimer = Timer.scheduledTimer(withTimeInterval: Self.controlsIdleTimeout, repeats: false) { _ in
            Task { @MainActor [self] in
                // Don't hide controls while downloading or while projection picker is open
                if case .downloading = MediaDownloadManager.shared.downloadState {
                    return
                }
                guard !self.showFlatProjectionPicker else { return }
                withAnimation(.easeOut(duration: 0.3)) {
                    self.showControls = false
                }
            }
        }
    }

    private func cancelHideControls() {
        hideControlsTimer?.invalidate()
        hideControlsTimer = nil
    }

    /// Summon the controls (keyboard navigation, pointer movement on macOS) and
    /// start their idle countdown.
    private func resetControlsTimer() {
        if !showControls {
            withAnimation(.easeIn(duration: 0.2)) {
                showControls = true
            }
        }
        scheduleHideControls()
    }

    private func toggleFullscreen() {
        #if os(iOS)
        isFullscreen.toggle()
        #elseif os(macOS)
        // Find the active window
        if let window = NSApplication.shared.windows.first(where: { $0.isKeyWindow }) {
            window.toggleFullScreen(nil)
            isFullscreen.toggle()
        } else if let window = NSApplication.shared.windows.first {
            // Fallback to first window if no key window
            window.toggleFullScreen(nil)
            isFullscreen.toggle()
        }
        #endif
    }
}

// MARK: - Slideshow sensitive blur overlay

/// Observes the host's `SensitiveOverlayController` so the full-screen
/// slideshow blur disappears the instant a verified adult reveals. Lays a
/// SwiftUI blur OVERLAY over the REAL image (no baked bitmap). A nil controller
/// or key is a structural no-op (passes the content through untouched).
private struct SlideshowSensitiveOverlay: ViewModifier {
    let overlay: SensitiveOverlayController?
    let key: String?
    @ObservedObject private var observed: SensitiveOverlayController

    init(overlay: SensitiveOverlayController?, key: String?) {
        self.overlay = overlay
        self.key = key
        self.observed = overlay ?? .inactive
    }

    private var verdict: SensitiveOverlayVerdict {
        guard let overlay, let key else { return .none }
        return overlay.overlayVerdict(key)
    }

    func body(content: Content) -> some View {
        content.sensitiveBlurOverlay(verdict, cornerRadius: 0, blurRadius: 48)
    }
}

// MARK: - Preview Support

#if DEBUG
import SwiftUI
import AVFoundation
import ImageIO

// MARK: - UIImage Animated GIF Extension

#if canImport(UIKit)
extension UIImage {
    /// Create an animated UIImage from GIF data
    static func animatedImageWithAnimatedGIFData(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let count = CGImageSourceGetCount(source)
        guard count > 1 else {
            // Single frame, just return regular image
            return UIImage(data: data)
        }

        var images: [UIImage] = []
        var duration: TimeInterval = 0

        for i in 0..<count {
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
            images.append(UIImage(cgImage: cgImage))

            // Get frame duration
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [String: Any],
               let gifProperties = properties[kCGImagePropertyGIFDictionary as String] as? [String: Any] {
                if let delayTime = gifProperties[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double, delayTime > 0 {
                    duration += delayTime
                } else if let delayTime = gifProperties[kCGImagePropertyGIFDelayTime as String] as? Double {
                    duration += delayTime
                } else {
                    duration += 0.1 // Default frame duration
                }
            } else {
                duration += 0.1
            }
        }

        return UIImage.animatedImage(with: images, duration: duration)
    }
}
#endif

#Preview("Slideshow with Real Media") {
    MediaGalleryView(
        mediaItems: PreviewMediaItems.createComprehensiveTestMedia(),
        initialIndex: 0,
        configuration: MediaGalleryConfiguration(
            slideshowDuration: 3.0,
            showControls: true,
            backgroundColor: .black
        ),
        onDismiss: {
            print("Slideshow dismissed")
        }
    )
}

#Preview("Slideshow with Custom Actions") {
    MediaGalleryView(
        mediaItems: PreviewMediaItems.createComprehensiveTestMedia(),
        initialIndex: 2,
        configuration: MediaGalleryConfiguration(
            slideshowDuration: 5.0,
            showControls: true,
            backgroundColor: .black,
            customActions: [
                MediaGalleryAction(icon: "star.fill", action: { index in
                    print("Favorited item at index: \(index)")
                }),
                MediaGalleryAction(icon: "trash", action: { index in
                    print("Delete item at index: \(index)")
                })
            ]
        ),
        onDismiss: {
            print("Gallery dismissed")
        }
    )
}

/// Preview media item with caption support
fileprivate struct PreviewImageMediaItem: MediaItem {
    let id: UUID
    let type: MediaType
    private let imageLoader: @Sendable () async -> PlatformImage?
    private let caption: String?
    private let animatedDuration: TimeInterval?

    init(
        id: UUID = UUID(),
        imageLoader: @escaping @Sendable () async -> PlatformImage?,
        caption: String? = nil,
        type: MediaType = .image,
        animatedDuration: TimeInterval? = nil
    ) {
        self.id = id
        self.type = type
        self.imageLoader = imageLoader
        self.caption = caption
        self.animatedDuration = animatedDuration
    }

    func loadImage() async -> PlatformImage? {
        await imageLoader()
    }

    func loadVideoURL() async -> URL? {
        nil
    }

    func getAnimatedImageDuration() async -> TimeInterval? {
        animatedDuration
    }

    func getVideoDuration() async -> TimeInterval? {
        nil
    }

    func getShareableItem() async -> Any? {
        await loadImage()
    }

    func getCaption() async -> String? {
        caption
    }

    func hasAudioTrack() async -> Bool {
        false
    }
}

/// Preview video media item
fileprivate struct PreviewVideoMediaItem: MediaItem {
    let id: UUID
    let type: MediaType = .video
    private let videoURL: URL
    private let thumbnailLoader: @Sendable () async -> PlatformImage?
    private let caption: String?
    private let duration: TimeInterval?

    init(
        id: UUID = UUID(),
        videoURL: URL,
        thumbnailLoader: @escaping @Sendable () async -> PlatformImage?,
        caption: String? = nil,
        duration: TimeInterval? = nil
    ) {
        self.id = id
        self.videoURL = videoURL
        self.thumbnailLoader = thumbnailLoader
        self.caption = caption
        self.duration = duration
    }

    func loadImage() async -> PlatformImage? {
        await thumbnailLoader()
    }

    func loadVideoURL() async -> URL? {
        videoURL
    }

    func getAnimatedImageDuration() async -> TimeInterval? {
        nil
    }

    func getVideoDuration() async -> TimeInterval? {
        duration
    }

    func getShareableItem() async -> Any? {
        videoURL
    }

    func getCaption() async -> String? {
        caption
    }

    func hasAudioTrack() async -> Bool {
        true
    }
}

/// Preview helper for generating sample media
fileprivate struct PreviewMediaItems {
    static let samplePrompts: [String] = [
        "A serene mountain landscape at sunset with golden light",
        "A cozy coffee shop interior with warm lighting and books",
        "Abstract geometric patterns in vibrant colors",
        "A futuristic city skyline at night with neon lights",
        "Peaceful zen garden with carefully raked sand",
        "Underwater coral reef teeming with colorful fish",
        "Misty forest path with sunbeams filtering through trees",
        "Vintage record player with vinyl collection",
        "Modern minimalist workspace with clean lines",
        "Starry night sky over a calm lake reflection",
        "Rustic farmhouse kitchen with fresh ingredients",
        "Abstract expressionist painting with bold brushstrokes"
    ]

    static func createComprehensiveTestMedia() -> [any MediaItem] {
        var items: [any MediaItem] = []

        print("📁 [MediaGalleryView] Creating preview items with all media types")

        let colors: [(Color, String)] = [
            (.red, "Red"),
            (.blue, "Blue"),
            (.green, "Green"),
            (.orange, "Orange"),
            (.purple, "Purple"),
            (.pink, "Pink"),
            (.yellow, "Yellow"),
            (.teal, "Teal"),
            (.indigo, "Indigo"),
            (.mint, "Mint"),
            (.cyan, "Cyan"),
            (.brown, "Brown")
        ]

        let samplePrompts: [String] = PreviewMediaItems.samplePrompts

        // Sample video URLs (Big Buck Bunny - public domain)
        let sampleVideoURLs: [(URL, TimeInterval)] = [
            (URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4")!, 596.0),
            (URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4")!, 653.0),
            (URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/Sintel.mp4")!, 887.0),
            (URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4")!, 734.0)
        ]

        // Sample animated GIF URLs (public domain / creative commons)
        let sampleAnimatedGIFs: [(URL, TimeInterval)] = [
            (URL(string: "https://media.giphy.com/media/v1.Y2lkPTc5MGI3NjExcDd2OWRyMnNhMzVkOWt0N2RjZnNhNjN3NnV3OXBwNHo2ZGtvbWhueSZlcD12MV9pbnRlcm5hbF9naWZfYnlfaWQmY3Q9Zw/3o7aCSPqXE5C6T8tBC/giphy.gif")!, 2.0),
            (URL(string: "https://media.giphy.com/media/v1.Y2lkPTc5MGI3NjExYzRlMjM5NzY0MzdiYjhhZTgzMjJlMjBiOWE4OWRjMmM2YTk0OTYwNyZlcD12MV9pbnRlcm5hbF9naWZfYnlfaWQmY3Q9Zw/l0HlBO7eyXzSZkJri/giphy.gif")!, 1.5),
            (URL(string: "https://media.giphy.com/media/v1.Y2lkPTc5MGI3NjExNDhiMzYxMjU0ZjJkNjM5ZDE5NWY2ZWE3NTg1MTBiMzM5MjNlNDIwMyZlcD12MV9pbnRlcm5hbF9naWZfYnlfaWQmY3Q9Zw/xT9IgzoKnwFNmISR8I/giphy.gif")!, 2.5),
            (URL(string: "https://media.giphy.com/media/v1.Y2lkPTc5MGI3NjExNmI1YzI2ZjY5ZDgzODdjMjE5MzE1MzY1YjhlMTBiMDNjZjQyZDE5MSZlcD12MV9pbnRlcm5hbF9naWZfYnlfaWQmY3Q9Zw/3oEjI6SIIHBdRxXI40/giphy.gif")!, 1.0)
        ]

        let targetCount = 20
        var colorIndex = 0
        var videoIndex = 0
        var gifIndex = 0

        while items.count < targetCount {
            let (color, _) = colors[colorIndex % colors.count]
            let itemNumber = items.count + 1
            let promptIndex = items.count % samplePrompts.count
            let prompt = samplePrompts[promptIndex]

            // Mix of media types: every 7th is video, every 5th is animated GIF, rest are static images
            if itemNumber % 7 == 0 && videoIndex < sampleVideoURLs.count {
                // Video item
                let (videoURL, duration) = sampleVideoURLs[videoIndex]
                let capturedColor = color
                let capturedItemNumber = itemNumber
                let item = PreviewVideoMediaItem(
                    id: UUID(),
                    videoURL: videoURL,
                    thumbnailLoader: {
                        await PreviewMediaItems.generateVideoThumbnail(color: capturedColor, text: "🎬 #\(capturedItemNumber)")
                    },
                    caption: "Sample Video #\(videoIndex + 1)\n\n\(prompt)",
                    duration: duration
                )
                items.append(item)
                videoIndex += 1
            } else if itemNumber % 5 == 0 && gifIndex < sampleAnimatedGIFs.count {
                // Real animated GIF from URL
                let (gifURL, duration) = sampleAnimatedGIFs[gifIndex]
                let capturedGifIndex = gifIndex
                let item = PreviewImageMediaItem(
                    id: UUID(),
                    imageLoader: {
                        await PreviewMediaItems.loadAnimatedGIF(from: gifURL)
                    },
                    caption: "Animated GIF #\(capturedGifIndex + 1)\n\n\(prompt)",
                    type: .animatedImage,
                    animatedDuration: duration
                )
                items.append(item)
                gifIndex += 1
            } else {
                // Static image item
                let capturedColor = color
                let capturedItemNumber = itemNumber
                let item = PreviewImageMediaItem(
                    id: UUID(),
                    imageLoader: {
                        await PreviewMediaItems.generateColorImage(color: capturedColor, text: "#\(capturedItemNumber)")
                    },
                    caption: "\(prompt)\n\nModel: DALL-E 3"
                )
                items.append(item)
            }
            colorIndex += 1
        }

        print("✅ [MediaGalleryView] Created \(items.count) preview items (images, animated, videos)")

        return items
    }

    @MainActor
    static func generateColorImage(color: Color, text: String) -> PlatformImage {
        let size = CGSize(width: 800, height: 600)

        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            UIColor(color).setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 120, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let textSize = (text as NSString).size(withAttributes: attributes)
            let textRect = CGRect(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2,
                width: textSize.width,
                height: textSize.height
            )
            (text as NSString).draw(in: textRect, withAttributes: attributes)
        }
        #elseif canImport(AppKit)
        let image = NSImage(size: size)
        image.lockFocus()

        NSColor(color).setFill()
        NSRect(origin: .zero, size: size).fill()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 120, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let textRect = CGRect(
            x: (size.width - textSize.width) / 2,
            y: (size.height - textSize.height) / 2,
            width: textSize.width,
            height: textSize.height
        )
        (text as NSString).draw(in: textRect, withAttributes: attributes)

        image.unlockFocus()
        return image
        #endif
    }

    /// Load an animated GIF from a URL
    static func loadAnimatedGIF(from url: URL) async -> PlatformImage? {
        do {
            // Trust-evaluating session: plain URLSession.shared rejects the
            // self-signed certs host apps use for their local media servers.
            let (data, _) = try await MediaStreamConfiguration.trustEvaluatingSession.data(from: url)
            #if canImport(UIKit)
            return UIImage.animatedImageWithAnimatedGIFData(data)
            #elseif canImport(AppKit)
            return NSImage(data: data)
            #endif
        } catch {
            print("⚠️ Failed to load animated GIF from \(url): \(error)")
            return nil
        }
    }

    /// Generate an animated image (simulated with multi-frame UIImage/NSImage)
    @MainActor
    static func generateAnimatedImage(color: Color, text: String) -> PlatformImage {
        let size = CGSize(width: 800, height: 600)
        let frameCount = 8
        var frames: [PlatformImage] = []

        // Create frames with varying brightness/saturation for animation effect
        for i in 0..<frameCount {
            let progress = Double(i) / Double(frameCount)
            let adjustedColor = color.opacity(0.5 + 0.5 * sin(progress * .pi * 2))

            #if canImport(UIKit)
            let renderer = UIGraphicsImageRenderer(size: size)
            let frame = renderer.image { context in
                // Background with gradient effect
                UIColor(adjustedColor).setFill()
                context.fill(CGRect(origin: .zero, size: size))

                // Draw animated circle
                let circleRadius: CGFloat = 100
                let centerX = size.width / 2 + CGFloat(sin(progress * .pi * 2)) * 150
                let centerY = size.height / 2 + CGFloat(cos(progress * .pi * 2)) * 100
                UIColor.white.withAlphaComponent(0.8).setFill()
                context.cgContext.fillEllipse(in: CGRect(
                    x: centerX - circleRadius,
                    y: centerY - circleRadius,
                    width: circleRadius * 2,
                    height: circleRadius * 2
                ))

                // Draw text
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 80, weight: .bold),
                    .foregroundColor: UIColor.white
                ]
                let textSize = (text as NSString).size(withAttributes: attributes)
                let textRect = CGRect(
                    x: (size.width - textSize.width) / 2,
                    y: (size.height - textSize.height) / 2,
                    width: textSize.width,
                    height: textSize.height
                )
                (text as NSString).draw(in: textRect, withAttributes: attributes)
            }
            frames.append(frame)
            #elseif canImport(AppKit)
            let frame = NSImage(size: size)
            frame.lockFocus()

            NSColor(adjustedColor).setFill()
            NSRect(origin: .zero, size: size).fill()

            // Draw animated circle
            let circleRadius: CGFloat = 100
            let centerX = size.width / 2 + CGFloat(sin(progress * .pi * 2)) * 150
            let centerY = size.height / 2 + CGFloat(cos(progress * .pi * 2)) * 100
            NSColor.white.withAlphaComponent(0.8).setFill()
            let circlePath = NSBezierPath(ovalIn: NSRect(
                x: centerX - circleRadius,
                y: centerY - circleRadius,
                width: circleRadius * 2,
                height: circleRadius * 2
            ))
            circlePath.fill()

            // Draw text
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 80, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let textSize = (text as NSString).size(withAttributes: attributes)
            let textRect = CGRect(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2,
                width: textSize.width,
                height: textSize.height
            )
            (text as NSString).draw(in: textRect, withAttributes: attributes)

            frame.unlockFocus()
            frames.append(frame)
            #endif
        }

        #if canImport(UIKit)
        // Create animated UIImage
        return UIImage.animatedImage(with: frames, duration: 2.0) ?? frames[0]
        #elseif canImport(AppKit)
        // For macOS, return single frame (NSImage doesn't have built-in animation support like UIImage)
        // The animation will be handled by the AnimatedImageView
        return frames[0]
        #endif
    }

    /// Generate a video thumbnail placeholder
    @MainActor
    static func generateVideoThumbnail(color: Color, text: String) -> PlatformImage {
        let size = CGSize(width: 800, height: 600)

        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            // Dark gradient background
            UIColor(color).withAlphaComponent(0.7).setFill()
            context.fill(CGRect(origin: .zero, size: size))

            // Draw play button circle
            let playButtonSize: CGFloat = 120
            let playButtonRect = CGRect(
                x: (size.width - playButtonSize) / 2,
                y: (size.height - playButtonSize) / 2 - 30,
                width: playButtonSize,
                height: playButtonSize
            )
            UIColor.white.withAlphaComponent(0.9).setFill()
            context.cgContext.fillEllipse(in: playButtonRect)

            // Draw play triangle
            UIColor(color).setFill()
            let trianglePath = UIBezierPath()
            let triCenterX = playButtonRect.midX + 5
            let triCenterY = playButtonRect.midY
            let triSize: CGFloat = 35
            trianglePath.move(to: CGPoint(x: triCenterX - triSize * 0.4, y: triCenterY - triSize))
            trianglePath.addLine(to: CGPoint(x: triCenterX - triSize * 0.4, y: triCenterY + triSize))
            trianglePath.addLine(to: CGPoint(x: triCenterX + triSize * 0.8, y: triCenterY))
            trianglePath.close()
            trianglePath.fill()

            // Draw text
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 60, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let textSize = (text as NSString).size(withAttributes: attributes)
            let textRect = CGRect(
                x: (size.width - textSize.width) / 2,
                y: size.height - 120,
                width: textSize.width,
                height: textSize.height
            )
            (text as NSString).draw(in: textRect, withAttributes: attributes)
        }
        #elseif canImport(AppKit)
        let image = NSImage(size: size)
        image.lockFocus()

        NSColor(color).withAlphaComponent(0.7).setFill()
        NSRect(origin: .zero, size: size).fill()

        // Draw play button circle
        let playButtonSize: CGFloat = 120
        let playButtonRect = NSRect(
            x: (size.width - playButtonSize) / 2,
            y: (size.height - playButtonSize) / 2 + 30,
            width: playButtonSize,
            height: playButtonSize
        )
        NSColor.white.withAlphaComponent(0.9).setFill()
        NSBezierPath(ovalIn: playButtonRect).fill()

        // Draw play triangle
        NSColor(color).setFill()
        let trianglePath = NSBezierPath()
        let triCenterX = playButtonRect.midX + 5
        let triCenterY = playButtonRect.midY
        let triSize: CGFloat = 35
        trianglePath.move(to: NSPoint(x: triCenterX - triSize * 0.4, y: triCenterY - triSize))
        trianglePath.line(to: NSPoint(x: triCenterX - triSize * 0.4, y: triCenterY + triSize))
        trianglePath.line(to: NSPoint(x: triCenterX + triSize * 0.8, y: triCenterY))
        trianglePath.close()
        trianglePath.fill()

        // Draw text
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 60, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let textRect = CGRect(
            x: (size.width - textSize.width) / 2,
            y: 60,
            width: textSize.width,
            height: textSize.height
        )
        (text as NSString).draw(in: textRect, withAttributes: attributes)

        image.unlockFocus()
        return image
        #endif
    }
}
#endif
