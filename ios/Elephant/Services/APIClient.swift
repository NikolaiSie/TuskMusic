import Foundation

/// The one place the app talks to the server. Views never build a URLRequest themselves.
struct APIClient {
    var baseURL: URL = APIConfig.baseURL
    var session: URLSession = .shared
    /// Who is asking when Firebase isn't set up, as on a laptop.
    var ownerID: String = "dev"
    /// The signed-in person's Firebase ID token, or nil if there isn't one.
    var idToken: () async throws -> String? = { try await Login.idToken() }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: text) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
        }
        return decoder
    }()

    /// The Files tab: captures with this status, newest first.
    func files(status: Capture.Status = .inbox) async throws -> [Capture] {
        var url = baseURL.appending(path: "api/captures")
        url.append(queryItems: [URLQueryItem(name: "status", value: status.rawValue)])
        let data = try await send(URLRequest(url: url), expecting: 200)
        return try Self.decoder.decode([Capture].self, from: data)
    }

    /// Keep it, trash it, or bring it back. The server returns the capture as it now stands.
    @discardableResult
    func move(_ capture: Capture, to status: Capture.Status) async throws -> Capture {
        var request = URLRequest(url: baseURL.appending(path: "api/captures/\(capture.id)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["status": status.rawValue])
        return try Self.decoder.decode(Capture.self, from: await send(request, expecting: 200))
    }

    /// Name a capture, or pass nil (or a blank name) to clear it. The server trims it and
    /// returns the capture as it now stands.
    @discardableResult
    func rename(_ capture: Capture, to name: String?) async throws -> Capture {
        var request = URLRequest(url: baseURL.appending(path: "api/captures/\(capture.id)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.renameBody(name)
        return try Self.decoder.decode(Capture.self, from: await send(request, expecting: 200))
    }

    /// `{"name": "Chorus"}`, or `{"name": null}` to clear it. The key is always sent, because a
    /// missing name tells the server to leave the name alone.
    static func renameBody(_ name: String?) throws -> Data {
        // A dictionary of optionals encodes nil as null, where a synthesized struct would drop it.
        try JSONEncoder().encode(["name": name])
    }

    /// Replace the detected key with the one the person says it is. The server refuses a
    /// key that isn't on the circle, and returns the capture as it now stands.
    @discardableResult
    func correctKey(_ capture: Capture, to key: MusicalKey) async throws -> Capture {
        var request = URLRequest(url: baseURL.appending(path: "api/captures/\(capture.id)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.keyBody(key)
        return try Self.decoder.decode(Capture.self, from: await send(request, expecting: 200))
    }

    /// `{"key": "F♯ major"}`, spelled as the circle spells it, which is the only spelling the
    /// server takes.
    static func keyBody(_ key: MusicalKey) throws -> Data {
        try JSONEncoder().encode(["key": key.name])
    }

    /// Send a take to the server, which transcribes it. The response is the capture and its notes.
    func upload(audio file: URL) async throws -> Capture {
        let boundary = "elephant-\(UUID().uuidString)"
        var request = URLRequest(url: baseURL.appending(path: "api/captures"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.multipart(audio: try Data(contentsOf: file), filename: file.lastPathComponent,
                                          boundary: boundary)
        return try Self.decoder.decode(Capture.self, from: await send(request, expecting: 201))
    }

    /// Report something a person did, for the analytics page.
    func record(_ event: AnalyticsEvent) async throws {
        var request = URLRequest(url: baseURL.appending(path: "api/events"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(event)
        _ = try await send(request, expecting: 204)
    }

    /// Say who is asking, send it, and turn anything but the expected status into an error.
    private func send(_ original: URLRequest, expecting expected: Int) async throws -> Data {
        var request = original
        if let token = try await idToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } else {
            request.setValue(ownerID, forHTTPHeaderField: "X-Owner-Id")
        }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == expected else {
            throw APIError(message: Self.detail(in: data))
        }
        return data
    }

    /// The one-file form `POST /api/captures` expects, with the file in the field `audio`.
    static func multipart(audio: Data, filename: String, boundary: String) -> Data {
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"audio\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: audio/mp4\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    /// FastAPI puts its reason in `detail`. Validation errors make that a list, so fall back.
    private static func detail(in data: Data) -> String {
        struct Reason: Decodable { let detail: String }
        return (try? JSONDecoder().decode(Reason.self, from: data))?.detail
            ?? "The server couldn't do that."
    }
}

struct APIError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}
