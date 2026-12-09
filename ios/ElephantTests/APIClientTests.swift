import Foundation
import Testing
@testable import Elephant

/// Answers every request with a canned response and remembers the request, so these tests need
/// no server.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var lastRequest: URLRequest?

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lastRequest = request
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: Self.status, httpVersion: nil,
                                             headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized)
struct APIClientTests {
    private func client(token: String? = nil) throws -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return APIClient(baseURL: try #require(URL(string: "http://test")),
                         session: URLSession(configuration: config),
                         idToken: { token })
    }

    private func stub(_ status: Int, _ body: Data = Data()) {
        StubProtocol.status = status
        StubProtocol.body = body
        StubProtocol.lastRequest = nil
    }

    private func take() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        try Data("hum".utf8).write(to: file)
        return file
    }

    private func capture() throws -> Capture {
        try APIClient.decoder.decode(Capture.self, from: WireFormatTests.capture)
    }

    @Test func theFormCarriesTheFileInTheAudioField() {
        let body = APIClient.multipart(audio: Data("hum".utf8), filename: "take.m4a", boundary: "B")
        let text = String(bytes: body, encoding: .utf8)
        #expect(text == """
        --B\r
        Content-Disposition: form-data; name="audio"; filename="take.m4a"\r
        Content-Type: audio/mp4\r
        \r
        hum\r
        --B--\r

        """)
    }

    @Test func aSuccessfulUploadReturnsTheCapture() async throws {
        stub(201, WireFormatTests.capture)
        let capture = try await client().upload(audio: take())
        #expect(capture.notes.first?.midi == 62)
        #expect(StubProtocol.lastRequest?.httpMethod == "POST")
    }

    @Test func aRefusedUploadSaysWhy() async throws {
        stub(413, Data(#"{"detail": "The recording is too long."}"#.utf8))
        await #expect(throws: APIError(message: "The recording is too long.")) {
            _ = try await client().upload(audio: take())
        }
    }

    @Test func aRefusalWithNoReasonStillSaysSomething() async throws {
        stub(500, Data("oops".utf8))
        await #expect(throws: APIError(message: "The server couldn't do that.")) {
            _ = try await client().upload(audio: take())
        }
    }

    @Test func filesAsksForTheStatusItIsShowing() async throws {
        stub(200, Data("[]".utf8))
        _ = try await client().files(status: .kept)
        #expect(StubProtocol.lastRequest?.url?.query == "status=kept")
    }

    @Test func keepingPatchesTheCapture() async throws {
        stub(200, WireFormatTests.capture)
        let capture = try capture()
        try await client().move(capture, to: .kept)
        #expect(StubProtocol.lastRequest?.httpMethod == "PATCH")
        #expect(StubProtocol.lastRequest?.url?.path == "/api/captures/\(capture.id)")
    }

    @Test func renamingPatchesTheCapture() async throws {
        stub(200, WireFormatTests.capture)
        let capture = try capture()
        try await client().rename(capture, to: "Hook")
        #expect(StubProtocol.lastRequest?.httpMethod == "PATCH")
        #expect(StubProtocol.lastRequest?.url?.path == "/api/captures/\(capture.id)")
    }

    @Test func correctingTheKeyPatchesTheCapture() async throws {
        stub(200, WireFormatTests.capture)
        let capture = try capture()
        try await client().correctKey(capture, to: try #require(MusicalKey("B♭ major")))
        #expect(StubProtocol.lastRequest?.httpMethod == "PATCH")
        #expect(StubProtocol.lastRequest?.url?.path == "/api/captures/\(capture.id)")
    }

    @Test func aCorrectedKeyIsSentInTheCirclesSpelling() throws {
        // Typed as "F#", sent as "F♯": the server refuses any other spelling.
        let body = try APIClient.keyBody(try #require(MusicalKey("F# major")))
        let sent = try JSONDecoder().decode([String: String].self, from: body)
        #expect(sent == ["key": "F♯ major"])
    }

    @Test func aSignedInRequestSendsItsToken() async throws {
        stub(200, Data("[]".utf8))
        _ = try await client(token: "abc").files()
        #expect(StubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(StubProtocol.lastRequest?.value(forHTTPHeaderField: "X-Owner-Id") == nil)
    }

    @Test func withNoLoginTheHeaderSaysWhoItIs() async throws {
        stub(200, Data("[]".utf8))
        _ = try await client().files()
        #expect(StubProtocol.lastRequest?.value(forHTTPHeaderField: "X-Owner-Id") == "dev")
        #expect(StubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func eventsExpectNoContent() async throws {
        stub(204)
        try await client().record(.appOpened)
        #expect(StubProtocol.lastRequest?.url?.path == "/api/events")
    }

    @Test func failuresOnlySayTheirKind() {
        #expect(AnalyticsEvent.captureFailed(URLError(.timedOut)).properties["reason"] == .text("network"))
        let refused = APIError(message: "Something a person might have typed")
        #expect(AnalyticsEvent.captureFailed(refused).properties["reason"] == .text("server"))
    }

    @Test func eventsEncodeAsTheServerExpects() throws {
        let data = try JSONEncoder().encode(AnalyticsEvent.captureUploaded(seconds: 6.4, snaps: 4))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let properties = try #require(object["properties"] as? [String: Double])
        #expect(object["name"] as? String == "capture_uploaded")
        #expect(properties == ["seconds": 6, "snaps": 4])
    }
}
