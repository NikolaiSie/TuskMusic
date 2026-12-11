import Foundation
import Testing
@testable import Elephant

/// A pretend server: answers each request by method and path, and remembers every request.
final class RouteStub: URLProtocol {
    nonisolated(unsafe) static var routes: [String: (Int, Data)] = [:]
    nonisolated(unsafe) static var offline = false
    nonisolated(unsafe) static var requests: [URLRequest] = []

    static func reset() {
        routes = [:]
        offline = false
        requests = []
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.append(request)
        if Self.offline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
        let (status, body) = Self.routes[key] ?? (404, Data(#"{"detail": "No such capture."}"#.utf8))
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite(.serialized)
struct BackupTests {
    init() { RouteStub.reset() }

    /// A client that talks to RouteStub.
    func stubClient() throws -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RouteStub.self]
        return APIClient(baseURL: try #require(URL(string: "http://test")),
                         session: URLSession(configuration: config), idToken: { nil })
    }

    private func backup(_ store: CaptureStore) throws -> Backup {
        Backup(store: store, client: try stubClient())
    }

    private func serverHasNothing() {
        RouteStub.routes["GET /api/captures"] = (200, Data("[]".utf8))
    }

    func requests(_ method: String) -> [URLRequest] {
        RouteStub.requests.filter { $0.httpMethod == method }
    }

    @Test func withNoNetworkEverythingWaits() async throws {
        let store = CaptureStore(folder: CaptureStoreTests.folder())
        let capture = try await CaptureStoreTests.add(to: store)
        RouteStub.offline = true
        #expect(try await backup(store).run() == false)
        #expect(store.unsent == [capture.id])
        #expect(store.capture(id: capture.id) != nil)
    }

    @Test func aNewCaptureGoesUpUnderItsOwnId() async throws {
        let store = CaptureStore(folder: CaptureStoreTests.folder())
        let capture = try await CaptureStoreTests.add(to: store)
        RouteStub.routes["POST /api/captures"] = (201, WireFormatTests.capture)
        serverHasNothing()
        #expect(try await backup(store).run())
        #expect(store.unsent.isEmpty)
        let body = String(bytes: requests("POST").first?.bodyData ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("name=\"id\"\r\n\r\n\(capture.id)\r\n"))
        #expect(requests("PATCH").isEmpty) // nothing changed since it was made
    }

    @Test func whatWasDoneOfflineFollowsTheUpload() async throws {
        let store = CaptureStore(folder: CaptureStoreTests.folder())
        let capture = try await CaptureStoreTests.add(to: store)
        store.move(capture.id, to: .kept)
        RouteStub.routes["POST /api/captures"] = (201, WireFormatTests.capture)
        RouteStub.routes["PATCH /api/captures/\(capture.id)"] = (200, WireFormatTests.capture)
        serverHasNothing()
        #expect(try await backup(store).run())
        let patch = try #require(requests("PATCH").first?.bodyData)
        #expect(try JSONDecoder().decode([String: String?].self, from: patch)["status"] == "kept")
        #expect(store.changed.isEmpty)
    }

    @Test func aFailedChangeIsTriedAgainNextTime() async throws {
        let store = CaptureStore(folder: CaptureStoreTests.folder())
        let capture = try await CaptureStoreTests.add(to: store)
        store.markSent(capture.id)
        store.rename(capture.id, to: "Bridge")
        RouteStub.routes["PATCH /api/captures/\(capture.id)"] = (500, Data())
        #expect(try await backup(store).run() == false)
        #expect(store.changed == [capture.id])
    }

    @Test func capturesFromAnotherPhoneComeBack() async throws {
        let store = CaptureStore(folder: CaptureStoreTests.folder())
        let one = String(bytes: WireFormatTests.capture, encoding: .utf8) ?? ""
        RouteStub.routes["GET /api/captures"] = (200, Data("[\(one)]".utf8))
        #expect(try await backup(store).run())
        #expect(store.captures.map(\.id) == ["7d1c0e4a-0000-4000-8000-000000000001"])
        #expect(store.unsent.isEmpty)
    }
}
