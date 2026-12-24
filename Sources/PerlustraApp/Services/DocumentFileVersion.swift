import Darwin
import Foundation
import PerlustraCore

/// Use inode identity for replacements and ctime for writes that preserve the modification date.
struct DocumentFileVersion: Equatable, Sendable {
    private let fileNumber: ino_t
    private let volume: dev_t
    private let size: off_t
    private let modifiedSeconds: Int
    private let modifiedNanoseconds: Int
    private let changedSeconds: Int
    private let changedNanoseconds: Int

    init?(at url: URL) {
        guard let version = try? Self.read(at: url.resolvingSymlinksInPath()) else { return nil }
        self = version
    }

    private init(_ status: stat) {
        fileNumber = status.st_ino
        volume = status.st_dev
        size = status.st_size
        modifiedSeconds = status.st_mtimespec.tv_sec
        modifiedNanoseconds = status.st_mtimespec.tv_nsec
        changedSeconds = status.st_ctimespec.tv_sec
        changedNanoseconds = status.st_ctimespec.tv_nsec
    }

    /// A content comparison is only meaningful for the same, unchanged-size file.
    func hasSameIdentityAndSize(as other: Self) -> Bool {
        volume == other.volume && fileNumber == other.fileNumber && size == other.size
    }

    /// A missing destination can be created. A directory, dangling link, or unreadable path
    /// must not be treated as missing.
    static func read(at url: URL) throws -> Self? {
        var status = stat()
        guard url.path.withCString({ Darwin.lstat($0, &status) }) == 0 else {
            let code = errno
            if code == ENOENT { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: url.path])
        }
        guard status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw SaveError("目标不是普通文件") }
        return Self(status)
    }
}
