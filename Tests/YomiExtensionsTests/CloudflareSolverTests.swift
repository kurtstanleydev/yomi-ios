import XCTest
@testable import YomiExtensions
import Foundation

final class CloudflareSolverTests: XCTestCase {

    private func makeCookie(name: String, domain: String, value: String = "test-value") -> HTTPCookie {
        let properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: "/",
            .secure: "TRUE",
            .expires: Date().addingTimeInterval(3600)
        ]
        return HTTPCookie(properties: properties)!
    }

    func testClearanceCookieRequiresCfClearanceName() {
        let clearance = makeCookie(name: "cf_clearance", domain: ".mangakakalove.com")
        XCTAssertTrue(CloudflareSolver.isClearanceCookie(clearance, forHost: "www.mangakakalove.com"))
    }

    func testBotManagementCookieIsNotTreatedAsClearance() {
        let botManagement = makeCookie(name: "__cf_bm", domain: ".mangakakalove.com")
        XCTAssertFalse(CloudflareSolver.isClearanceCookie(botManagement, forHost: "www.mangakakalove.com"))
    }

    func testClearanceCookieForAnotherHostIsRejected() {
        let otherHost = makeCookie(name: "cf_clearance", domain: ".example.com")
        XCTAssertFalse(CloudflareSolver.isClearanceCookie(otherHost, forHost: "www.mangakakalove.com"))
    }

    func testClearanceCookieAcceptsParentDomain() {
        let clearance = makeCookie(name: "cf_clearance", domain: "mangakakalove.com")
        XCTAssertTrue(CloudflareSolver.isClearanceCookie(clearance, forHost: "www.mangakakalove.com"))
    }

    func testExpiredClearanceCookieIsRejected() {
        let properties: [HTTPCookiePropertyKey: Any] = [
            .name: "cf_clearance",
            .value: "expired-value",
            .domain: ".mangakakalove.com",
            .path: "/",
            .secure: "TRUE",
            .expires: Date().addingTimeInterval(-60)
        ]
        let expiredCookie = HTTPCookie(properties: properties)!
        XCTAssertFalse(CloudflareSolver.isClearanceCookie(expiredCookie, forHost: "www.mangakakalove.com"))
    }

    func testChallengeURLPreservesWebpagePath() throws {
        let url = try XCTUnwrap(URL(string: "https://www.mangakakalove.com/manga-list/hot-manga?page=1"))
        let challenge = CloudflareHostPolicy.challengeURL(from: url)
        XCTAssertEqual(challenge.absoluteString, "https://www.mangakakalove.com/manga-list/hot-manga?page=1")
    }

    func testChallengeURLCanonicalizesDeadDomainWhilePreservingWebpagePath() throws {
        let url = try XCTUnwrap(URL(string: "https://mangakakalot.com/manga-list/hot-manga?page=1"))
        let challenge = CloudflareHostPolicy.challengeURL(from: url)
        XCTAssertEqual(challenge.absoluteString, "https://www.mangakakalove.com/manga-list/hot-manga?page=1")
    }

    func testChallengeURLStripsPathForBinaryAssets() throws {
        let url = try XCTUnwrap(URL(string: "https://www.mangakakalove.com/images/cover.jpg?v=2"))
        let challenge = CloudflareHostPolicy.challengeURL(from: url)
        XCTAssertEqual(challenge.absoluteString, "https://www.mangakakalove.com/")
    }

    func testOriginURLCanonicalizesDeadMangaKakalotDomain() throws {
        let url = try XCTUnwrap(URL(string: "https://mangakakalot.com/manga-list/hot-manga?page=1"))
        let origin = try XCTUnwrap(CloudflareSolver.originURL(from: url))
        XCTAssertEqual(origin.absoluteString, "https://www.mangakakalove.com/")
    }

    func testOriginURLDropsPathAndQuery() throws {
        let url = try XCTUnwrap(URL(string: "https://www.mangakakalove.com/manga/some-title/chapter/1"))
        let origin = try XCTUnwrap(CloudflareSolver.originURL(from: url))
        XCTAssertEqual(origin.absoluteString, "https://www.mangakakalove.com/")
    }

    @MainActor
    func testVerifiedHostLookupIsNonisolatedAndThreadSafe() throws {
        let solver = CloudflareSolver.shared
        solver.clearVerifiedHosts()
        let url = try XCTUnwrap(URL(string: "https://manhwaclan.com/manga/test"))
        XCTAssertFalse(CloudflareSolver.shouldUseWebViewFetch(for: url))

        solver.markHostVerified("manhwaclan.com")
        XCTAssertTrue(CloudflareSolver.shouldUseWebViewFetch(for: url))
        XCTAssertTrue(solver.isHostVerified("www.manhwaclan.com"))

        solver.clearVerifiedHosts()
        XCTAssertFalse(CloudflareSolver.shouldUseWebViewFetch(for: url))
    }
}
