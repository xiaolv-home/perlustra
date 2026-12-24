import Foundation
import PerlustraCore

/// Manages temporary files extracted for in-app preview of archive members.
/// Each process uses its own session folder under `/tmp` and sweeps stale folders from exited processes.
final class ArchivePreviewCache: @unchecked Sendable {
    struct PreviewSource: Sendable {
        let archiveName: String
        let entryPath: String
    }

    static let shared = ArchivePreviewCache()

    private static let sessionPrefix = "PerlustraArchivePreview-"
    private let lock = NSLock()
    private var sessionRoot: URL?
    private var containerByFile: [String: URL] = [:]
    private var owners: [String: Int] = [:]
    private var sourceByFile: [String: PreviewSource] = [:]

    private init() {
        sweepStaleSessions()
    }

    func extractForPreview(
        archiveURL: URL,
        entryPath: String,
        isCancelled: () -> Bool = { false }
    ) throws -> URL {
        let root = try ensureSessionRoot()
        let fileName =
            ArchivePathSafety.sanitizeRelativePath(entryPath)
            .map { ($0 as NSString).lastPathComponent } ?? "preview"
        let safeName = fileName.isEmpty ? "preview" : fileName
        let container = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destFile = container.appendingPathComponent(safeName).standardizedFileURL

        do {
            _ = try ArchiveExtractor.extractSingleEntryToFile(
                archiveURL: archiveURL,
                entryPath: entryPath,
                destinationFile: destFile,
                isCancelled: isCancelled
            )
        } catch {
            try? FileManager.default.removeItem(at: container)
            throw error
        }

        lock.lock()
        containerByFile[destFile.path] = container
        sourceByFile[destFile.path] = PreviewSource(
            archiveName: archiveURL.lastPathComponent,
            entryPath: entryPath
        )
        lock.unlock()
        return destFile
    }

    func isPreviewFile(_ url: URL) -> Bool {
        let key = url.standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        return containerByFile[key] != nil
    }

    func previewSource(for url: URL) -> PreviewSource? {
        let key = url.standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        return sourceByFile[key]
    }

    func retain(_ url: URL) {
        let key = url.standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        if containerByFile[key] != nil { owners[key, default: 0] += 1 }
    }

    func discardUnclaimed(_ url: URL) {
        removeOwner(url, unclaimedOnly: true)
    }

    func release(_ url: URL) {
        removeOwner(url, unclaimedOnly: false)
    }

    private func removeOwner(_ url: URL, unclaimedOnly: Bool) {
        let key = url.standardizedFileURL.path
        lock.lock()
        let count = owners[key, default: 0]
        if unclaimedOnly && count > 0 {
            lock.unlock()
            return
        }
        if count > 1 {
            owners[key] = count - 1
            lock.unlock()
            return
        }
        owners.removeValue(forKey: key)
        let container = containerByFile.removeValue(forKey: key)
        sourceByFile.removeValue(forKey: key)
        lock.unlock()
        if let container {
            try? FileManager.default.removeItem(at: container)
        }
    }

    func cleanupAll() {
        lock.lock()
        let root = sessionRoot
        sessionRoot = nil
        containerByFile.removeAll()
        sourceByFile.removeAll()
        owners.removeAll()
        lock.unlock()
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func ensureSessionRoot() throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        if let existing = sessionRoot { return existing }
        let pid = ProcessInfo.processInfo.processIdentifier
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Self.sessionPrefix)\(pid)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sessionRoot = root
        return root
    }

    private func sweepStaleSessions() {
        let tmp = FileManager.default.temporaryDirectory
        guard let items = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        let myPID = ProcessInfo.processInfo.processIdentifier
        for item in items {
            let name = item.lastPathComponent
            guard name.hasPrefix(Self.sessionPrefix) else { continue }
            let suffix = String(name.dropFirst(Self.sessionPrefix.count))
            guard let pid = Int32(suffix), pid != myPID else { continue }
            if kill(pid, 0) != 0 && errno == ESRCH {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }
}
