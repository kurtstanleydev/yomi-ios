import XCTest
@testable import YomiExtensions
import Foundation

final class CloudflareTransportTests: XCTestCase {

    func testHostPolicyMatchesSubdomainsAndParentDomains() {
        XCTAssertTrue(CloudflareHostPolicy.matches(host: "www.mangakakalove.com", domain: "mangakakalove.com"))
        XCTAssertTrue(CloudflareHostPolicy.matches(host: "mangakakalove.com", domain: "www.mangakakalove.com"))
        XCTAssertTrue(CloudflareHostPolicy.matches(host: "m.mangakakalove.com", domain: "mangakakalove.com"))
        XCTAssertFalse(CloudflareHostPolicy.matches(host: "notmangakakalove.com", domain: "mangakakalove.com"))
        XCTAssertFalse(CloudflareHostPolicy.matches(host: "example.com", domain: "mangakakalove.com"))
    }

    func testHostPolicyCanonicalizesDeadMangaKakalotHost() {
        XCTAssertEqual(CloudflareHostPolicy.canonicalHost("mangakakalot.com"), "www.mangakakalove.com")
        XCTAssertEqual(CloudflareHostPolicy.canonicalHost("WWW.MANGAKAKALOT.COM"), "www.mangakakalove.com")
        XCTAssertEqual(CloudflareHostPolicy.canonicalHost("mangakakalot.tv"), "www.mangakakalove.com")
        XCTAssertEqual(CloudflareHostPolicy.canonicalHost("mangakakalot.org"), "www.mangakakalove.com")
        XCTAssertEqual(CloudflareHostPolicy.canonicalHost("www.mangakakalot.gg"), "www.mangakakalove.com")
        XCTAssertEqual(CloudflareHostPolicy.canonicalHost("www.mangagoku.com"), "www.mangakakalove.com")
        XCTAssertEqual(CloudflareHostPolicy.canonicalHost("asuracomic.net"), "asurascans.com")
    }

    func testCfMitigatedHeaderIsAChallengeEvenWithEmptyBody() {
        let detected = CloudflareResponseDetector.isChallenge(
            statusCode: 403,
            headers: ["server": "cloudflare", "cf-mitigated": "challenge"],
            body: ""
        )
        XCTAssertTrue(detected)
    }

    func testNormalOriginResponseIsNotAChallenge() {
        let detected = CloudflareResponseDetector.isChallenge(
            statusCode: 200,
            headers: ["server": "cloudflare", "content-type": "text/html"],
            body: "<html><body>Manga chapter page</body></html>"
        )
        XCTAssertFalse(detected)
    }

    func testPassiveCloudflareJSDOn200OKIsNotAChallenge() {
        // Real-world fixture from Asura Scans, Flame Comics, and WeebCentral 200 OK pages:
        // Cloudflare injects passive JSD telemetry into normal pages.
        let body = """
        <html><head><title>Asura Scans - Read Manga, Manhwa &amp; Manhua Online</title></head>
        <body><script>var u='/cdn-cgi/challenge-platform/scripts/jsd/main.js?ray=a66dcdf66d6afd3f';</script></body></html>
        """
        let detected = CloudflareResponseDetector.isChallenge(
            statusCode: 200,
            headers: ["server": "cloudflare", "content-type": "text/html; charset=utf-8"],
            body: body
        )
        XCTAssertFalse(detected)
    }

    func testActiveCloudflareOrchestrateChallengeIsDetected() {
        // Real-world fixture from ManhwaClan 403 managed challenge page
        let body = """
        <html><head><title>Just a moment...</title></head>
        <body><script>window._cf_chl_opt = {cFPWv: 'b'}; a.src = '/cdn-cgi/challenge-platform/h/b/orchestrate/chl_page/v1?ray=abc';</script></body></html>
        """
        let detected = CloudflareResponseDetector.isChallenge(
            statusCode: 403,
            headers: ["server": "cloudflare", "cf-mitigated": "challenge"],
            body: body
        )
        XCTAssertTrue(detected)
    }

    func testChallengeMarkersAreDetectedWithoutCfMitigatedHeader() {
        let detected = CloudflareResponseDetector.isChallenge(
            statusCode: 503,
            headers: ["server": "cloudflare"],
            body: "<html><script src='https://challenges.cloudflare.com/turnstile'></script></html>"
        )
        XCTAssertTrue(detected)
    }

    func testCloudflareHotlink403And429WithoutChallengeAreNotChallenges() {
        let hotlink403 = CloudflareResponseDetector.isChallenge(
            statusCode: 403,
            headers: ["server": "cloudflare", "content-type": "application/json"],
            body: "{\"error\":\"forbidden\"}"
        )
        XCTAssertFalse(hotlink403)

        let rateLimit429 = CloudflareResponseDetector.isChallenge(
            statusCode: 429,
            headers: ["server": "cloudflare", "content-type": "text/plain"],
            body: "Too Many Requests"
        )
        XCTAssertFalse(rateLimit429)
    }

    func testOrdinaryServerErrorIsNotCloudflareChallenge() {
        let detected = CloudflareResponseDetector.isChallenge(
            statusCode: 500,
            headers: ["server": "nginx"],
            body: "internal server error"
        )
        XCTAssertFalse(detected)
    }
}
