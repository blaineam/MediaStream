//
//  ResponseSizeLimit.swift
//  MediaStream
//
//  Size caps for in-library network fetches, so a hostile or broken server
//  cannot make the host app buffer or store an unbounded response.
//

import Foundation

public enum ResponseSizeLimit {
    /// Cap for one animated image fetched into memory (default 256 MiB).
    public nonisolated(unsafe) static var maxAnimatedImageBytes: Int64 = 256 * 1024 * 1024
    /// Cap for one file saved by the download manager (default 64 GiB).
    public nonisolated(unsafe) static var maxDownloadBytes: Int64 = 64 * 1024 * 1024 * 1024

    /// True when a declared length (-1 / unknown allowed) is within the limit.
    static func allows(declared: Int64, limit: Int64) -> Bool {
        declared <= limit
    }

    /// True when `received` bytes so far are within the limit.
    static func allows(received: Int64, limit: Int64) -> Bool {
        received <= limit
    }
}

struct ResponseTooLargeError: Error, LocalizedError {
    let limit: Int64
    var errorDescription: String? { "Response exceeds the \(limit)-byte limit" }
}

/// Per-task delegate for `URLSession.data(for:delegate:)` that cancels the
/// transfer as soon as the declared or received size passes the limit.
final class DataSizeCapDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int64
    private let lock = NSLock()
    private var received: Int64 = 0

    init(limit: Int64) { self.limit = limit }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler(ResponseSizeLimit.allows(declared: response.expectedContentLength, limit: limit) ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        received += Int64(data.count)
        let ok = ResponseSizeLimit.allows(received: received, limit: limit)
        lock.unlock()
        if !ok { dataTask.cancel() }
    }
}

/// Per-task delegate for `URLSession.download(for:delegate:)`.
final class DownloadSizeCapDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let limit: Int64
    init(limit: Int64) { self.limit = limit }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if !ResponseSizeLimit.allows(received: totalBytesWritten, limit: limit)
            || !ResponseSizeLimit.allows(declared: totalBytesExpectedToWrite, limit: limit) {
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
