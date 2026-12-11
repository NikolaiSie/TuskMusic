import Foundation

/// Where the server is: the deployed one on Cloud Run, unless a debug build says otherwise.
/// Two ways to point a phone at your laptop, e.g. http://192.168.1.20:8000:
/// - ELEPHANT_API_URL in the scheme (Edit Scheme > Run > Environment), for one run from Xcode.
/// - Services/LocalServer.plist with that address under `URL`, gitignored, so the app keeps
///   using your laptop however it is opened. The README has the one command that writes it.
/// A release build ignores the file and always talks to the deployed server.
enum APIConfig {
    /// Cloud Run's URL for the service, from
    /// `gcloud run services describe tusk-api --project tusk-music --region us-east4 --format='value(status.url)'`.
    static let deployed: URL = {
        guard let url = URL(string: "https://tusk-api-mgk7ptee4a-uk.a.run.app") else {
            preconditionFailure("The deployed server's URL is malformed")
        }
        return url
    }()

    /// The public privacy policy and support pages, always on the deployed server: they are what
    /// App Store Connect links to, whichever server a debug build talks to.
    static let privacyPolicy = deployed.appending(path: "privacy")
    static let support = deployed.appending(path: "support")

    static var baseURL: URL {
        baseURL(environment: ProcessInfo.processInfo.environment, localServer: localServer)
    }

    static func baseURL(environment: [String: String], localServer: URL? = nil) -> URL {
        if let value = environment["ELEPHANT_API_URL"], !value.isEmpty, let url = URL(string: value) {
            return url
        }
        return localServer ?? deployed
    }

    /// The laptop named in LocalServer.plist, in a debug build that has one.
    static var localServer: URL? {
        #if DEBUG
        guard let file = Bundle.main.url(forResource: "LocalServer", withExtension: "plist") else {
            return nil
        }
        return localServer(plist: (try? Data(contentsOf: file)) ?? Data())
        #else
        return nil
        #endif
    }

    static func localServer(plist: Data) -> URL? {
        let contents = try? PropertyListSerialization.propertyList(from: plist, format: nil)
        guard let value = (contents as? [String: Any])?["URL"] as? String, !value.isEmpty else {
            return nil
        }
        return URL(string: value)
    }
}
