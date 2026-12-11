import Foundation
import Testing
@testable import Elephant

struct APIConfigTests {
    @Test func usesTheDeployedServerByDefault() {
        #expect(APIConfig.baseURL(environment: [:]) == APIConfig.deployed)
        #expect(APIConfig.deployed.scheme == "https")
    }

    @Test func anEmptyOverrideStillUsesTheDeployedServer() {
        #expect(APIConfig.baseURL(environment: ["ELEPHANT_API_URL": ""]) == APIConfig.deployed)
    }

    @Test func theSchemeCanPointAtALaptop() {
        let url = APIConfig.baseURL(environment: ["ELEPHANT_API_URL": "http://192.168.1.20:8000"])
        #expect(url == URL(string: "http://192.168.1.20:8000"))
    }

    @Test func aLocalServerFileReplacesTheDeployedServer() {
        let laptop = URL(string: "http://192.168.1.20:8000")
        #expect(APIConfig.baseURL(environment: [:], localServer: laptop) == laptop)
    }

    @Test func theSchemeWinsOverTheLocalServerFile() {
        let url = APIConfig.baseURL(
            environment: ["ELEPHANT_API_URL": "http://10.0.0.5:8000"],
            localServer: URL(string: "http://192.168.1.20:8000"))
        #expect(url == URL(string: "http://10.0.0.5:8000"))
    }

    @Test func theLocalServerFileIsReadFromItsURLKey() throws {
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["URL": "http://192.168.1.20:8000"], format: .xml, options: 0)
        #expect(APIConfig.localServer(plist: plist) == URL(string: "http://192.168.1.20:8000"))
    }

    @Test func aBrokenOrEmptyLocalServerFileIsIgnored() throws {
        let empty = try PropertyListSerialization.data(
            fromPropertyList: ["URL": ""], format: .xml, options: 0)
        #expect(APIConfig.localServer(plist: empty) == nil)
        #expect(APIConfig.localServer(plist: Data("not a plist".utf8)) == nil)
    }

    @Test func thePolicyPagesAreAlwaysOnTheDeployedServer() {
        #expect(APIConfig.privacyPolicy.absoluteString == APIConfig.deployed.absoluteString + "/privacy")
        #expect(APIConfig.support.absoluteString == APIConfig.deployed.absoluteString + "/support")
    }
}
