import Foundation

/// Centralized Cloudflare challenge detection.
///
/// Different hosts answer in different ways: an empty `403` with `cf-mitigated: challenge`,
/// a `503` interstitial, or a `200` JavaScript challenge page. At the same time, many modern
/// Cloudflare-proxied sites inject passive bot telemetry (`/cdn-cgi/challenge-platform/scripts/jsd/main.js`)
/// into normal `200 OK` pages — those must NOT be misclassified as blocking challenges.
public enum CloudflareResponseDetector {

    /// Unambiguous active-challenge page markers (never present in passive JSD telemetry).
    private static let activeChallengeMarkers: [String] = [
        "cf-browser-verification",
        "cf_chl_opt",
        "challenge-platform/h/",
        "orchestrate/chl_page",
        "id=\"cf-challenge-running\""
    ]

    /// Turnstile / interactive challenge script markers that indicate a block when paired
    /// with a failure HTTP status or challenge title (avoids false positives on 200 OK pages
    /// that embed a Turnstile widget inside a login/comment form).
    private static let turnstileMarkers: [String] = [
        "challenges.cloudflare.com",
        "cf-turnstile"
    ]

    private static let titleMarkers: [String] = [
        "<title>just a moment...</title>",
        "<title>attention required!",
        "enable javascript and cookies to continue",
        "checking your browser before accessing",
        "verify you are human by completing the action below"
    ]

    public static func isChallenge(statusCode: Int, headers: [String: String], body: String) -> Bool {
        var normalizedHeaders: [String: String] = [:]
        for (key, value) in headers {
            normalizedHeaders[key.lowercased()] = value.lowercased()
        }

        if normalizedHeaders["cf-mitigated"]?.contains("challenge") == true {
            return true
        }

        let loweredBody = body.lowercased()
        if activeChallengeMarkers.contains(where: { loweredBody.contains($0) }) {
            return true
        }

        let isChallengeStatus = statusCode == 403 || statusCode == 503
        let isFailureStatus = isChallengeStatus || statusCode == 429
        let hasTitleMarker = titleMarkers.contains { loweredBody.contains($0) }

        if hasTitleMarker && (isFailureStatus || loweredBody.contains("cloudflare")) {
            return true
        }

        if isChallengeStatus && turnstileMarkers.contains(where: { loweredBody.contains($0) }) {
            return true
        }

        // Only treat a generic 403/503 from Cloudflare as a challenge if the body is an HTML
        // Cloudflare interstitial (not a JSON API error, hotlink 403, or 429 rate limit).
        let serverSaysCloudflare = (normalizedHeaders["server"] ?? "").contains("cloudflare")
        if isChallengeStatus && serverSaysCloudflare {
            let contentType = normalizedHeaders["content-type"] ?? ""
            let isJson = contentType.contains("json")
            if !isJson && (loweredBody.contains("cloudflare ray id") || loweredBody.contains("cf-ray")) {
                return true
            }
        }

        return false
    }
}
