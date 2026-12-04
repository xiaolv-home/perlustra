import Foundation

/// Writing and validating an Excel package may take seconds. Only commit it after the caller
/// verifies that the document it represents is still current.
public final class PreparedSpreadsheetSave: Sendable {
    private let staged: URL
    private let destination: URL
    public let keptEncoding: Bool

    public init(document: SpreadsheetDocument, to destination: URL, base: URL?, sheet: Int, formatExtension: String? = nil) throws {
        self.destination = destination
        staged = AtomicWrite.tempNear(destination, ext: formatExtension ?? destination.pathExtension)
        do {
            keptEncoding = try document.write(to: staged, base: base, sheet: sheet)
        } catch {
            Self.discard(staged)
            throw error
        }
    }

    public func commit(replacingExistingFile: Bool = true) throws {
        if replacingExistingFile {
            try AtomicWrite.replace(destination, with: staged)
        } else {
            // A save panel that chose a new path did not authorize replacing something that
            // appeared there after the version check.
            try FileManager.default.moveItem(at: staged, to: destination)
        }
    }

    private static func discard(_ url: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        let dir = url.deletingLastPathComponent()
        if dir != fm.temporaryDirectory, (try? fm.contentsOfDirectory(atPath: dir.path))?.isEmpty == true { try? fm.removeItem(at: dir) }
    }

    deinit { Self.discard(staged) }
}
