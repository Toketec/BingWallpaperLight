import Foundation
import Darwin

enum UHDFilePublication {
    enum FileError: Error {
        case notRegular
    }

    static func regularFileExists(at file: URL) throws -> Bool {
        var info = stat()
        let failure = file.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return EINVAL }
            return Darwin.lstat(path, &info) == 0 ? 0 : errno
        }

        if failure == ENOENT { return false }
        guard failure == 0 else { throw posixError(failure) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw FileError.notRegular }
        return true
    }

    /// Returns false only when an exclusive publish encounters an existing destination.
    static func copy(from source: URL, to destination: URL, replacing: Bool) throws -> Bool {
        try Task.checkCancellation()
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".BingWallpaperLight-\(UUID().uuidString).tmp")

        let descriptor = try temporary.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { throw posixError(EINVAL) }
            let descriptor = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw posixError(errno) }
            return descriptor
        }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer {
            try? output.close()
            try? FileManager.default.removeItem(at: temporary)
        }
        try output.write(contentsOf: data)
        try output.synchronize()
        try output.close()
        _ = try JPEGValidator.validate(temporary, as: .uhd)
        try Task.checkCancellation()

        let failure = temporary.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath -> Int32 in
                guard let sourcePath, let destinationPath else { return EINVAL }
                let result = replacing
                    ? Darwin.rename(sourcePath, destinationPath)
                    : Darwin.renamex_np(sourcePath, destinationPath, UInt32(RENAME_EXCL))
                return result == 0 ? 0 : errno
            }
        }
        if !replacing && failure == EEXIST { return false }
        guard failure == 0 else { throw posixError(failure) }
        return true
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
