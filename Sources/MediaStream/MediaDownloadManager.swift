//
//  MediaDownloadManager.swift
//  MediaStream
//
//  Manages downloading and caching media files locally.
//  When MediaStreamConfiguration.encryptDownloads is true, files are stored encrypted
//  using the configured encryptionProvider, and background playback is not supported.
//  When encryption is off, files are stored unencrypted for AVPlayer background access.
//

import Foundation
import AVFoundation

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Progress information for download operations
public struct DownloadProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let currentItemName: String?
    public let bytesDownloaded: Int64
    public let totalBytes: Int64

    public var fractionCompleted: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    public var currentItemProgress: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(bytesDownloaded) / Double(totalBytes)
    }
}

/// State of the download manager
public enum DownloadState: Equatable, Sendable {
    case idle
    case downloading(completed: Int, total: Int)
    case completed
    case cancelled
    case failed(String)

    public static func == (lhs: DownloadState, rhs: DownloadState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.completed, .completed), (.cancelled, .cancelled):
            return true
        case (.downloading(let lhsC, let lhsT), .downloading(let rhsC, let rhsT)):
            return lhsC == rhsC && lhsT == rhsT
        case (.failed(let lhsError), .failed(let rhsError)):
            return lhsError == rhsError
        default:
            return false
        }
    }
}

/// Singleton manager for downloading and caching media files locally.
/// When encryptDownloads is false (default): files stored unencrypted for AVPlayer background access.
/// When encryptDownloads is true: files stored encrypted with .enc extension; no background playback.
@MainActor
public final class MediaDownloadManager: ObservableObject {

    // MARK: - Singleton

    public static let shared = MediaDownloadManager()

    // MARK: - Published Properties

    @Published public private(set) var downloadState: DownloadState = .idle
    @Published public private(set) var progress: DownloadProgress?

    // MARK: - Storage

    private let fileManager = FileManager.default

    /// The directory where downloaded media files are stored.
    /// Files are named `{cacheKey}.{ext}` or `{cacheKey}.{ext}.enc` when encrypted.
    public let downloadDirectory: URL

    /// Suffix appended to encrypted download files
    private static let encryptedSuffix = "enc"

    /// Active download task (cancellable)
    private var downloadTask: Task<Void, Never>?

    /// Temp files created for decrypted playback - cleaned up on next access or clearAllDownloads
    private var tempPlaybackFiles: [URL] = []

    /// URLSession for downloads
    private lazy var urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600 // 10 minutes for large files
        return URLSession(configuration: config)
    }()

    // MARK: - Initialization

    private init() {
        // Use Caches directory for downloaded media
        // ~/Library/Caches/MediaStream/DownloadedMedia/
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        downloadDirectory = cachesDir
            .appendingPathComponent("MediaStream", isDirectory: true)
            .appendingPathComponent("DownloadedMedia", isDirectory: true)

        // Create directory if it doesn't exist
        try? FileManager.default.createDirectory(at: downloadDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Public API

    /// Check if a media item is cached locally
    public func isCached(mediaItem: any MediaItem) -> Bool {
        guard let localURL = localURL(for: mediaItem) else { return false }
        return fileManager.fileExists(atPath: localURL.path)
    }

    /// Check if all items in a collection are cached
    public func allCached(_ items: [any MediaItem]) -> Bool {
        let cacheableItems = items.filter { canCache($0) }
        guard !cacheableItems.isEmpty else { return false }
        return cacheableItems.allSatisfy { isCached(mediaItem: $0) }
    }

    /// Check if any items in a collection are cached
    public func anyCached(_ items: [any MediaItem]) -> Bool {
        return items.contains { isCached(mediaItem: $0) }
    }

    /// Get count of cached items
    public func cachedCount(of items: [any MediaItem]) -> Int {
        return items.filter { isCached(mediaItem: $0) }.count
    }

    /// Get the local file URL for a cached media item.
    /// Returns a URL with `.enc` extension when encryptDownloads is true.
    /// Use `playbackURL(for:)` to get a URL usable by AVPlayer.
    public func localURL(for mediaItem: any MediaItem) -> URL? {
        guard let cacheKey = mediaItem.diskCacheKey else { return nil }
        // The key is host-supplied and becomes a file name under the cache
        // directory: refuse anything that could climb out of it.
        guard !cacheKey.split(separator: "/", omittingEmptySubsequences: false).contains("..") else { return nil }

        let ext = fileExtension(for: mediaItem)
        if MediaStreamConfiguration.encryptDownloads {
            let filename = "\(cacheKey).\(ext).\(MediaDownloadManager.encryptedSuffix)"
            return downloadDirectory.appendingPathComponent(filename)
        } else {
            let filename = "\(cacheKey).\(ext)"
            return downloadDirectory.appendingPathComponent(filename)
        }
    }

    /// Get a URL suitable for AVPlayer playback.
    /// When encryptDownloads is true, decrypts the file to a temporary location.
    /// When encryptDownloads is false, returns the local URL directly.
    /// Returns nil if the file is not cached or decryption fails.
    public func playbackURL(for mediaItem: any MediaItem) async -> URL? {
        guard let fileURL = localURL(for: mediaItem) else { return nil }
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }

        // Not encrypted — return directly
        guard MediaStreamConfiguration.encryptDownloads,
              let provider = MediaStreamConfiguration.encryptionProvider else {
            return fileURL
        }

        // Decrypt to a temp file for playback.
        // Run I/O and crypto on a background thread — both Data(contentsOf:) and
        // AES-GCM decryption are synchronous and can block for seconds on large
        // video files, which would freeze the UI if run on the main actor.
        let originalExt = fileURL.deletingPathExtension().pathExtension
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ms_play_\(UUID().uuidString)")
            .appendingPathExtension(originalExt)

        do {
            try await Task.detached(priority: .userInitiated) {
                let encryptedData = try Data(contentsOf: fileURL)
                let decryptedData = try provider.decrypt(encryptedData)
                try decryptedData.write(to: tempURL, options: [.atomic, .completeFileProtection])
            }.value

            // Track temp file for cleanup (back on main actor)
            tempPlaybackFiles.append(tempURL)
            pruneOldTempFiles()

            #if DEBUG
            print("[MediaDownloadManager] Decrypted to temp for playback: \(tempURL.lastPathComponent)")
            #endif
            return tempURL
        } catch {
            // Clean up the temp file if it was partially written
            try? FileManager.default.removeItem(at: tempURL)
            #if DEBUG
            print("[MediaDownloadManager] Failed to decrypt for playback: \(error)")
            #endif
            return nil
        }
    }

    /// Check if a media item can be cached (has diskCacheKey).
    /// All types (image, video, audio) are supported; animated images are excluded
    /// only when the item itself returns nil from diskCacheKey.
    /// Note: sourceURL may be loaded asynchronously, so we only check diskCacheKey here.
    public func canCache(_ mediaItem: any MediaItem) -> Bool {
        return mediaItem.diskCacheKey != nil
    }

    /// Download all media items that support caching
    public func downloadAll(
        _ items: [any MediaItem],
        headerProvider: @escaping @Sendable (URL) async -> [String: String]?
    ) async {
        // Don't start a new download if one is already in progress
        if case .downloading = downloadState {
            #if DEBUG
            print("[MediaDownloadManager] Download already in progress, ignoring request")
            #endif
            return
        }

        // Filter to only cacheable items that aren't already cached
        let itemsToDownload = items.filter { canCache($0) && !isCached(mediaItem: $0) }

        guard !itemsToDownload.isEmpty else {
            downloadState = .completed
            return
        }

        downloadState = .downloading(completed: 0, total: itemsToDownload.count)
        progress = DownloadProgress(
            completed: 0,
            total: itemsToDownload.count,
            currentItemName: nil,
            bytesDownloaded: 0,
            totalBytes: 0
        )

        // Create cancellable task
        downloadTask = Task {
            var completedCount = 0

            for item in itemsToDownload {
                // Check for cancellation
                if Task.isCancelled {
                    downloadState = .cancelled
                    progress = nil
                    return
                }

                // Get source URL - try sourceURL first, then load asynchronously.
                // isEphemeralSource tracks whether the URL was written to a temp file
                // by loadImageURL() so we can clean it up after the download finishes.
                let sourceURL: URL?
                var isEphemeralSource = false
                if let directURL = item.sourceURL {
                    sourceURL = directURL
                } else if item.type == .video {
                    sourceURL = await item.loadVideoURL()
                } else if item.type == .audio {
                    sourceURL = await item.loadAudioURL()
                } else if item.type == .image || item.type == .animatedImage {
                    // loadImageURL() may decrypt to a temp file for private items
                    let url = await item.loadImageURL()
                    sourceURL = url
                    if let url, url.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
                        isEphemeralSource = true
                    }
                } else {
                    sourceURL = nil
                }

                guard let sourceURL = sourceURL else {
                    #if DEBUG
                    print("[MediaDownloadManager] No URL available for item: \(item.id)")
                    #endif
                    completedCount += 1
                    continue
                }

                // Update progress
                let itemName = sourceURL.lastPathComponent
                progress = DownloadProgress(
                    completed: completedCount,
                    total: itemsToDownload.count,
                    currentItemName: itemName,
                    bytesDownloaded: 0,
                    totalBytes: 0
                )

                // Download the file
                do {
                    try await downloadFile(
                        item: item,
                        sourceURL: sourceURL,
                        headerProvider: headerProvider,
                        progressUpdate: { [weak self] bytesDownloaded, totalBytes in
                            Task { @MainActor in
                                self?.progress = DownloadProgress(
                                    completed: completedCount,
                                    total: itemsToDownload.count,
                                    currentItemName: itemName,
                                    bytesDownloaded: bytesDownloaded,
                                    totalBytes: totalBytes
                                )
                            }
                        }
                    )
                    completedCount += 1
                    downloadState = .downloading(completed: completedCount, total: itemsToDownload.count)
                    // Clean up ephemeral temp file created by loadImageURL() for private items
                    if isEphemeralSource {
                        try? FileManager.default.removeItem(at: sourceURL)
                    }
                } catch {
                    if Task.isCancelled {
                        // Also clean up on cancellation
                        if isEphemeralSource { try? FileManager.default.removeItem(at: sourceURL) }
                        downloadState = .cancelled
                        progress = nil
                        return
                    }
                    #if DEBUG
                    print("[MediaDownloadManager] Failed to download \(itemName): \(error)")
                    #endif
                    completedCount += 1  // Continue with next item
                    downloadState = .downloading(completed: completedCount, total: itemsToDownload.count)
                    // Clean up even on failure
                    if isEphemeralSource { try? FileManager.default.removeItem(at: sourceURL) }
                }
            }

            // All done
            if !Task.isCancelled {
                downloadState = .completed
                progress = nil
            }
        }

        // Await the task
        await downloadTask?.value
    }

    /// Cancel any active download
    public func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        downloadState = .cancelled
        progress = nil
    }

    /// Clear all downloaded media files
    public func clearAllDownloads() {
        cancelDownload()
        cleanupTempPlaybackFiles()

        do {
            try fileManager.removeItem(at: downloadDirectory)
            try fileManager.createDirectory(at: downloadDirectory, withIntermediateDirectories: true)
            downloadState = .idle
            #if DEBUG
            print("[MediaDownloadManager] Cleared all downloads")
            #endif
        } catch {
            #if DEBUG
            print("[MediaDownloadManager] Failed to clear downloads: \(error)")
            #endif
        }
    }

    /// Clear downloads for specific items
    public func clearDownloads(for items: [any MediaItem]) {
        for item in items {
            if let localURL = localURL(for: item) {
                try? fileManager.removeItem(at: localURL)
            }
        }

        // If no downloads remain, reset state
        if let contents = try? fileManager.contentsOfDirectory(at: downloadDirectory, includingPropertiesForKeys: nil),
           contents.isEmpty {
            downloadState = .idle
        }
    }

    /// Migrate existing downloaded files when the encryptDownloads setting changes.
    /// When enabling encryption: encrypts all plain files and renames with .enc extension.
    /// When disabling encryption: decrypts all .enc files and removes the extension.
    /// - Parameter encrypt: true to encrypt existing plain files, false to decrypt .enc files
    public func migrateEncryption(encrypt: Bool) async {
        guard let provider = MediaStreamConfiguration.encryptionProvider else {
            #if DEBUG
            print("[MediaDownloadManager] Cannot migrate: no encryptionProvider configured")
            #endif
            return
        }

        #if DEBUG
        print("[MediaDownloadManager] Starting download migration — encrypt: \(encrypt)")
        #endif
        var migratedCount = 0
        var failedCount = 0

        guard let enumerator = fileManager.enumerator(
            at: downloadDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        // Collect URLs first to avoid mutating directory while enumerating
        var fileURLs: [URL] = []
        while let fileURL = enumerator.nextObject() as? URL {
            fileURLs.append(fileURL)
        }

        for fileURL in fileURLs {
            let isEncrypted = fileURL.pathExtension.lowercased() == MediaDownloadManager.encryptedSuffix

            if encrypt && !isEncrypted {
                // Encrypt plain file: read → encrypt → write .enc → verify → remove original
                do {
                    let rawData = try Data(contentsOf: fileURL)
                    let encryptedData = try provider.encrypt(rawData)
                    let destURL = fileURL.appendingPathExtension(MediaDownloadManager.encryptedSuffix)
                    try encryptedData.write(to: destURL, options: [.atomic, .completeFileProtection])
                    // Verify the new file exists and has data before removing the original
                    guard fileManager.fileExists(atPath: destURL.path),
                          let attrs = try? fileManager.attributesOfItem(atPath: destURL.path),
                          let size = attrs[.size] as? UInt64, size > 0 else {
                        #if DEBUG
                        print("[MediaDownloadManager] Verification failed for \(destURL.lastPathComponent), keeping original")
                        #endif
                        failedCount += 1
                        continue
                    }
                    try fileManager.removeItem(at: fileURL)
                    migratedCount += 1
                } catch {
                    #if DEBUG
                    print("[MediaDownloadManager] Failed to encrypt \(fileURL.lastPathComponent): \(error)")
                    #endif
                    failedCount += 1
                }
            } else if !encrypt && isEncrypted {
                // Decrypt .enc file: read → decrypt → write without .enc → verify → remove original
                do {
                    let encryptedData = try Data(contentsOf: fileURL)
                    let decryptedData = try provider.decrypt(encryptedData)
                    let destURL = fileURL.deletingPathExtension() // removes .enc
                    try decryptedData.write(to: destURL, options: [.atomic, .completeFileProtection])
                    // Verify the new file exists and has data before removing the original
                    guard fileManager.fileExists(atPath: destURL.path),
                          let attrs = try? fileManager.attributesOfItem(atPath: destURL.path),
                          let size = attrs[.size] as? UInt64, size > 0 else {
                        #if DEBUG
                        print("[MediaDownloadManager] Verification failed for \(destURL.lastPathComponent), keeping original")
                        #endif
                        failedCount += 1
                        continue
                    }
                    try fileManager.removeItem(at: fileURL)
                    migratedCount += 1
                } catch {
                    #if DEBUG
                    print("[MediaDownloadManager] Failed to decrypt \(fileURL.lastPathComponent): \(error)")
                    #endif
                    failedCount += 1
                }
            }
        }

        #if DEBUG
        print("[MediaDownloadManager] Migration complete: \(migratedCount) files migrated, \(failedCount) failed")
        #endif
    }

    /// Remove temp decryption files created for playback
    public func cleanupTempPlaybackFiles() {
        for url in tempPlaybackFiles {
            try? fileManager.removeItem(at: url)
        }
        tempPlaybackFiles.removeAll()
    }

    /// Delete all encrypted download files (.enc). Used when the passphrase is
    /// removed or changed — the files can no longer be decrypted, so they are
    /// discarded. Downloads will be re-fetched on demand.
    public func clearEncryptedDownloads() {
        guard let enumerator = fileManager.enumerator(
            at: downloadDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        var count = 0
        while let fileURL = enumerator.nextObject() as? URL {
            if fileURL.pathExtension == MediaDownloadManager.encryptedSuffix {
                try? fileManager.removeItem(at: fileURL)
                count += 1
            }
        }
        #if DEBUG
        print("[MediaDownloadManager] Cleared \(count) encrypted download files")
        #endif
    }

    /// Get current cache statistics
    public var stats: (fileCount: Int, diskMB: Double) {
        var totalSize: Int64 = 0
        var fileCount = 0

        if let enumerator = fileManager.enumerator(
            at: downloadDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            while let fileURL = enumerator.nextObject() as? URL {
                if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    totalSize += Int64(size)
                    fileCount += 1
                }
            }
        }

        return (fileCount, Double(totalSize) / 1024.0 / 1024.0)
    }

    // MARK: - Private Helpers

    /// Download a single file, encrypting it if encryptDownloads is true
    private func downloadFile(
        item: any MediaItem,
        sourceURL: URL,
        headerProvider: @escaping @Sendable (URL) async -> [String: String]?,
        progressUpdate: @escaping (Int64, Int64) -> Void
    ) async throws {
        guard let destinationURL = localURL(for: item) else {
            throw DownloadError.invalidDestination
        }

        // Skip if already exists
        if fileManager.fileExists(atPath: destinationURL.path) {
            return
        }

        // Local file:// URLs — read directly instead of going through URLSession.
        // This covers AI-generated videos that already live on disk, including private
        // videos that were decrypted to a temp location by loadVideoURL().
        if sourceURL.isFileURL {
            if MediaStreamConfiguration.encryptDownloads,
               let provider = MediaStreamConfiguration.encryptionProvider {
                let encryptedData = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                    let rawData = try Data(contentsOf: sourceURL)
                    return try provider.encrypt(rawData)
                }.value
                try encryptedData.write(to: destinationURL, options: .atomic)
                #if DEBUG
                print("[MediaDownloadManager] Copied and encrypted local file: \(destinationURL.lastPathComponent)")
                #endif
            } else {
                try await Task.detached(priority: .userInitiated) {
                    let rawData = try Data(contentsOf: sourceURL)
                    try rawData.write(to: destinationURL, options: .atomic)
                }.value
                #if DEBUG
                print("[MediaDownloadManager] Copied local file: \(destinationURL.lastPathComponent)")
                #endif
            }
            return
        }

        let tempURL: URL
        if sourceURL.scheme == DirectStreamingScheme {
            // In-process source: pull it down in ranged chunks (no HTTP involved).
            tempURL = try await Self.downloadDirect(sourceURL, progressUpdate: progressUpdate)
        } else {
        // Get headers for authenticated requests
        let headers = await headerProvider(sourceURL)

        // Only fetch over http(s): a host-supplied ftp:/data:/custom scheme must
        // not reach URLSession (file: is handled above).
        guard let scheme = sourceURL.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw DownloadError.invalidDestination
        }

        var request = URLRequest(url: sourceURL)
        if let sanitized = MediaStreamConfiguration.sanitizedHeaders(headers) {
            for (key, value) in sanitized {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }

        // Download with progress tracking
        let maxBytes = ResponseSizeLimit.maxDownloadBytes
        let (downloaded, response) = try await CappedDownload.run(request, configuration: urlSession.configuration, limit: maxBytes)
        tempURL = downloaded

        // Backstop: refuse (and delete) anything over the cap even if the delegate was not consulted.
        let savedSize = (try? fileManager.attributesOfItem(atPath: downloaded.path)[.size] as? Int64) ?? 0
        guard ResponseSizeLimit.allows(received: savedSize, limit: maxBytes) else {
            try? fileManager.removeItem(at: downloaded)
            throw ResponseTooLargeError(limit: maxBytes)
        }

        // Check response
        if let httpResponse = response as? HTTPURLResponse {
            guard (200...299).contains(httpResponse.statusCode) else {
                throw DownloadError.httpError(httpResponse.statusCode)
            }
        }
        }

        // Whatever happens below, the downloaded temp file must not outlive this call
        // (HTTP error bodies, encryption or move failures); a successful move makes this a no-op.
        defer { try? fileManager.removeItem(at: tempURL) }

        // Encrypt if needed, then move to final destination
        try? fileManager.removeItem(at: destinationURL)

        if MediaStreamConfiguration.encryptDownloads,
           let provider = MediaStreamConfiguration.encryptionProvider {
            // Read downloaded data, encrypt it, write encrypted file — off main thread
            let encryptedData = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                let rawData = try Data(contentsOf: tempURL)
                return try provider.encrypt(rawData)
            }.value
            try? fileManager.removeItem(at: tempURL)
            try encryptedData.write(to: destinationURL, options: .atomic)
            #if DEBUG
            print("[MediaDownloadManager] Downloaded and encrypted: \(destinationURL.lastPathComponent)")
            #endif
        } else {
            // Store unencrypted
            try fileManager.moveItem(at: tempURL, to: destinationURL)
            #if DEBUG
            print("[MediaDownloadManager] Downloaded: \(destinationURL.lastPathComponent)")
            #endif
        }
    }

    /// Whether this item may keep playing after the app is backgrounded: cached
    /// locally, or audio streamed in-process (no localhost server to die).
    /// Callers still check `MediaStreamConfiguration.backgroundAudioEnabled`.
    public func isBackgroundPlayable(mediaItem: any MediaItem) -> Bool {
        // A cached file encrypted at rest cannot be played by AVPlayer in the background.
        if isCached(mediaItem: mediaItem) && !MediaStreamConfiguration.encryptDownloads { return true }
        return mediaItem.type == .audio && MediaStreamConfiguration.directAudioStreaming
    }

    /// Pulls an `espace-direct://` file to a temp file through the host's range reader.
    static func downloadDirect(_ url: URL, progressUpdate: (Int64, Int64) -> Void) async throws -> URL {
        guard let (remote, path) = DirectStreamingURL.parse(url),
              let reader = MediaStreamConfiguration.directRangeReader else {
            throw DownloadError.invalidDestination
        }
        let total = try await MediaStreamConfiguration.directSizeProvider?(remote, path) ?? 0
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        let handle = try FileHandle(forWritingTo: temp)
        defer { try? handle.close() }
        do {
            var offset: Int64 = 0
            while total == 0 || offset < total {
                try Task.checkCancellation()
                let data = try await reader(remote, path, offset, 2 * 1024 * 1024)
                if data.isEmpty { break }
                try handle.write(contentsOf: data)
                offset += Int64(data.count)
                progressUpdate(offset, total)
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        return temp
    }

    /// Get file extension for a media item
    private func fileExtension(for mediaItem: any MediaItem) -> String {
        // Try to get extension from sourceURL
        if let sourceURL = mediaItem.sourceURL {
            let ext = sourceURL.pathExtension.lowercased()
            if !ext.isEmpty {
                return ext
            }
        }

        // Fallback based on media type
        switch mediaItem.type {
        case .video:
            return "mp4"
        case .audio:
            return "mp3"
        case .image:
            return "jpg"
        case .animatedImage:
            return "gif"
        }
    }

    /// Keep only the most recent N temp playback files to avoid unbounded growth
    private func pruneOldTempFiles(keepLast: Int = 3) {
        guard tempPlaybackFiles.count > keepLast else { return }
        let toRemove = tempPlaybackFiles.dropLast(keepLast)
        for url in toRemove {
            try? fileManager.removeItem(at: url)
        }
        tempPlaybackFiles = Array(tempPlaybackFiles.suffix(keepLast))
    }
}

// MARK: - Errors

enum DownloadError: Error, LocalizedError {
    case invalidDestination
    case httpError(Int)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidDestination:
            return String(localized: "Invalid download destination", bundle: .module)
        case .httpError(let code):
            return String(localized: "HTTP error: \(code)", bundle: .module)
        case .cancelled:
            return String(localized: "Download cancelled", bundle: .module)
        }
    }
}
