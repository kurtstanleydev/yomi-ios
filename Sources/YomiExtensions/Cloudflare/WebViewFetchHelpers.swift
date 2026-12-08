import Foundation

/// Thread-safe primitives and payload decoders supporting `WebViewFetchService`.
enum WebViewFetchHelpers {

    static let forbiddenFetchHeaders: Set<String> = [
        "user-agent", "cookie", "cookie2", "host", "origin", "referer",
        "connection", "content-length", "keep-alive", "te", "upgrade"
    ]

    static let pageFetchScript: String = """
    try {
        const options = {
            method: method,
            headers: headers,
            credentials: 'include',
            redirect: 'follow'
        };
        if (bodyBase64 && bodyBase64.length > 0) {
            const bytes = Uint8Array.from(atob(bodyBase64), c => c.charCodeAt(0));
            options.body = bytes;
        }
        const response = await fetch(url, options);
        const buffer = await response.arrayBuffer();
        const bytes = new Uint8Array(buffer);
        let binary = '';
        const chunk = 0x8000;
        for (let i = 0; i < bytes.length; i += chunk) {
            binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
        }
        let base64String = '';
        try {
            base64String = btoa(binary);
        } catch(e) {
            base64String = '';
        }
        const responseHeaders = {};
        response.headers.forEach((value, key) => { responseHeaders[key.toLowerCase()] = value; });
        return JSON.stringify({
            status: response.status,
            url: response.url,
            headers: responseHeaders,
            bodyBase64: base64String
        });
    } catch(err) {
        return JSON.stringify({
            status: 0,
            error: String(err),
            url: url,
            headers: {},
            bodyBase64: ""
        });
    }
    """

    static func decode(value: Any) -> [String: Any]? {
        let jsonString: String
        if let string = value as? String {
            jsonString = string
        } else if let dictionary = value as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: dictionary),
                  let string = String(data: data, encoding: .utf8) {
            jsonString = string
        } else {
            return nil
        }

        guard let data = jsonString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["status"] as? Int else {
            return nil
        }

        let headers = object["headers"] as? [String: String] ?? [:]
        let base64 = object["bodyBase64"] as? String ?? ""
        let bodyData = Data(base64Encoded: base64) ?? Data()

        // Only textual responses need UTF-8 decoding; image callers consume `bodyBase64` directly.
        let contentType = (headers["content-type"] ?? "").lowercased()
        let isTextual = contentType.isEmpty
            || contentType.contains("text")
            || contentType.contains("json")
            || contentType.contains("xml")
            || contentType.contains("javascript")
            || contentType.contains("x-www-form-urlencoded")
        let body = isTextual
            ? (String(data: bodyData, encoding: .utf8) ?? String(data: bodyData, encoding: .isoLatin1) ?? "")
            : ""
        let isChallenge = CloudflareResponseDetector.isChallenge(
            statusCode: status,
            headers: headers,
            body: body
        )

        return [
            "status": status,
            "headers": headers,
            "body": body,
            "bodyBase64": base64,
            "url": object["url"] as? String ?? "",
            "isCloudflare": isChallenge
        ]
    }
}

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        self.stored = value
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func set(_ value: Value) {
        lock.lock()
        stored = value
        lock.unlock()
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !used else { return false }
        used = true
        return true
    }
}
