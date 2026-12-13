# Changelog

All notable changes to MediaStream are documented here. This project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [2.23.3] - 2026-12-13

### Added

- In-process direct streaming for slow shared links (`DirectStreamingURL` / `espace-direct:` resource loader): chunk size follows measured speed and open-ended requests are completed early so downloads follow playback. Includes the audio loading and Now Playing fixes already on this line of work.

### Security

- Animated-image fetches and downloads now enforce response size caps (`ResponseSizeLimit`), cancelling oversized transfers early.
- Downloads refuse source URLs that are not http(s) or file, so a host-supplied ftp/data/custom scheme never reaches URLSession.
- Decrypted files written during re-encryption migration, and temporary share images, now use complete file protection.
- Animated image fetches sanitise a caller-supplied Authorization header (CR/LF injection).
- Size caps are enforced by session-level delegates, capped transfers honour early cancel, and the temporary download is always deleted (also on the direct streaming path).

## [2.23.2] - 2026-11-26

### Fixed

- Gallery controls no longer stay on screen through a slideshow. Starting it with the play button or space bar leaves them hidden (the button re-showed them right after the start hid them), and a slide change no longer restarts their auto-hide countdown, which with slides shorter than 10 s meant it never ran out.
- Opening a gallery of hundreds of large remote videos no longer re-fetches each video's `moov` atom several times. Thumbnail and duration probes share one learned duration per URL and concurrent duration requests join a single probe, instead of each opening its own `AVURLAsset` and cancelling after multi-MB reads.
- `MediaDownloadButton` computes its cache state in one pass instead of two full scans (each item hit `diskCacheKey` and a file stat) on every render, which stalled the main thread in large galleries.

### Added

- The diagnostics log notes every request that waited more than 0.3 s for its first bytes, with where it was and what the window held.
- `RCStreamPlaybackLab` can resume partway in (`STREAMLAB_START`), turn subtitles on (`STREAMLAB_SUBS`) or disable the subtitle track (`STREAMLAB_NOSUBTRACK`), and traces the player's loaded ranges. `RCSubtitleCursorLab` checks that a streamed asset's subtitle samples can be located by byte range. Together they showed that a subtitle track stored far from the video makes AVPlayer collapse its own buffer (the engine serving those reads instantly doesn't help), and that disabling the track avoids it.

## [2.23.0] - 2026-11-09

### Added

- **`RCStreamDiagnostics.handler`**: set it to receive the streaming engine's event log (every request, window, fetch start and finish with time-to-first-byte and duration), e.g. to write a diagnostics file while a "stream info" switch is on. Nil by default: nothing is logged and nothing is formatted.

## [2.22.0] - 2026-11-09

### Fixed (buffer dips during playback)

- **Playback's buffer kept dropping to a few seconds, with an occasional short pause.** AVPlayer takes what an open request is handed into its own buffer (about 30–45 s on tvOS) and asks again only near that buffer's end. Read-ahead was measured from where its request STARTED, so by the time AV asked again it had all been handed over, the engine had gone idle (0 connections), and the next request waited on the network with only seconds left in AV's buffer.
- Read-ahead is now measured from what has been handed out, bounded by `aheadSeconds` of the reader's speed past its request start (AV also discards what it's handed beyond its buffer; chasing that would fetch without end). `aheadSeconds` is 40 (was 25).
- Handed-out bytes kept for AV's re-requests are capped at `maxHandedRetained` (64 MB) behind the furthest byte handed out, so a high-bitrate stream doesn't hold hundreds of megabytes.
- Benchmark (10 Mbps H.264, 0.3 s wait, 30 Mbps per connection, 45 Mbps shared): 6 pauses in 55 s before, none after. `RCStreamPlaybackLab` now also reports the lowest buffer after startup.

## [2.21.0] - 2026-11-09

### Added

- **`RCStreamRouting.connectionLimit`**: an optional host hook giving the most connections worth opening at once to read one place in a file at a URL (per mirror candidate), or nil for the default. Parallel fetches suit cloud backends, which answer each request slowly; a LAN file share (SFTP, SMB) answers fast and pays for every extra connection with a new session or file handle on the server, so a couple of long reads beat many short ones. A window never runs more fetches than its current candidate's limit.

## [2.20.0] - 2026-11-09

### Fixed (constant rebuffering of a movie whose tracks lie apart)

- **A movie with subtitles (or audio) stored away from its video kept stopping at 0 s buffered while the network ran flat out.** AVPlayer reads such a file at several far-apart places at once, one open request per track. Each became a window, and each window's open request counted as "waiting", so every window, the subtitle track's included, fetched up to 96 MB ahead over 8 connections. On an Apple TV that was 17–20 connections and 45–80 Mbps for a 5.5 Mbps movie, and the few bytes the player actually needed queued inside URLSession behind that read-ahead.
- **Read-ahead now follows each window's real read speed:** how fast the reader's requests advance through it (not bytes handed out, which an open request takes regardless), `aheadSeconds` (25 s) of it, at least 2 MB. A subtitle window reads ahead a couple of megabytes; the video window as much as before.
- **Connections are shared:** read-ahead uses at most `maxConnections` (8) across every stream. The fetch a request is waiting on may always start, at high task priority, so it is never queued behind read-ahead.
- Up to 6 windows per file (was 3) so one per track never evicts another.
- Benchmark (`RCMultiReaderLab`, new): three readers at video/audio/subtitle speeds, far apart, AV-style open requests, 60 Mbps shared link: bytes fetched dropped from 6.3× to 2× what was used and peak connections from 16 to 8. Single-stream benchmarks unchanged.

## [2.19.1] - 2026-11-09

### Fixed

- `RCStreamStats` has a public initializer, so hosts can build one in their tests.

## [2.19.0] - 2026-11-09

### Added

- **`RCStreamingResourceLoader.shared.stats(for:)`** returns an `RCStreamStats` for a stream made by `AVURLAsset.makeForRCStream` (pass the asset's URL): recent network throughput, connections fetching, measured time-to-first-byte, the copy (mirror) serving it, the file size and how far ahead of the player the engine has fetched. Hosts can show it as a "stream info" readout.

### Changed

- **More connections when the network is behind the video.** While a request is waiting on bytes not fetched yet, a window may run up to 8 fetches at once (4 otherwise). In the benchmark a 50 Mbps video over 12 Mbps-per-connection links with a 2 s wait now plays without a pause.
- The loader's engine is created with the loader, not lazily, so `stats(for:)` can be read from the main thread safely.

## [2.18.0] - 2026-11-09

### Fixed (stutter when one connection is slower than the video)

- **Playback still paused and resumed in bursts when a single connection to the server was slower than the video's bitrate** (pCloud through rclone with a high-bitrate movie). 2.17's read-ahead fed each window from ONE connection, so its speed capped the stream: a 25 Mbps video over 18 Mbps connections paused 32 times in a minute in the benchmark.
- **Windows now fetch in parallel.** A window starts with one open-ended fetch so the first bytes flow after a single wait, then runs bounded chunks (up to 4 at a time, 8 MB during playback) further ahead and caps the open-ended fetch where the first chunk begins. Each chunk's time-to-first-byte overlaps the others' transfers. Where the first chunk begins is measured, not fixed: the open-ended fetch's speed over its first half second times 1.5 server waits (2–16 MB).
- Benchmarks (90 s H.264, local server with a fixed wait per request and a per-connection rate cap): 25 Mbps over 18 Mbps connections with a 1.5 s wait went from 32 pauses to none; 25 Mbps over 40 Mbps with a 4 s wait, 0 stalls; 10 Mbps over 16 Mbps with a 3 s wait starts in 4.6 s as before. Seeks into the read-ahead resume in about 0.4 s.
- A chunk that fails or stalls resumes where it stopped on the next mirror, as before.

## [2.17.1] - 2026-11-09

### Fixed

- **A cancelled connection counted as a failed mirror.** When a stream's session went away (or anything else cancelled a connection the read-ahead engine hadn't stopped itself), the cancellation was reported through `RCStreamRouting.reportFailure` and retried on the next copy. Only real failures are reported now, and an engine that has been shut down neither reports nor reconnects.

## [2.17.0] - 2026-11-09

### Fixed (slow starts and stutter from cloud remotes)

- **Video from a slow-to-answer server (a cloud remote behind rclone) started slowly and stuttered.** AVPlayer reads a file as many short-lived range requests: it takes a few megabytes, cancels once its buffer is full, and asks again from about the same place a moment later. The loader turned each into its own HTTP request, so a server that needs a second or more to answer every request (rclone serving pCloud: a folder listing, a download link, then the download) charged that wait at startup three times over, again on every re-request during playback, and on every seek. On a fast link the waits ate into the buffer until playback paused and resumed in bursts.
- **New `RCReadAheadEngine` behind `RCStreamingResourceLoader`.** Per file it keeps a few windows of bytes, each fed by ONE long-lived open-ended upstream request. An AV request that falls inside a window (or just past its end) is answered from memory and then fed live from that connection, with no new request. A window keeps reading after AV cancels, up to a read-ahead that starts at 2 MB (a thumbnail costs little) and doubles as the window is consumed, to 48 MB. It reconnects once half of that is used, so the reconnect's wait hides behind what's buffered. The content-info probe no longer costs a request of its own.
- Measured against a local server that waits before every response (90 s, 10 Mbps H.264): with a 3 s wait at 16 Mbps, start went from 10.6 s to 4.5 s, and from 16.6 s to 9.6 s for a file with its index at the end. With a 4 s wait at 40 Mbps and a 25 Mbps file, start went from 13.5 s to 5.3 s, and the one stall disappeared. Seeking inside the buffered range resumes in about 0.4 s instead of one full server wait.
- Mirror failover (`RCStreamRouting`) is unchanged in behaviour and now applies per connection: a failed or stalled connection resumes from the same byte on the next copy, and every pending AV request completes from it.
- `MEDIASTREAM_RC_DEBUG=1` logs every request, window and connection. `RCStreamPlaybackLab` (skipped unless `STREAMLAB_URL` is set) is the playback benchmark used for the numbers above.

## [2.16.0] - 2026-11-09

### Added (one stream, several copies: mid-play failover)

- **`RCStreamRouting`** — an optional host hook that maps one loopback stream URL to every equivalent copy ("mirror"), best first. `RCStreamingResourceLoader` fetches each byte range from the first candidate and, when it fails — a transport error, a stall longer than `failoverRequestTimeout` (15 s by default, only applied when there IS an alternative), or an HTTP error status — fetches the **remaining** bytes of that same range from the next candidate. AVPlayer keeps waiting on the same loading request and never sees the drop, so leaving a LAN mid-video carries on from a cloud copy. `reportFailure` / `reportSuccess` let the host demote a dead backend for every other request too.
- **`RCStreamRouting.data(for:session:)`** — the same candidate walk for one-shot fetches (images, metadata prefixes): tries each copy in turn on transport errors and HTTP >= 400.
- With no hook installed every URL has one candidate (itself) and behaviour is unchanged.

### Fixed

- **An HTTP error page could become the asset.** On a 4xx/5xx answer the loader still filled the content-information request from the error response (its `Content-Length` became the media length) and fed the error body to the decoder. Error statuses now fail the loading request (or fail over) instead.

## [2.15.1] - 2026-11-05

### Fixed (2.15.0 did not compile for tvOS)

- **tvOS archives failed** — Enter Space's Xcode Cloud run for tvOS died with "the compiler is unable to type-check this expression in reasonable time" in `MediaGalleryView.body`. 2.15.0's changes pushed the body's modifier chain past the type checker's limit on that toolchain (the iOS/macOS builds were fine, which is why the package's own tests were green). The state observers (index, item list, slideshow interval, playback service, download state) now live in `observingGalleryState(_:)`, and the slide stack in `slideLayer`, so each is checked on its own; the item-list and download handlers are plain methods.
- **`onTapGesture(coordinateSpace:)` does not exist on tvOS** — the type-check failure had hidden this second error. tvOS keeps its plain tap (a select press has no location, so there is no "centre" to test); touch platforms keep the centre-tap rule. The shared toggle is `toggleControlsFromTap()`.
- No behaviour change on iOS, iPadOS or macOS. Verified by building the package for tvOS, iOS and macOS.

## [2.15.0] - 2026-11-05

### Fixed (the slideshow moved when its host's item list changed)

- **A dataset that GAINS an item while the gallery is open no longer jumps the viewer off their slide.** The gallery tracked its position as a bare index and, on a count change, only *clamped* it — which helps a shrinking list and does nothing for an insert. A host that appends (Ari generating the next picture into the open conversation) left the user staring at a different picture, and a host that remounts the gallery on count change re-seeded the index from whatever it had persisted. Position is now followed by item IDENTITY: the current slide's `diskCacheKey` (falling back to `id`) is anchored, and when the list changes the gallery re-finds that item and moves to its new index, clamping only when the anchored item is really gone. New, testable: `MediaGalleryView.identityKey(for:)`, `reanchorIndex(anchorKey:keys:currentIndex:)`.
  - `diskCacheKey` rather than `id` because hosts rebuild `[any MediaItem]` from their own model and mint fresh UUIDs for the very same files.
  - A shuffled walk is a permutation of the old count, so a resize now rebuilds it around the slide the user is on instead of leaving stale indices in it.

### Changed (the controls stay out of the way)

- **Advancing a slide no longer brings the controls back.** `handleIndexChanged` called `resetControlsTimer()`, which SHOWS the chrome — so dismissing the controls just before the next slide looked like the tap had been ignored. Index changes now call the new `noteControlsActivity()`, which only postpones the auto-hide when the controls are already visible. A download starting does the same (it holds them open, no longer raises them).
- **Only a single tap in the CENTRE of the slide toggles the controls** (`isCenterTap(_:in:)`, middle 60% × 60%). Taps nearer the edges — where a thumb rests while holding the device — are left alone. A slide whose size layout has not yet reported treats every tap as centre, so the controls can never become unreachable.
- **Idle timeout is 10 seconds** (was 8), exposed as `MediaGalleryView.controlsIdleTimeout`.
- Keyboard navigation and macOS pointer movement still summon the controls, as before: those are the user's own input, which is what the centre-tap rule is about.

## [2.14.2] - 2026-10-21

### Fixed

- **Scrubbing a video no longer pages to the next/previous item** (Enter Space, Ari). The earlier latch relied on the scrub Slider's `onEditingChanged` firing before the gallery's navigation drag crossed its threshold; when it did not, a scrub still paged. Playback control bars now register their on-screen frame (`ControlRegionModifier`, applied via `blockParentGestures()` on every platform), and the navigation drag ignores any drag that *began* inside a control bar of a video/audio item — independent of Slider callback timing.

## [2.14.1] - 2026-10-04

### Fixed (CI only — no behavior change)

- SwiftLint `line_length`: wrapped the two localized ternaries in `MediaDownloadButton` (and the grid's navigation title).
- `LocalizationTests` now skip the per-language table checks when the SwiftPM command-line toolchain ships the String Catalog uncompiled (Swift 6.1 `swift test` on CI); the Xcode test job, which compiles the catalog the way host apps do, still runs them.

## [2.14.0] - 2026-10-04

### Added (localization — the gallery speaks the user's language)

- **MediaStream is now localized** in English plus the Big 8: Simplified Chinese, Japanese, German, French, Spanish, Korean, Brazilian Portuguese and Italian. Until now the package had no string tables at all, so its SwiftUI literals were looked up in the *host app's* catalog — and since hosts never carry MediaStream's strings, every MediaStream surface (slideshow duration menu, projection picker, sensitive-content shields and age-verification prompts, Clear Download confirmations, grid multi-select, "No Media", load errors) stayed English for everyone, e.g. an Italian Enter Space user.
- `Package.swift` declares `defaultLocalization: "en"` and ships `Sources/MediaStream/Resources/Localizable.xcstrings` (68 keys; `%lld / %lld`, `2D` and `…` are marked do-not-translate). Every user-facing string now resolves from `Bundle.module`: `Text("…", bundle: .module)` for SwiftUI text, `String(localized: "…", bundle: .module)` for button/label/alert/navigation titles, accessibility labels, loop-mode labels and error descriptions.
- Count-driven text uses plural variations (`%lld Selected`, `This will remove %lld cached files (%@ MB)`).
- `MediaFilter.localizedName` (new, public) is what the filter chips display; `rawValue` stays the stable English identifier.

### Changed (source-compatible)

- `SensitiveBlockCopy.init` parameters are now `String?` defaulting to `nil`, which resolves to MediaStream's localized default copy. Callers passing their own strings (Ari) compile and behave unchanged; `SensitiveBlockCopy.generic` is now localized.

### Tests

- `LocalizationTests`: every Big 8 language ships a compiled table, Italian strings and plurals resolve from the package bundle, block-copy defaults/overrides, and filter names.

## [2.13.0] - 2026-07-18

### Fixed (a toggled-on caption vanished with the auto-hiding controls)

- **The caption was trapped inside the controls overlay**: in `MediaGalleryView` the media caption was rendered *inside* the same VStack as the transport chrome, gated by `configuration.showControls && showControls && !mediaItems.isEmpty && !shouldBulkBlock`. So even after the user explicitly toggled the caption on with the caption button, the moment the controls auto-hid on idle the caption went with them. The user asked for the opposite: once the caption is on, it **stays** until they toggle it off.
- **The caption is now its own layer, decoupled from the controls timer.** It moved out of the controls-gated VStack onto a separate bottom-aligned layer on the same container, and renders from a single pure gate — `MediaGalleryView.shouldShowCaption(showCaption:caption:shouldBulkBlock:)` — that depends only on the user's toggle and whether the slide has a caption, **not** on `showControls`. The caption toggle **button** stays where it was (inside the controls); the user brings the controls back to switch it off. A fixed bottom inset (`captionBottomInset`, mirroring the transport row's composition) keeps it in the same on-screen spot whether or not the controls are visible.
- **Content-safety gate preserved.** The old gate's `!shouldBulkBlock` also protected the caption from showing over a bulk-blocked gallery; `shouldShowCaption` carries that through, so when a whole-gallery block owns the screen the caption is suppressed too. An **individually** shielded item is intentionally *not* newly gated — the transport controls (and the caption toggle) already show for that case, the caption is host-authored text rather than media bytes, so behavior there is unchanged and no shielded item's original bytes are exposed.
- **The toggle now persists across slides.** `loadCaption()` previously reset `showCaption = false` whenever a slide had no caption (or the index went out of range), so swiping dismissed the caption too. It now clears only the caption *text* (`currentCaption`) and preserves the user's `showCaption` choice: a caption-less slide simply shows nothing and the caption reappears automatically on the next captioned slide, whose text `loadCaption()` reloads into `currentCaption`. Persistence is across **slides within a session**; opening a fresh gallery still starts with the caption off (`showCaption` is `@State` defaulting to false) — left as-is, as changing it would be more invasive than the requirement.

### Changed

- **`MediaGallery.version` corrected to `2.13.0`.** It had been stuck at a stale `2.7.3` and had not tracked the git tags for several releases (2.8.0 through 2.12.0); it now matches this release.

### Tests

- Added `CaptionVisibilityTests` (105 total, all green) over the extracted `shouldShowCaption` gate: shows when toggled on with a caption present and not bulk blocked; hidden when toggled off; hidden when there is no caption; suppressed while bulk blocked; an empty-string caption still counts as present. Slide-persistence is a property of `loadCaption()` (SwiftUI-bound, not runnable headless), so — as `IndexChangeNotificationTests` does for its invariant — a source scan asserts `loadCaption` never resets `showCaption`.
- Mutation-tested each: dropping the `showCaption`, the caption-presence, and the `!shouldBulkBlock` clause each fails exactly its test; re-adding the `showCaption = false` reset to `loadCaption` fails the persistence test. Source compatibility verified: the previous release's test suite, unmodified, still compiles and passes against these sources.

## [2.12.0] - 2026-07-16

### Fixed (onIndexChange missed index changes it didn't cause)

- **The host's index tracking silently went stale**: `onIndexChange` was invoked ad-hoc from the four *movement* functions — `nextItem()`, `previousItem()`, `nextItemAfterVideoCompletion()`, and the remote-command handler. That covers deliberate navigation, but it is not every way `currentIndex` actually moves: the **count-change clamp** (`.onChange(of: mediaItems.count)` → `clampedIndex`) and the **playback-service sync** (matching the service's current item back to the full list) both assign `currentIndex` and notified nobody. A host driving per-item UI off this callback — the motivating case is a Share/favorite-style action button whose icon must reflect the current slide, since `MediaGalleryAction.icon` is a fixed `String` and can only change when the host re-renders — showed **stale state** whenever the index moved for either of those reasons.
- **Now fired from the choke point, exactly once.** `currentIndex` is `@State`, so every mutation already funnels through `.onChange(of: currentIndex)` → `handleIndexChanged`. The notification moves there and the four scattered calls are removed: they all assign `currentIndex`, so they still notify — through the one path. The contract is now total and unambiguous: **the host is told exactly once, for every index change, whatever caused it.**
- **No API change.** `onIndexChange` keeps its signature and meaning; it simply fires when it always should have. Hosts already using it need no change and will start seeing the notifications they were missing.

### Tests

- Added `IndexChangeNotificationTests` (99 total, all green): the call site is unique, it lives in `handleIndexChanged`, and `handleIndexChanged` is wired to `.onChange(of: currentIndex)`.
- These scan the source rather than a value, which is unusual and deliberate — the invariant is *where the call sits*, and a value test cannot see a **missing** call site. Mutation-tested both ways: restoring a scattered call (double-notify) and deleting the notification (the original bug) each fail.

## [2.11.0] - 2026-07-15

### Added (hiding Share no longer requires wiring the sensitive-content guard)

- **A host had no way to turn Share off**: the slideshow's Share button and the grid's per-item context-menu Share were unconditional, and the grid's `includeBuiltInShareAction` only ever covered the multi-select toolbar — not the context menu. The *only* thing that could withhold Share was `blocksExport`, which is driven entirely by `sensitiveOverlay`. So a host that gates no sensitive content (`sensitiveOverlay` nil ⇒ `blocksExport` always false) could not hide Share at all, and one that wanted to would have had to wire up the whole sensitive-content guard to do it. That is backwards: **"don't offer sharing from this gallery" is a product decision, not a content-safety one.** `MediaGalleryConfiguration` gains one **additive, defaulted** member:
  - `showShareButton: Bool = true` — hides the built-in Share affordance everywhere: the slideshow button, the grid context menu, and the multi-select toolbar. Defaults true, so existing hosts are unaffected.
- **The two gates AND, and neither can override the other.** `MediaGalleryConfiguration.shouldOfferShareButton(blocksExport:)` is the single place they combine: the host's opt-out doesn't care *why* an item is shielded, and a verified adult's reveal does **not** resurrect Share for a host that said no. Kept pure so the matrix is unit-testable rather than trapped in a view.
- **Gate the affordance AND the path, per the pattern v2.10.0 established.** `shareItem(_:)` and `shareSelected()` now consult the combined gate, and `shareCurrentItem()` — which previously had **no** export check at all, relying purely on its button being hidden — gained the guard it was missing. Hosts supplying their own share flow via `customActions` are the intended users of this.

### Tests

- Extended `SensitiveContentTests` (49 XCTest / 96 Swift Testing total, all green): the full 2x2 gate matrix; the default staying `true`; a reveal not overriding a host opt-out; and the regression this exists for — a host with `sensitiveOverlay: nil` can still hide Share.
- Mutation-tested: dropping `showShareButton` from the AND fails exactly the 3 tests written for it.

## [2.10.0] - 2026-07-15

### Fixed (the grid shared the ORIGINAL of a still-shielded item)

- **Share was a hole straight through the sensitive-content overlay in the grid**: `MediaGalleryView` (the slideshow) has hard-blocked export for an unrevealed sensitive item since v2.7.2 — `currentItemBlocksExport` (`currentOverlayVerdict.isShielded`) gates its Share and per-item Download, because handing over the real original is strictly worse than un-blurring on screen. **`MediaGalleryGridView` had no equivalent and no `blocksExport` concept at all.** Both of its share paths ignored sensitivity entirely: the per-item **context-menu "Share"** (long-press a blurred thumbnail → `shareItem(_:)` → `getShareableItem()`) and the **multi-select Share** (`executeBuiltInShareAction()` → `shareSelected()`) each resolved and handed out the untouched original bytes of an item the viewer was not allowed to see. The grid consulted `sensitiveOverlay` only to *draw* the blur and to compute `shouldBulkBlock`.
- **The bulk block was not covering this.** `shouldBulkBlock` is a whole-grid, threshold-gated decision (25% of items or 3 absolute, whichever hits first). A **minority** of shielded items in a larger gallery — 2 flagged of 12 — does not bulk-block by design, which left each of those items individually long-pressable and shareable. The leak was widest exactly where the bulk overlay intentionally stays out of the way.
- **Every export path now asks per item**, through the same live verdict the blur is drawn from, so a reveal makes an item shareable instantly and re-shielding blocks it again with no rebuild:
  - the context-menu **Share is hidden** for a shielded item;
  - **`shareSelected()` drops shielded items before any bytes are resolved**, so a mixed selection shares only what the viewer is allowed to have rather than failing the whole batch;
  - the multi-select **Share button is hidden when every selected item is shielded** (nothing could come out of it);
  - **`shareItem(_:)` and `shareSelected()` guard themselves** regardless of what offered the affordance — the affordance and the code path are gated independently, so a future caller cannot reintroduce the leak by invoking them directly.

### Added

- `SensitiveExportPolicy` — the pure decision table behind every export affordance: `allowsExport(_:)` (shielded never exports, including the fail-closed error shield), `exportable(_:verdict:)` (filter a selection to what may leave the app), and `shouldOfferShare(verdicts:)` (offer Share unless every item is shielded, or the set is empty). Free of SwiftUI and of the controller, so the matrix is directly unit-testable — the same shape as `SensitiveBulkPolicy`.
- `SensitiveOverlayController.blocksExport(_:)` — resolves one stable key to an export decision through `overlayVerdict(_:)`, the seam the grid uses per item. `SensitiveOverlayController.inactive` never blocks, so hosts that do not gate are unaffected.

### Tests

- Extended `SensitiveContentTests` with an export-gate section (8 tests, 45 XCTest / 96 Swift Testing total, all green): shielded and fail-closed-error verdicts never export, `.none` does; a mixed selection filters down to only the unshielded items; a fully-shielded selection offers no Share and yields nothing; an empty selection offers no Share; the controller blocks a shielded key; reveal-in-scope flips export on instantly; an inactive guard never blocks.
- Mutation-tested: forcing `allowsExport` to `true` fails 7 tests, removing the `exportable` filter fails 2, and forcing `blocksExport` to `false` fails 2 — each caught by the test written for it.

## [2.9.0] - 2026-07-15

### Fixed (video player routing was dead code for query-based URLs)
- **Every video was handed to AVFoundation when a host's media URLs are query-based**: `ZoomableMediaView` picked the player with `url.pathExtension.lowercased() == "webm"`. A host that serves media from a **query-based URL** (`https://host/media?id=abc`, `/proxy?key=…`) has an **empty `pathExtension`**, so that test never matched and the WebView player was unreachable — WebM/VP8/VP9, which AVFoundation cannot decode, went to AVFoundation anyway. Such a video survived only if `asset.load(.isPlayable)` happened to return false; when `isPlayable` returned **true** for a container AVFoundation could not actually decode, the item never reached `.readyToPlay`, never errored, and playback **hung forever with no fallback** — the video simply never loaded. Routing now goes through a new `VideoPlayerRouter`, which resolves the container from something that actually carries it: **`diskCacheKey` first** (hosts are expected to put the real filename there, and `MediaPlaybackService.isWebMFile` already keys its `.webm` behavior off it), then each URL's **path extension** (unchanged behavior for hosts that do serve extensioned paths), then, as a last resort, a filename sitting in a URL's **query values** (`?path=Album/clip.webm`).
- **A "playable" video that never became ready hung forever**: `isPlayable` only means the container parsed. `ZoomableMediaView` now watches an AVFoundation item that claimed to be playable and **falls back to the WebView player if it does not reach `.readyToPlay` within 15s**, instead of spinning indefinitely. The window is deliberately generous — a remote stream on a slow connection must not be demoted by mistake — and the fallback re-checks that the view still shows the same AVFoundation-backed item before switching. `.failed` keeps its existing `isPlayable` / `catch` handling.
- **Routing stays narrow on purpose**: MKV/AVI are *also* unsupported by AVFoundation, but WebKit cannot play them either, so they are **not** routed to the WebView player — that would trade one broken player for another. They stay on the AVFoundation path, where the `isPlayable` check and the new readiness timeout now handle them without hanging.

### Fixed (a stuck global disabled swipe navigation for the process lifetime)
- **One interrupted scrub-drag killed swipe navigation until the app was relaunched**: `MediaControlsInteractionState.shared.isInteracting` gates the gallery's swipe handling, is raised by a scrub Slider's `onEditingChanged(true)`, and was cleared **only** by the same Slider's `onEditingChanged(false)`. If the drag was lost mid-flight (view disappeared, gallery dismissed, gesture cancelled) the release never arrived and the flag stayed raised **for the rest of the process**, silently disabling swipe navigation in every later gallery. Added `MediaControlsInteractionState.endInteraction()` and wired it into every teardown path: `MediaGalleryView.onDisappear`, plus the `onDisappear` of all three views that own a scrub Slider (`CustomVideoPlayerView`, `AudioPlayerControlsView`, `CustomWebViewVideoPlayerView`). A stuck flag can no longer outlive the interaction that set it.
- **The singleton is still a singleton.** A process-wide mutable flag driving gesture routing is the root problem, and making it per-gallery instance state is the real fix — but that means threading a binding through `ZoomableMediaView`, `WebViewVideoPlayer` and the audio controls, which is too invasive for a point release. The type now documents that, and the teardown calls make the current design self-healing.

### Fixed (fast flicks did not change slides)
- **A quick flick legitimately failed to register**: the navigation gesture was `DragGesture(minimumDistance: 100)` plus a ~100pt *end*-translation requirement. A flick lifts the finger after ~30-60pt and covers the rest on momentum, so it often never even **started** the gesture, let alone committed it. The thresholds are now `swipeMinimumDistance: 20` (engage), and a swipe commits on **either** `swipeCommitDistance: 50` of real travel (a deliberate slow drag, where there is no momentum to predict) **or** `swipeFlickDistance: 120` of `predictedEndTranslation` (a flick). Direction comes from real travel, falling back to the predicted end when a flick measures zero.
- **Balanced against false positives by keeping the guard the distances no longer provide.** The horizontal-dominance test is what keeps a vertical scroll or a diagonal zoom-pan from flipping slides, so it **stays strict** (`swipeHorizontalDominance: 1.5`) rather than relaxing alongside the distances: a drag 60pt across and 50pt down is still rejected. The existing `isZoomed` / VR-sphere / interaction guards are unchanged (the zoom-pan gesture only applies while zoomed, which the navigation gesture already excludes).

### Added (autoplay a video without running the slideshow)
- **"Play this video" and "run the slideshow" were the same flag**: video playback was gated on `shouldAutoplay: isSlideshowPlaying && isCurrentSlide`, and `isSlideshowPlaying` is set **only** by `startSlideshow()`. A host therefore could not express "play the video when its slide opens, but don't auto-advance the album" — a very common want — without also starting the slideshow. `MediaGalleryConfiguration` gains one **additive, defaulted** member:
  - `autoPlayVideoOnOpen: Bool = false` — plays the current slide's video/audio **without** starting the slideshow.
- **The two are orthogonal.** `slideshowAutoStart` keeps its exact meaning. Autoplay and auto-advance are now separate conditions: `ZoomableMediaView` starts media on `(isSlideshowPlaying || autoPlayVideoOnOpen) && isCurrentSlide`, while **advancing still keys off `isSlideshowPlaying` alone** in `handleVideoComplete()` — so an autoplayed video plays to the end and stays put. The "pose the first frame" paths that assumed `!isSlideshowPlaying` meant "nothing will play this" now consult the same combined condition, so an autoplayed slide plays instead of freezing on its poster frame. `onManualPlayTriggered` (which starts the slideshow) fires only from `togglePlayPause()`, i.e. a real user tap, so autoplay cannot start the slideshow by a side door.

### Tests
- Added `VideoPlayerRoutingTests`: a query-based URL routes on `diskCacheKey` (and pins that its `pathExtension` really is empty — the reason the old test was dead code), `diskCacheKey` beating a misleading URL extension, the extensioned-URL fallback, the query-value last resort, case-insensitivity, MKV/AVI staying on AVFoundation, and an opaque key + extensionless URL leaving AVFoundation to try.
- Added `SwipeNavigationTests`: a fast flick registers, a slow drag registers, and vertical scrolls / ambiguous diagonals / small nudges / a still finger are all rejected — plus a test pinning the threshold balance so a later tweak has to be deliberate.
- Extended `SlideshowConfigurationTests.sourceCompatibility` to assert `autoPlayVideoOnOpen` defaults to `false`, and added `autoPlayVideoOnOpenIsOrthogonal` (neither flag implies the other; both together stay legal). All existing tests stay green (96 total).

## [2.8.0] - 2026-07-14

### Added (host-settable slideshow configuration)
- **A host app could not seed or persist the slideshow's transport state**: `slideshowDuration` was the ONLY host-settable slideshow knob — loop mode, shuffle, and play/pause were private `@State` on `MediaGalleryView` with no configuration field and no way in. A host offering its own slideshow preferences could set the interval but not the loop mode or shuffle, and could not persist what the user picked with the in-gallery buttons. `MediaGalleryConfiguration` gains five **additive, defaulted** members that preserve today's behavior exactly:
  - `slideshowInitialLoopMode: LoopMode = .all` — seeds `loopMode`.
  - `slideshowShuffled: Bool = false` — seeds `isShuffled` **and** its index bookkeeping (`shuffledIndices` / `shuffledPosition`), so a gallery that starts shuffled walks a full permutation pinned to the item already on screen instead of an empty order. The shuffled-order construction is now shared between the seed and `toggleShuffle()` (`MediaGalleryView.shuffledOrder(count:startingAt:)`).
  - `slideshowAutoStart: Bool = false` — starts the slideshow when the gallery appears, once per gallery (returning from the fullscreen cover re-runs `.onAppear` and must not restart it).
  - `onLoopModeChange: ((LoopMode) -> Void)?` and `onShuffleChange: ((Bool) -> Void)?` — fire from `cycleLoopMode()` / `toggleShuffle()` so the host can persist the user's choice, following the existing `onIndexChange` / `onVRProjectionChange` convention.
- **Seeds are INITIAL values, not overrides.** The short-clip rule (`onVRDurationKnown` / `playbackService.duration` forcing `.one` for media under 120s, guarded by `autoLoopApplied`) is untouched and still wins over a seeded loop mode on first play, exactly as it did over the old `.all` default. The seeded loop/shuffle state is pushed onto the shared `MediaPlaybackService` in `.onAppear` via `syncLoopModeToService()` and a new `syncShuffleToService()` — the latter drives the service's *toggle*-only shuffle API to the value held rather than flipping it blind.

### Changed
- **A host-side slideshow interval is no longer permanently shadowed by the in-gallery menu**: the play button's duration context menu sets a view-local `customSlideshowDuration` that overrode `configuration.slideshowDuration` for the rest of the gallery's life, with no way for the host to read or reset it — so once the user touched the menu, a host's own interval picker did nothing. Changing `configuration.slideshowDuration` now clears the override. The menu keeps its intent: the override still wins until the host changes the value again.

### Tests
- Added `SlideshowConfigurationTests`: source compatibility (a config built from ONLY the pre-existing parameters compiles, and the new knobs default to today's behavior), seed round-tripping, and `shuffledOrder(count:startingAt:)` coherence (full permutation, current index first, empty collection safe). All existing tests stay green.

## [2.7.4] - 2026-07-07

### Fixed (animated images black in the viewer)
- **Every remote animated image (GIF/APNG/animated WebP) rendered as a black screen in the full-screen viewer while grid thumbnails worked**: the native animated renderer introduced in v2.7.0 (`WebViewAnimatedImageController`, replacing the WKWebView path) downloaded the image with plain `URLSession.shared`, which rejects the self-signed certificates host apps (Enter Space) use for their local HTTPS media servers. The TLS handshake failed before a single byte arrived, the completion handler bailed silently, `currentFrame` stayed nil, and the viewer showed black. Thumbnails kept working because the host app fetches those bytes itself. The controller now uses a shared **trust-evaluating session** (`MediaStreamConfiguration.trustEvaluatingSession`, new) whose delegate consults the host's `serverTrustEvaluator` — the same pattern the video streaming paths (`RCStreamingResourceLoader`, `WebViewVideoPlayer`) already used. Hosts without an evaluator get default certificate handling, so nothing changes for normal HTTPS.
- **Silent failures in the animated download/decode path now log**: download errors, HTTP ≥400 responses, and `CGImageSourceCreateWithData` failures each print a `[MediaStream]` diagnostic instead of leaving a black view with no trace.
- `MediaGalleryView.loadAnimatedGIF(from:)` switched to the trust-evaluating session for the same reason.

## [2.7.3] - 2026-06-14

### Fixed (sensitive-content gallery — two slideshow navigation defects)
- **No reachable dismiss when the CURRENT item is individually shielded (per-item, not just bulk)**: in `MediaGalleryView`, the control bar carrying the Close/Back button is shown only `if … && !shouldBulkBlock` and it **auto-hides** — and the per-item shield (`currentOverlayVerdict.isShielded && !shouldBulkBlock`) is layered over it. So a single shielded slideshow item covered the auto-hiding bar with **no persistent way out** — the user was STUCK (v2.7.2 only added a persistent Done for the bulk case). The slideshow now shows a **persistent, never-auto-hidden top nav bar layered ABOVE the shield whenever the current item is shielded OR the gallery is bulk blocked**: a **Back-to-grid** arrow (id `sca.slideshow.persistentBack`) when a grid exists (`onBackToGrid != nil`), plus a **Dismiss** `xmark` (id `sca.slideshow.persistentDismiss`) calling `onDismiss`. The dismiss is an `xmark` (NOT labelled "Done"), so the bulk state still exposes exactly ONE element labelled "Done" (`sca.bulk.done`); the persistent dismiss is suppressed in the bulk case to avoid shadowing that Done. Share/Download remain gated off while shielded (v2.7.2's leak gate is unchanged). The adult-gated Reveal All stays on the per-item reveal control / bulk overlay.
- **Back-to-grid regressed to a plain dismiss for direct slideshow entry**: `MediaGalleryFullView` had `onBackToGrid: enteredSlideshowDirectly ? nil : { … }`, which stripped the Back-to-grid arrow for hosts that open straight into the slideshow (Ari / Enter Space). `MediaGalleryFullView` **always** owns a grid (kept alive behind the slideshow), so `onBackToGrid` is now **always** wired — the slideshow always offers Back-to-grid (returning to the thumbnails) and a dismiss to leave entirely, even when shielded. The narrow anti-bounce behavior the flag protected — a fully-shielded gallery's blocked Done must NOT drop onto a still-blocked grid and force a second Done — is preserved differently: `onDismiss` still fully EXITS when `enteredSlideshowDirectly` (the bulk overlay's Reveal-gated Done and the persistent dismiss `xmark` both call it), while the Back-to-grid arrow simply un-covers the grid (which, if bulk-blocked, renders its OWN block + Done from v2.7.1/v2.7.2).

### Tests
- Added `testPerItemShieldedSlideshowHasReachableDismiss` (per-item shielded slideshow — `-scaStart slideshow -scaFlag some -scaAge undetermined` on a shielded item — exposes a reachable persistent Dismiss that leaves the gallery), `testGridEntrySlideshowShowsBackToGridAndReturns` (entering through the grid then into the slideshow shows the Back-to-grid arrow and returns to the grid), and `testBulkBlockSlideshowStillHasReachableDone` (the bulk-block slideshow still has a reachable `sca.bulk.done`) to `MediaStreamSCAUITests`. All existing tests stay green.

## [2.7.2] - 2026-06-13

### Fixed (sensitive-content gallery — CRITICAL slideshow gap)
- **A fully-sensitive SLIDESHOW had no dismiss and leaked**: the always-reachable bulk block existed only in the GRID (`MediaGalleryGridView.bulkBlockOverlay`). The slideshow (`MediaGalleryView`) had no bulk block — only a top control bar with a Share button and an **auto-hiding** Close. When the whole gallery was sensitive, the shield covered the content and the auto-hiding Close sat UNDER it, so a user who opened straight into the slideshow (Ari / Enter Space) was **stuck with no Done** (critical for minors, who can never reveal). The slideshow now presents the SAME persistent bulk block: an always-on-top `Done` (id `sca.bulk.done`, never auto-hidden) plus an adult-gated `Reveal All` (id `sca.bulk.revealAll`) — exactly ONE Done in that state, and it dismisses without revealing.
- **Unrevealed sensitive media could be exfiltrated from the slideshow**: the slideshow's `Share` and per-item `Download` controls are now **hidden whenever the current item is sensitive and not revealed**. Non-sensitive items, or items a verified adult has revealed, share/download normally.
- **Extracted a SHARED bulk-block gate**: `SensitiveOverlayController.shouldBulkBlock(forKeys:totalCount:)` is now the single source of truth both the grid and the slideshow call, so they can never disagree about whether the gallery is fully blocked. The denominator is the TOTAL item count (gated + safe) — passing only the gated-key count would make a minority of flagged items look "100% sensitive" and wrongly bulk-block.
- **Duplicate bulk overlay under the slideshow**: `MediaGalleryFullView` kept the grid alive (via `.opacity`) behind the slideshow; when fully sensitive, the grid drew its OWN bulk block underneath, producing two `sca.bulk.done` buttons (the slideshow's read as not-hittable). The grid now takes a `suppressBulkOverlay` flag and stops drawing its block while the slideshow is on top. A direct slideshow entry's `Done` fully exits the gallery (no bounce to a second identical block).

### Tests
- Added `testSlideshowBulkBlockHasSingleDoneAndNoShareUndetermined` (exactly one Done, dismisses without revealing, Share + Download absent), `testSlideshowBulkBlockRevealAllRestoresShareVerifiedAdult` (Reveal All clears the block and Share returns), and `testSlideshowBulkBlockMinorNoRevealButCanDismiss` to `MediaStreamSCAUITests`. Added unit tests for the shared `shouldBulkBlock(forKeys:totalCount:)` gate (minority does NOT block, majority blocks, inactive guard never blocks, clears after Reveal-All).

## [2.7.1] - 2026-06-13

### Fixed (sensitive-content gallery)
- **Duplicate "Done" when the gallery is fully blocked**: when the bulk block covers the whole gallery, the navigation-toolbar trailing group (the chrome `Done`, the `MediaDownloadButton`, and the multi-select controls) is now **suppressed** — gated on `shouldBulkBlock`, the same condition that presents `bulkBlockOverlay`. The block overlay's own always-reachable `Done` (id `sca.bulk.done`) is the ONLY visible Done, eliminating the two overlapping Done buttons at the top-right. A fully-shielded gallery also no longer offers download/select of sensitive content.
- **Reveal survived backgrounding the app**: both `MediaGalleryGridView` and the slideshow `MediaGalleryView` now observe `@Environment(\.scenePhase)` and call `SensitiveOverlayController.resetReveals()` when the phase becomes `.background`, so a per-item reveal or Reveal-All is dropped when the app is backgrounded while the gallery stays open — returning to the foreground shows sensitive content blurred again. The re-guard is gated strictly on `.background` (not the transient `.inactive` from a Control Center pull-down / app-switcher peek) to avoid over-aggressive re-blurring.

### Tests
- Added `testBulkBlockShowsExactlyOneDone` (asserts exactly one `Done` and no `Download` while fully blocked, and that the single Done dismisses), `testGridRevealReGuardsAfterBackgrounding`, and `testSlideshowRevealReGuardsAfterBackgrounding` (reveal → `XCUIDevice.shared.press(.home)` → `app.activate()` → assert re-shielded) to `MediaStreamSCAUITests`. Hardened the pre-existing slideshow/reset tests against the simulator's intermittent sign-in sheet stealing focus mid-tap.

## [2.7.0] - 2026-06-13

### Added
- **Demo app + automated XCUITest harness** (`Example/`): a `MediaStreamDemo` iOS app (generated by XcodeGen from `Example/project.yml`) hosts the MediaStream gallery against a STUBBED `SensitiveOverlayController`. Age status (`verified-adult` / `undetermined` / `minor`) and flag mode (`all` / `some` / `none`) are settable via launch arguments, and a `some` mode flags only a MINORITY of items so the per-item shield is reachable below the bulk threshold. A comprehensive XCUITest suite runs **headless on the iOS Simulator** and taps the real controls to verify: per-item shield single-tap reveal, bulk block + Reveal-All + reachable Done, age gating, slideshow reveal with no control collision, and reveal-resets-on-dismiss. Wired into CI as the `demo-uitests` job.
- `SensitiveOverlayController.resetReveals()` and `isKeyRevealedInScope(_:)`, plus an optional `canRevealAll:` gate on the initializer.

### Fixed (sensitive-content gallery)
- **Reveal-All was global + permanent**: reveal / reveal-all state is now scoped to the gallery view instance (tracked inside `SensitiveOverlayController`) and RESET when the gallery is dismissed (`resetReveals()` on `onDisappear`), so reopening shows content blurred again instead of staying revealed until force-quit.
- **"Show Anyway" appeared on already-revealed content**: the per-item reveal control is suppressed the moment a key is revealed (and whenever the item is no longer shielded).
- **Reveal button collided with slideshow transport controls**: the full-screen viewer's reveal/verify control is now pinned to the vertical center, never overlapping the bottom transport row; both stay independently hittable.
- **Gallery couldn't be dismissed while the bulk block / Reveal-All was shown**: the grid bulk block now layers an always-on-top, never-captured Done control above the block's touch-absorber, so the user (including a minor who can never reveal) can always leave.

### Changed
- `SensitiveOverlayController`'s `overlayVerdict` / `diskPersistable` / `canRevealKey` / `canVerifyKey` / `revealKey` / `revealAllAction` are now methods that layer the controller's view-scoped reveal state over the host's base closures (call sites unchanged).

## [2.6.0] - 2026-06-13

### Added
- **Blur-OVERLAY sensitive gallery (not a baked bitmap)**: `MediaGalleryConfiguration.sensitiveOverlay` lets a host inject a `SensitiveOverlayController`; the grid cell and slideshow then render the REAL image and lay a SwiftUI `.blur` overlay over flagged items. A verified adult's reveal removes the overlay and the sharp image (already on screen) shows instantly — no cache rebuild.
- `SensitiveOverlayVerdict`, `SensitiveOverlayController`, `SensitiveOverlayItem`, and the `.sensitiveBlurOverlay(_:)` modifier.
- **No-disk-persistence of sensitive thumbnails**: the gallery forces `diskCacheKey = nil` for any item the controller marks non-persistable (sensitive / unanalyzed / failed), so a flagged thumbnail never reaches the disk thumbnail cache regardless of the host's `MediaItem.diskCacheKey`.
- **Host-configurable, generic block copy**: `SensitiveBlockCopy` (defaults are generic — "Sensitive Content" / "This content contains sensitive media…", no "conversation" wording). `sensitiveSurfaceBlock(...)` takes an optional `copy:`; conversation hosts may override.

### Changed
- The full-screen `sensitiveSurfaceBlock` no longer hard-codes "conversation" in its body text — generic by default.

## [2.5.0] - 2026-06-13

### Added
- **SensitiveContent component**: unified `SensitiveContentPolicy` + `sensitiveSurfaceBlock(...)` surface shared by Enter Space and Ari, including `sensitiveSurfaceBlock(topInteractivePassthrough:)` for hosts with custom navigation bars.
- Verify-age success now reveals the protected session, with policy-wiring tests covering the flow.
- Self-signed loopback HTTPS streaming via `RCStreamingResourceLoader` and a cross-platform `serverTrustEvaluator`.

### Fixed
- Out-of-bounds crash when `MediaGalleryView` receives an empty items array.
- macOS gallery arrow/space keyboard navigation.
- Video buffering jitter and swipe navigation being blocked by controls.

### Changed
- macOS thumbnail/zoom downsampling switched from `NSImage.lockFocus` to `CGContext`.
- CI compiles cleanly on the Xcode 16 runner with Swift 6 `Sendable` warnings cleared.

[2.5.0]: https://github.com/blaineam/MediaStream/releases/tag/v2.5.0
