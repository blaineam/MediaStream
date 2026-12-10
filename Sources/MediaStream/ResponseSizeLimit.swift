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

/// Capped in-memory fetch. Per-task delegates passed to the async `data(for:delegate:)` are
/// not consulted for response/data callbacks (verified), so this uses a session-level
/// delegate that cancels as soon as the declared or received size passes the cap. It also
/// performs the host app's server-trust evaluation, like `trustEvaluatingSession`.
final class CappedData: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int64
    private let lock = NSLock()
    private var buffer = Data()
    private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
    private var tooLarge = false
    private var task: URLSessionDataTask?
    private var cancelled = false

    private init(limit: Int64) { self.limit = limit }

    static func run(_ request: URLRequest, limit: Int64) async throws -> (Data, URLResponse) {
        let d = CappedData(limit: limit)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let config = URLSessionConfiguration.default
                config.requestCachePolicy = .reloadIgnoringLocalCacheData
                let session = URLSession(configuration: config, delegate: d, delegateQueue: nil)
                d.lock.lock()
                d.continuation = cont
                let task = session.dataTask(with: request)
                d.task = task
                let already = d.cancelled
                d.lock.unlock()
                if already { task.cancel() }
                task.resume()
            }
        } onCancel: {
            d.lock.lock(); d.cancelled = true; let t = d.task; d.lock.unlock()
            t?.cancel()
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              MediaStreamConfiguration.evaluateServerTrust(trust, host: challenge.protectionSpace.host) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if ResponseSizeLimit.allows(declared: response.expectedContentLength, limit: limit) {
            completionHandler(.allow)
        } else {
            lock.lock(); tooLarge = true; lock.unlock()
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        buffer.append(data)
        let ok = ResponseSizeLimit.allows(received: Int64(buffer.count), limit: limit)
        if !ok { tooLarge = true; buffer = Data() }
        lock.unlock()
        if !ok { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cont = continuation; continuation = nil
        let data = buffer; let big = tooLarge
        lock.unlock()
        session.finishTasksAndInvalidate()
        guard let cont else { return }
        if big {
            cont.resume(throwing: ResponseTooLargeError(limit: limit))
        } else if let error {
            cont.resume(throwing: error)
        } else if let response = task.response {
            cont.resume(returning: (data, response))
        } else {
            cont.resume(throwing: URLError(.badServerResponse))
        }
    }
}

/// Capped file download. The async `download(for:delegate:)` never delivers
/// `didWriteData` to a per-task delegate (verified against a streaming server: the whole
/// body landed), so this uses a classic download task on a session-level delegate that can
/// cancel as soon as the declared or written size passes the cap.
final class CappedDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let limit: Int64
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var moved: URL?
    private var tooLarge = false
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    private init(limit: Int64) { self.limit = limit }

    static func run(_ request: URLRequest, configuration: URLSessionConfiguration, limit: Int64) async throws -> (URL, URLResponse) {
        let d = CappedDownload(limit: limit)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                d.lock.lock()
                d.continuation = cont
                let session = URLSession(configuration: configuration, delegate: d, delegateQueue: nil)
                d.session = session
                let task = session.downloadTask(with: request)
                d.task = task
                let already = d.cancelled
                d.lock.unlock()
                if already { task.cancel() }
                task.resume()
            }
        } onCancel: {
            d.lock.lock(); d.cancelled = true; let t = d.task; d.lock.unlock()
            t?.cancel()
        }
    }

    private func flagIfTooLarge(_ written: Int64, _ expected: Int64, _ task: URLSessionTask) {
        if !ResponseSizeLimit.allows(received: written, limit: limit) || !ResponseSizeLimit.allows(declared: expected, limit: limit) {
            lock.lock(); tooLarge = true; lock.unlock()
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        flagIfTooLarge(totalBytesWritten, totalBytesExpectedToWrite, downloadTask)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The system deletes `location` when this returns; keep a copy by moving it.
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("mediastream-dl-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            lock.lock(); moved = dest; lock.unlock()
        } catch {
            // surfaced via didCompleteWithError path as a missing file
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cont = continuation; continuation = nil
        let file = moved; let big = tooLarge; let wasCancelled = cancelled
        lock.unlock()
        session.finishTasksAndInvalidate()
        guard let cont else { return }
        if big {
            if let file { try? FileManager.default.removeItem(at: file) }
            cont.resume(throwing: ResponseTooLargeError(limit: limit))
        } else if let error {
            if let file { try? FileManager.default.removeItem(at: file) }
            cont.resume(throwing: error)
        } else if wasCancelled {
            if let file { try? FileManager.default.removeItem(at: file) }
            cont.resume(throwing: URLError(.cancelled))
        } else if let file, let response = task.response {
            cont.resume(returning: (file, response))
        } else {
            cont.resume(throwing: URLError(.cannotCreateFile))
        }
    }
}
