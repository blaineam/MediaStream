import Testing
import Foundation
@testable import MediaStream

@Suite("ResponseSizeLimit")
struct ResponseSizeLimitTests {
    @Test("declared length over the cap is refused, unknown (-1) and equal are allowed")
    func declared() {
        #expect(ResponseSizeLimit.allows(declared: 10, limit: 10))
        #expect(ResponseSizeLimit.allows(declared: -1, limit: 10))
        #expect(!ResponseSizeLimit.allows(declared: 11, limit: 10))
    }

    @Test("received bytes over the cap are refused")
    func received() {
        #expect(ResponseSizeLimit.allows(received: 10, limit: 10))
        #expect(!ResponseSizeLimit.allows(received: 11, limit: 10))
    }

    @Test("defaults are bounded")
    func defaults() {
        #expect(ResponseSizeLimit.maxAnimatedImageBytes > 0)
        #expect(ResponseSizeLimit.maxDownloadBytes > ResponseSizeLimit.maxAnimatedImageBytes)
    }

    @Test("a streaming server over the cap is cut off mid-download (no full body on disk)")
    func cappedDownloadStopsEarly() async throws {
        let server = try LocalStreamServer(bytes: 50 * 1024 * 1024)
        defer { server.stop() }
        var request = URLRequest(url: server.url)
        request.timeoutInterval = 20
        do {
            _ = try await CappedDownload.run(request, configuration: .ephemeral, limit: 1_000_000)
            Issue.record("expected ResponseTooLargeError")
        } catch is ResponseTooLargeError {
        }
    }

    @Test("a download cancelled before it starts never completes")
    func cancelBeforeStart() async throws {
        let server = try LocalStreamServer(bytes: 50 * 1024 * 1024)
        defer { server.stop() }
        let t = Task { () -> Bool in
            do {
                _ = try await CappedDownload.run(URLRequest(url: server.url), configuration: .ephemeral, limit: 1 << 40)
                return false
            } catch {
                return true
            }
        }
        t.cancel()
        #expect(await t.value)
    }

    @Test("a download under the cap completes")
    func cappedDownloadSucceedsUnderCap() async throws {
        let server = try LocalStreamServer(bytes: 100_000)
        defer { server.stop() }
        let (url, _) = try await CappedDownload.run(URLRequest(url: server.url), configuration: .ephemeral, limit: 1_000_000)
        defer { try? FileManager.default.removeItem(at: url) }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        #expect(size == 100_000)
    }

    @Test("an oversized animated-image body is cut off")
    func cappedDataStopsOversizedBody() async throws {
        let server = try LocalStreamServer(bytes: 50 * 1024 * 1024)
        defer { server.stop() }
        do {
            _ = try await CappedData.run(URLRequest(url: server.url), limit: 1_000_000)
            Issue.record("expected ResponseTooLargeError")
        } catch is ResponseTooLargeError {
        }
    }

    @Test("a body under the cap is returned in full")
    func cappedDataSucceedsUnderCap() async throws {
        let server = try LocalStreamServer(bytes: 100_000)
        defer { server.stop() }
        let (data, _) = try await CappedData.run(URLRequest(url: server.url), limit: 1_000_000)
        #expect(data.count == 100_000)
    }
}

/// Minimal loopback HTTP server that streams `bytes` zero bytes with a Content-Length.
final class LocalStreamServer: @unchecked Sendable {
    private var fd: Int32 = -1
    private(set) var url = URL(string: "http://127.0.0.1/")!
    private let bytes: Int
    private var running = true

    init(bytes: Int) throws {
        self.bytes = bytes
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 8) == 0 else { throw URLError(.cannotConnectToHost) }
        var out = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &out) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        url = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: out.sin_port))/f")!
        let listener = fd
        let total = bytes
        DispatchQueue.global().async { [weak self] in
            while self?.running ?? false {
                let c = accept(listener, nil, nil)
                if c < 0 { return }
                var one: Int32 = 1
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                DispatchQueue.global().async {
                    var buf = [UInt8](repeating: 0, count: 4096)
                    _ = read(c, &buf, buf.count)
                    let head = "HTTP/1.1 200 OK\r\nContent-Length: \(total)\r\nConnection: close\r\n\r\n"
                    _ = head.withCString { write(c, $0, strlen($0)) }
                    let chunk = [UInt8](repeating: 0, count: 65536)
                    var sent = 0
                    while sent < total {
                        let n = write(c, chunk, min(chunk.count, total - sent))
                        if n <= 0 { break }
                        sent += n
                    }
                    close(c)
                }
            }
        }
    }

    func stop() { running = false; close(fd) }
}
