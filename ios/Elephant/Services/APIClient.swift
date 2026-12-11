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

    /// Send a take to the server, which transcribes it too. The response is the capture and its
    /// notes. A capture the phone already made passes its own id and time, so the server files
    /// it under the same id, and sending it twice is harmless: the second time answers 200.
    func upload(audio file: URL, id: Capture.ID? = nil, createdAt: Date? = nil) async throws -> Capture {
        let boundary = "elephant-\(UUID().uuidString)"
        var request = URLRequest(url: baseURL.appending(path: "api/captures"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var fields: [(String, String)] = []
        if let id { fields.append(("id", id)) }
        if let createdAt { fields.append(("createdAt", createdAt.ISO8601Format())) }
        request.httpBody = Self.multipart(audio: try Data(contentsOf: file), filename: file.lastPathComponent,
                                          boundary: boundary, fields: fields)
        let data = try await send(request, expecting: [201, 200])
        return try Self.decoder.decode(Capture.self, from: data)
    }

    /// Bring the server's copy up to date with the phone's: status, name, and the key if the
    /// person set it.
    @discardableResult
    func sync(_ capture: Capture) async throws -> Capture {
        var request = URLRequest(url: baseURL.appending(path: "api/captures/\(capture.id)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.syncBody(capture)
        return try Self.decoder.decode(Capture.self, from: await send(request, expecting: 200))
    }

    /// `{"status": "kept", "name": null}`, plus `"key"` only when the person set it: sending the
    /// detected key would mark it as theirs.
    static func syncBody(_ capture: Capture) throws -> Data {
        var body: [String: Any] = ["status": capture.status.rawValue, "name": capture.name ?? NSNull()]
        if capture.keyCorrected == true, let key = capture.key { body["key"] = key }
        return try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
    }

    /// Delete everything the server holds for the signed-in person. Repeating it is harmless.
    func deleteAccount() async throws {
        var request = URLRequest(url: baseURL.appending(path: "api/me"))
        request.httpMethod = "DELETE"
        _ = try await send(request, expecting: 204)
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
        try await send(original, expecting: [expected])
    }

    private func send(_ original: URLRequest, expecting expected: Set<Int>) async throws -> Data {
        var request = original
        if let token = try await idToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } else {
            request.setValue(ownerID, forHTTPHeaderField: "X-Owner-Id")
        }
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, expected.contains(status) else {
            throw APIError(message: Self.detail(in: data))
        }
        return data
    }

    /// The form `POST /api/captures` expects: any plain fields, then the file in the field `audio`.
    static func multipart(audio: Data, filename: String, boundary: String,
                          fields: [(String, String)] = []) -> Data {
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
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
