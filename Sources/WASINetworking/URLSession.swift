#if os(WASI)
import CWASINetworking
import Foundation

// The Swift SDK for WebAssembly has no FoundationNetworking: its Foundation
// names `URLSession`, `URLResponse` and the rest only to say they've moved.
// These take their place (a declaration here shadows Foundation's, as
// FoundationNetworking's do elsewhere), with the requests made by the page's
// `fetch` (`Web/Host/src/network.ts`). Re-exported where Foundation is.
//
// What a game reaches for: a request with a method, headers, a body and a
// timeout; `URLSession.shared`, or one made from a configuration;
// `data(for:)`, `data(from:)` and `upload(for:from:)`, and `dataTask(with:)`
// with a completion handler. No delegates, caches, cookies of its own or
// background sessions: the browser keeps those (a cache policy picks how
// its cache is used), and a page fetches only from servers that allow its
// origin (CORS).
//
// A request settles between frames, on the page's one thread: an `await`
// resumes there, and a completion handler runs there.

public struct URLRequest: Equatable, Sendable {
    public enum CachePolicy: UInt, Sendable {
        case useProtocolCachePolicy = 0
        case reloadIgnoringLocalCacheData = 1
        case reloadIgnoringLocalAndRemoteCacheData = 4
        case returnCacheDataElseLoad = 2
        case returnCacheDataDontLoad = 3
        case reloadRevalidatingCacheData = 5

        public static var reloadIgnoringCacheData: CachePolicy { .reloadIgnoringLocalCacheData }
    }

    public var url: URL?
    public var cachePolicy: CachePolicy
    public var timeoutInterval: TimeInterval
    public var httpMethod: String? = "GET"
    public var httpBody: Data?
    public var allHTTPHeaderFields: [String: String]?
    public var httpShouldHandleCookies = true
    public var allowsCellularAccess = true

    public init(url: URL, cachePolicy: CachePolicy = .useProtocolCachePolicy, timeoutInterval: TimeInterval = 60) {
        self.url = url
        self.cachePolicy = cachePolicy
        self.timeoutInterval = timeoutInterval
    }

    public func value(forHTTPHeaderField field: String) -> String? {
        allHTTPHeaderFields?.first { $0.key.caseInsensitiveCompare(field) == .orderedSame }?.value
    }

    public mutating func setValue(_ value: String?, forHTTPHeaderField field: String) {
        var fields = allHTTPHeaderFields ?? [:]
        for key in fields.keys where key.caseInsensitiveCompare(field) == .orderedSame { fields[key] = nil }
        fields[field] = value
        allHTTPHeaderFields = fields
    }

    public mutating func addValue(_ value: String, forHTTPHeaderField field: String) {
        if let existing = self.value(forHTTPHeaderField: field) {
            setValue("\(existing),\(value)", forHTTPHeaderField: field)
        } else {
            setValue(value, forHTTPHeaderField: field)
        }
    }
}

open class URLResponse: @unchecked Sendable {
    open private(set) var url: URL?
    open private(set) var mimeType: String?
    open private(set) var expectedContentLength: Int64
    open private(set) var textEncodingName: String?

    public init(url: URL, mimeType: String?, expectedContentLength length: Int, textEncodingName name: String?) {
        self.url = url
        self.mimeType = mimeType
        self.expectedContentLength = Int64(length)
        self.textEncodingName = name
    }

    open var suggestedFilename: String? { url?.lastPathComponent }
}

open class HTTPURLResponse: URLResponse, @unchecked Sendable {
    public let statusCode: Int
    public let allHeaderFields: [AnyHashable: Any]

    public init?(url: URL, statusCode: Int, httpVersion: String?, headerFields: [String: String]?) {
        self.statusCode = statusCode
        self.allHeaderFields = headerFields ?? [:]
        let type = headerFields?.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
        let length = headerFields?.first { $0.key.caseInsensitiveCompare("Content-Length") == .orderedSame }.flatMap { Int($0.value) }
        super.init(
            url: url,
            mimeType: type?.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) },
            expectedContentLength: length ?? -1,
            textEncodingName: nil
        )
    }

    public func value(forHTTPHeaderField field: String) -> String? {
        for (key, value) in allHeaderFields {
            if let key = key as? String, key.caseInsensitiveCompare(field) == .orderedSame { return value as? String }
        }
        return nil
    }

    open class func localizedString(forStatusCode statusCode: Int) -> String {
        HTTPStatus.names[statusCode] ?? "server error"
    }
}

private enum HTTPStatus {
    static let names: [Int: String] = [
        200: "no error", 201: "created", 204: "no content", 301: "moved permanently", 302: "found",
        304: "not modified", 400: "bad request", 401: "unauthorized", 403: "forbidden", 404: "not found",
        408: "request timed out", 409: "conflict", 429: "too many requests", 500: "internal server error",
        502: "bad gateway", 503: "service unavailable", 504: "gateway timed out",
    ]
}

/// The browser keeps the page's HTTP cache: this one holds nothing, and is
/// here for a game that sets or clears one.
open class URLCache: @unchecked Sendable {
    public static var shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)

    open var memoryCapacity: Int
    open var diskCapacity: Int
    open var currentMemoryUsage: Int { 0 }
    open var currentDiskUsage: Int { 0 }

    public init(memoryCapacity: Int, diskCapacity: Int, directory: URL? = nil) {
        self.memoryCapacity = memoryCapacity
        self.diskCapacity = diskCapacity
    }

    open func removeAllCachedResponses() {}
}

open class URLSessionConfiguration: @unchecked Sendable {
    open class var `default`: URLSessionConfiguration { URLSessionConfiguration() }
    open class var ephemeral: URLSessionConfiguration { URLSessionConfiguration() }

    open var timeoutIntervalForRequest: TimeInterval = 60
    open var timeoutIntervalForResource: TimeInterval = 604_800
    open var httpAdditionalHeaders: [AnyHashable: Any]?
    open var requestCachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy
    open var waitsForConnectivity = false
    open var allowsCellularAccess = true
    open var httpShouldSetCookies = true
    open var urlCache: URLCache? = .shared

    public init() {}
}

open class URLSessionTask: @unchecked Sendable {
    public enum State: Int, Sendable {
        case running, suspended, canceling, completed
    }

    public let taskIdentifier: Int
    open private(set) var originalRequest: URLRequest?
    open var currentRequest: URLRequest? { originalRequest }
    open fileprivate(set) var response: URLResponse?
    open fileprivate(set) var error: Error?
    open fileprivate(set) var state: State = .suspended

    fileprivate let session: URLSession
    fileprivate let finish: (Data?, URLResponse?, Error?) -> Void

    fileprivate init(session: URLSession, request: URLRequest, finish: @escaping (Data?, URLResponse?, Error?) -> Void) {
        self.session = session
        self.originalRequest = request
        self.taskIdentifier = PageFetches.nextID()
        self.finish = finish
    }

    /// Starts the request: once, as a task does.
    open func resume() {
        guard state == .suspended, let request = originalRequest else { return }
        state = .running
        PageFetches.start(taskIdentifier, request, session.configuration) { [self] data, response, error in
            self.response = response
            self.error = error
            state = .completed
            finish(data, response, error)
        }
    }

    open func cancel() {
        switch state {
        case .running:
            // Finished now, as Apple's is; the page's answer, when it comes,
            // finds nothing waiting.
            state = .canceling
            PageFetches.cancel(taskIdentifier)
        case .suspended:
            state = .completed
            let cancelled = URLError(.cancelled)
            error = cancelled
            finish(nil, nil, cancelled)
        case .canceling, .completed:
            break
        }
    }

    open func suspend() {}
}

open class URLSessionDataTask: URLSessionTask, @unchecked Sendable {}
open class URLSessionUploadTask: URLSessionDataTask, @unchecked Sendable {}

open class URLSession: @unchecked Sendable {
    public static let shared = URLSession(configuration: .default)

    public let configuration: URLSessionConfiguration

    public init(configuration: URLSessionConfiguration) {
        self.configuration = configuration
    }

    // MARK: async

    /// Cancelling the calling `Task` cancels the request, which throws
    /// `URLError(.cancelled)` at once, as Apple's does.
    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let pending = PendingTask()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = dataTask(with: request) { data, response, error in
                    if let response, error == nil {
                        continuation.resume(returning: (data ?? Data(), response))
                    } else {
                        continuation.resume(throwing: error ?? URLError(.unknown))
                    }
                }
                pending.task = task
                if Task.isCancelled || pending.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            pending.cancel()
        }
    }

    public func data(from url: URL) async throws -> (Data, URLResponse) {
        try await data(for: URLRequest(url: url))
    }

    public func upload(for request: URLRequest, from body: Data) async throws -> (Data, URLResponse) {
        var request = request
        request.httpBody = body
        return try await data(for: request)
    }

    // MARK: completion handlers

    open func dataTask(with request: URLRequest, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        URLSessionDataTask(session: self, request: request, finish: completionHandler)
    }

    open func dataTask(with url: URL, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        dataTask(with: URLRequest(url: url), completionHandler: completionHandler)
    }

    open func uploadTask(with request: URLRequest, from body: Data?, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionUploadTask {
        var request = request
        request.httpBody = body
        return URLSessionUploadTask(session: self, request: request, finish: completionHandler)
    }

    open func finishTasksAndInvalidate() {}
    open func invalidateAndCancel() {}
}

/// The task an `async` request runs on, for its `Task`'s cancellation to
/// reach, which may come before the task is made. One thread: no lock.
private final class PendingTask: @unchecked Sendable {
    var task: URLSessionTask?
    private(set) var isCancelled = false

    func cancel() {
        isCancelled = true
        task?.cancel()
    }
}

/// The requests the page has under way, by id, until it says each is done.
enum PageFetches {
    typealias Done = (Data?, URLResponse?, Error?) -> Void

    nonisolated(unsafe) private static var pending: [Int32: (url: URL, done: Done)] = [:]
    nonisolated(unsafe) private static var last = 0

    static func nextID() -> Int {
        last += 1
        return last
    }

    static func start(_ id: Int, _ request: URLRequest, _ configuration: URLSessionConfiguration, done: @escaping Done) {
        guard let url = request.url, url.scheme == "http" || url.scheme == "https" else {
            return done(nil, nil, URLError(.unsupportedURL))
        }
        var headers: [String: String] = [:]
        for (key, value) in configuration.httpAdditionalHeaders ?? [:] {
            if let key = key as? String, let value = value as? String { headers[key] = value }
        }
        for (key, value) in request.allHTTPHeaderFields ?? [:] { headers[key] = value }
        let json = (try? JSONSerialization.data(withJSONObject: headers)) ?? Data("{}".utf8)
        let method = request.httpMethod ?? "GET"
        let body = request.httpBody ?? Data()
        // Apple's timeouts: the request's an idle one (no data for that
        // long), the resource's a deadline for the whole transfer.
        let idle = min(request.timeoutInterval, configuration.timeoutIntervalForRequest)
        let deadline = configuration.timeoutIntervalForResource
        func milliseconds(_ seconds: TimeInterval) -> Int32 {
            seconds > 0 ? Int32(min(seconds * 1000, Double(Int32.max))) : 0
        }
        // The browser's cache, as the request's policy (or the session's)
        // asks: its `fetch` cache modes, 0 default, 1 no-store, 2
        // force-cache, 3 only-if-cached.
        let policy = request.cachePolicy == .useProtocolCachePolicy ? configuration.requestCachePolicy : request.cachePolicy
        let cache: Int32 = switch policy {
        case .useProtocolCachePolicy, .reloadRevalidatingCacheData: configuration.urlCache == nil ? 1 : 0
        case .reloadIgnoringLocalCacheData, .reloadIgnoringLocalAndRemoteCacheData: 1
        case .returnCacheDataElseLoad: 2
        case .returnCacheDataDontLoad: 3
        }
        let key = Int32(truncatingIfNeeded: id)
        pending[key] = (url, done)
        let address = url.absoluteString
        address.withCString { urlBytes in
            method.withCString { methodBytes in
                json.withUnsafeBytes { headerBytes in
                    body.withUnsafeBytes { bodyBytes in
                        ska_web_fetch_start(
                            key,
                            urlBytes, Int32(strlen(urlBytes)),
                            methodBytes, Int32(strlen(methodBytes)),
                            headerBytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(headerBytes.count),
                            bodyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(bodyBytes.count),
                            milliseconds(idle),
                            milliseconds(deadline),
                            cache
                        )
                    }
                }
            }
        }
    }

    /// Fails request `id` as cancelled now, and has the page abort it.
    static func cancel(_ id: Int) {
        let key = Int32(truncatingIfNeeded: id)
        guard let (_, done) = pending.removeValue(forKey: key) else { return }
        ska_web_fetch_cancel(key)
        done(nil, nil, URLError(.cancelled))
    }

    static func finish(_ id: Int32, status: Int32, headers: Data, body: Data, failure: Int32) {
        guard let (url, done) = pending.removeValue(forKey: id) else { return }
        switch failure {
        case 0:
            let fields = (try? JSONSerialization.jsonObject(with: headers)) as? [String: String]
            let response = HTTPURLResponse(url: url, statusCode: Int(status), httpVersion: "HTTP/1.1", headerFields: fields)
            done(body, response, nil)
        case 2:
            done(nil, nil, URLError(.timedOut))
        case 3:
            done(nil, nil, URLError(.cancelled))
        default:
            // A network failure, or the server not allowing this page's origin.
            done(nil, nil, URLError(.cannotConnectToHost))
        }
    }
}

/// The page's answer to `ska_web_fetch_start`: `failure` 0 when the server
/// answered (with `status`, the headers as a JSON object and the body), 1
/// when the request failed, 2 when it timed out, 3 when it was cancelled.
@_expose(wasm, "ska_web_fetch_done")
@_cdecl("ska_web_fetch_done")
public func skaWebFetchDone(
    _ id: Int32, _ status: Int32,
    _ headers: UnsafePointer<UInt8>?, _ headersLength: Int32,
    _ body: UnsafePointer<UInt8>?, _ bodyLength: Int32,
    _ failure: Int32
) {
    let headerData = headers.map { Data(bytes: $0, count: Int(headersLength)) } ?? Data()
    let bodyData = body.map { Data(bytes: $0, count: Int(bodyLength)) } ?? Data()
    PageFetches.finish(id, status: status, headers: headerData, body: bodyData, failure: failure)
}
#endif
