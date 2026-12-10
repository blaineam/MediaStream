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

    @Test("data delegate cancels the response when the declared length is over the cap")
    func delegateCancelsOversizedResponse() {
        let delegate = DataSizeCapDelegate(limit: 100)
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "https://example.invalid/")!)
        var decisions: [URLSession.ResponseDisposition] = []
        let big = URLResponse(url: URL(string: "https://example.invalid/")!, mimeType: nil, expectedContentLength: 101, textEncodingName: nil)
        let ok = URLResponse(url: URL(string: "https://example.invalid/")!, mimeType: nil, expectedContentLength: 100, textEncodingName: nil)
        delegate.urlSession(session, dataTask: task, didReceive: big) { decisions.append($0) }
        delegate.urlSession(session, dataTask: task, didReceive: ok) { decisions.append($0) }
        #expect(decisions == [.cancel, .allow])
        session.invalidateAndCancel()
    }
}
