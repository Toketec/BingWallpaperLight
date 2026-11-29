import Foundation

actor WallpaperCache {
    let root: URL

    init(root: URL = .cachesDirectory.appendingPathComponent("BingWallpaperLight", isDirectory: true)) {
        self.root = root
    }

    func catalog(for request: CatalogRequest) -> CatalogSnapshot? {
        guard let data = try? Data(contentsOf: catalogURL(for: request)),
              let snapshot = try? JSONDecoder().decode(CatalogSnapshot.self, from: data),
              !snapshot.wallpapers.isEmpty,
              snapshot.wallpapers.allSatisfy({
                  request.includes($0.id.date) && BingImageEndpoint.isImageID($0.imageID)
              }) else {
            return nil
        }
        return snapshot
    }

    func storeCatalog(_ snapshot: CatalogSnapshot, for request: CatalogRequest) throws {
        try Task.checkCancellation()
        if let previous = catalog(for: request), previous.fetchedAt > snapshot.fetchedAt {
            return
        }
        let destination = catalogURL(for: request)
        try write(JSONEncoder().encode(snapshot), to: destination)
    }

    nonisolated func imageURL(imageID: String, variant: WallpaperVariant) -> URL {
        root.appendingPathComponent("images-v1", isDirectory: true)
            .appendingPathComponent("\(imageID)_\(variant.rawValue).jpg")
    }

    func storeImage(from temporaryFile: URL, to destination: URL) throws {
        try Task.checkCancellation()
        try write(Data(contentsOf: temporaryFile, options: .mappedIfSafe), to: destination)
    }

    private func catalogURL(for request: CatalogRequest) -> URL {
        let name: String
        switch request {
        case .recent:
            name = "recent.json"
        case let .month(year, month):
            name = String(format: "%04d-%02d.json", year, month)
        }
        return root.appendingPathComponent("catalog-v1", isDirectory: true).appendingPathComponent(name)
    }

    private func write(_ data: Data, to destination: URL) throws {
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: destination, options: .atomic)
    }
}

actor SharedRequests<Key: Hashable & Sendable, Value: Sendable> {
    private struct Request {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Value, Error>]
    }

    private var requests: [Key: Request] = [:]

    func value(
        for key: Key,
        start operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let waiter = UUID()
        let result: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    register(continuation, waiter: waiter, key: key, operation: operation)
                }
            }
        } onCancel: {
            Task { await self.cancel(waiter: waiter, key: key) }
        }
        try Task.checkCancellation()
        return result
    }

    private func register(
        _ continuation: CheckedContinuation<Value, Error>,
        waiter: UUID,
        key: Key,
        operation: @escaping @Sendable () async throws -> Value
    ) {
        if requests[key] != nil {
            requests[key]?.waiters[waiter] = continuation
            return
        }

        let requestID = UUID()
        let task = Task {
            let result: Result<Value, Error>
            do {
                result = .success(try await operation())
            } catch {
                result = .failure(error)
            }
            finish(key: key, requestID: requestID, result: result)
        }
        requests[key] = Request(id: requestID, task: task, waiters: [waiter: continuation])
    }

    private func cancel(waiter: UUID, key: Key) {
        guard var request = requests[key],
              let continuation = request.waiters.removeValue(forKey: waiter) else {
            return
        }

        if request.waiters.isEmpty {
            requests.removeValue(forKey: key)
            request.task.cancel()
        } else {
            requests[key] = request
        }
        continuation.resume(throwing: CancellationError())
    }

    private func finish(key: Key, requestID: UUID, result: Result<Value, Error>) {
        guard requests[key]?.id == requestID,
              let request = requests.removeValue(forKey: key) else {
            return
        }

        for continuation in request.waiters.values {
            continuation.resume(with: result)
        }
    }
}
