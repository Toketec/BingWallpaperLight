import Foundation

final class URLProtocolStub: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = Data()
        var delay: TimeInterval = 0
        var responseURL: URL?
        var failure: URLError.Code?
    }

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var handler: @Sendable (URLRequest) -> Reply = { _ in Reply(status: 404) }
        var requests: [URLRequest] = []
    }

    private static let state = State()
    private let lock = NSLock()
    private var workItem: DispatchWorkItem?

    static var requests: [URLRequest] {
        state.lock.withLock { state.requests }
    }

    static func configure(_ handler: @escaping @Sendable (URLRequest) -> Reply) {
        state.lock.withLock {
            state.handler = handler
            state.requests = []
        }
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = Self.state.lock.withLock {
            Self.state.requests.append(request)
            return Self.state.handler
        }
        let reply = handler(request)
        let item = DispatchWorkItem { [weak self] in self?.deliver(reply) }
        lock.withLock { workItem = item }
        DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay, execute: item)
    }

    override func stopLoading() {
        lock.withLock {
            workItem?.cancel()
            workItem = nil
        }
    }

    private func deliver(_ reply: Reply) {
        guard lock.withLock({ workItem?.isCancelled == false }), let url = reply.responseURL ?? request.url else {
            return
        }

        if let failure = reply.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }

        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
