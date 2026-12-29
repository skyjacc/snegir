// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import os

/// One ephemeral session per request. URLSession serializes delegate callbacks.
/// The size limit applies to the bytes received even without Content-Length.
private final class TransferDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let limit: Int
    let progress: (@Sendable (Int) -> Void)?
    private var buffer = Data()
    private var percent = -1
    private var redirects = 0
    private var failure: UpdateError?
    private let result: CheckedContinuation<Data, Error>

    init(limit: Int, progress: (@Sendable (Int) -> Void)?, result: CheckedContinuation<Data, Error>) {
        self.limit = limit
        self.progress = progress
        self.result = result
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 4, UpdateTransfer.allowed(request.url) else {
            failure = .invalidRelease
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, UpdateTransfer.allowed(http.url), http.statusCode == 200,
              http.expectedContentLength <= Int64(limit) else {
            if failure == nil {
                let status = (response as? HTTPURLResponse)?.statusCode
                if response.expectedContentLength > Int64(limit) { failure = .invalidRelease }
                else { failure = (status == 403 || status == 429) ? .limited : .network }
            }
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil, data.count <= limit - buffer.count else {
            failure = .invalidRelease
            dataTask.cancel()
            return
        }
        buffer.append(data)
        let received = buffer.count * 100 / limit
        if received != percent { percent = received; progress?(received) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let failure { result.resume(throwing: failure) }
        else if (error as? URLError)?.code == .cancelled { result.resume(throwing: CancellationError()) }
        else if error != nil || buffer.isEmpty { result.resume(throwing: UpdateError.network) }
        else { result.resume(returning: buffer) }
    }
}

enum UpdateTransfer {
    private static let hosts: Set<String> = [
        "api.github.com", "github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"
    ]

    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host, hosts.contains(host),
              url.port == nil, url.user == nil, url.password == nil, url.fragment == nil else { return false }
        return true
    }

    static func get(_ url: URL, limit: Int, progress: (@Sendable (Int) -> Void)? = nil) async throws -> Data {
        guard allowed(url), (1...UpdateFeed.imageLimit).contains(limit) else { throw UpdateError.invalidRelease }
        try Task.checkCancellation()
        let options = URLSessionConfiguration.ephemeral
        options.requestCachePolicy = .reloadIgnoringLocalCacheData
        options.urlCache = nil
        options.httpCookieStorage = nil
        options.httpShouldSetCookies = false
        options.urlCredentialStorage = nil
        options.timeoutIntervalForRequest = 25
        options.timeoutIntervalForResource = progress == nil ? 45 : 300
        options.httpAdditionalHeaders = ["User-Agent": "Snegir-Updates", "Accept": url.host == "api.github.com" ? "application/vnd.github+json" : "application/octet-stream"]
        let running = OSAllocatedUnfairLock<URLSessionDataTask?>(initialState: nil)
        let data: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { result in
                let delegate = TransferDelegate(limit: limit, progress: progress, result: result)
                let session = URLSession(configuration: options, delegate: delegate, delegateQueue: nil)
                let task = session.dataTask(with: url)
                running.withLock { $0 = task }
                if Task.isCancelled { task.cancel() } else { task.resume() }
                session.finishTasksAndInvalidate()
            }
        } onCancel: {
            running.withLock { $0 }?.cancel()
        }
        try Task.checkCancellation()
        return data
    }
}
