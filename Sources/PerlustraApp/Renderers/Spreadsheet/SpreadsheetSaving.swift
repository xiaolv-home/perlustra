import AppKit
import Darwin
import UniformTypeIdentifiers
import PerlustraCore

/// Use inode identity for replacements and ctime for writes that preserve the modification date.
struct SpreadsheetFileVersion: Equatable, Sendable {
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

    /// A missing destination can be created. A directory, dangling link, or unreadable path
    /// must not be treated as missing.
    fileprivate static func read(at url: URL) throws -> Self? {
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

extension SpreadsheetRenderer {
    var canSaveInPlace: Bool {
        guard let f = file else { return false }
        return (saveBase == f.url || workbook.csv != nil)
            && SpreadsheetDocument.canWriteInPlace(f.url, isCSV: workbook.csv != nil)
    }

    func saveChanges(completion: @escaping (Bool) -> Void) {
        save(reopen: false, completion: completion)
    }

    /// ⌘S commits whichever input currently has focus, then saves to the current file.
    func save(reopen: Bool = true, completion: ((Bool) -> Void)? = nil) {
        endEditing(commit: true)
        guard let f = file else { completion?(false); return }
        if saving {
            if let completion { saveCallbacks.append(completion) }
            if !reopen { leavingAfterSave = true }
            return
        }
        guard hasUnsavedChanges else { completion?(true); return }
        guard canSaveInPlace else { saveAs(reopen: reopen, completion: completion); return }
        write(to: f.url, reopen: false, completion: completion)
    }

    func saveAs(reopen: Bool = true, completion: ((Bool) -> Void)? = nil) {
        endEditing(commit: true)
        guard !saving, let f = file, let window = grid.window else { completion?(false); return }
        let panel = NSSavePanel()
        let sourceExt = saveBase?.pathExtension.lowercased() ?? "xlsx"
        let excelExt = ["xlsm", "xltx"].contains(sourceExt) ? sourceExt : "xlsx"
        let excelType = UTType(filenameExtension: excelExt)!
        let textExt = ["csv", "tsv", "tab", "txt"].contains(f.ext) ? f.ext : "csv"
        let ext = workbook.csv == nil ? excelExt : textExt
        panel.allowedContentTypes = workbook.csv == nil ? [excelType] : [UTType(filenameExtension: textExt) ?? .plainText, excelType]
        panel.allowsOtherFileTypes = false
        panel.directoryURL = f.url.deletingLastPathComponent()
        panel.nameFieldStringValue = f.url.deletingPathExtension().lastPathComponent + (canSaveInPlace ? " 副本." : ".") + ext
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .OK, let dest = panel.url else { completion?(false); return }
            self.write(to: dest, reopen: reopen, completion: completion)
        }
    }

    /// Prepare and validate off the main thread. Commit only if both the editor and the
    /// files on disk still match what the save was based on.
    func write(to dest: URL, reopen: Bool = true, completion: ((Bool) -> Void)?) {
        guard !saving, let file, workbookLoaded else { completion?(false); return }
        // Replace the same file we compare versions against. The presented path can be a link
        // and its extension still identifies the intended format.
        let resolvedDest = dest.resolvingSymlinksInPath().standardizedFileURL
        let destVersion: SpreadsheetFileVersion?
        do {
            destVersion = try SpreadsheetFileVersion.read(at: resolvedDest)
        } catch {
            editNotice("保存失败：\(error.localizedDescription)")
            completion?(false)
            return
        }
        saving = true
        if let completion { saveCallbacks.append(completion) }
        let si = sheetIndex, base = saveBase
        let source = base ?? file.url
        let inPlace = resolvedDest == file.url.resolvingSymlinksInPath().standardizedFileURL
        let checksSource = base != nil || inPlace
        let formatExtension = dest.pathExtension
        host?.reportProgress(nil, label: "正在保存…")
        Task { [weak self] in
            guard let self else { return }
            var succeeded = false
            var openAfterSave: URL?
            defer {
                self.host?.reportProgress(nil, label: nil)
                self.saving = false
                let callbacks = self.saveCallbacks
                self.saveCallbacks.removeAll()
                self.leavingAfterSave = false
                if let openAfterSave { self.host?.open(openAfterSave) }
                for callback in callbacks { callback(succeeded) }
            }
            do {
                let sourceIsCurrent = {
                    !checksSource || (self.sourceVersion != nil && SpreadsheetFileVersion(at: source) == self.sourceVersion)
                }
                var prepared: PreparedSpreadsheetSave
                repeat {
                    guard self.workbookLoaded else { return }
                    guard sourceIsCurrent() else {
                        throw SaveError("原文件已被其他程序修改或移动，当前改动保留在表格中")
                    }
                    let revision = self.documentRevision, snapshot = self.doc
                    prepared = try await Task.detached(priority: .userInitiated) {
                        try PreparedSpreadsheetSave(document: snapshot, to: resolvedDest, base: base, sheet: si, formatExtension: formatExtension)
                    }.value
                    self.endEditing(commit: true)
                    if revision == self.documentRevision { break }
                } while true
                guard dest.resolvingSymlinksInPath().standardizedFileURL == resolvedDest,
                    try SpreadsheetFileVersion.read(at: resolvedDest) == destVersion,
                    sourceIsCurrent()
                else { throw SaveError("文件在保存过程中被修改，当前改动保留在表格中") }
                try prepared.commit(replacingExistingFile: destVersion != nil)
                succeeded = true
                let openCopy = reopen && !self.leavingAfterSave && !inPlace && self.host != nil
                // Saving a copy during a close request doesn't change the current editor's base.
                // If a later tab cancels closing, the current editor must retain all its patches.
                if inPlace {
                    self.sourceVersion = SpreadsheetFileVersion(at: resolvedDest)
                    self.markSaved()
                } else if openCopy {
                    self.markSaved()
                }
                if openCopy {
                    openAfterSave = dest
                } else if !prepared.keptEncoding {
                    if inPlace {
                        self.doc.workbook.csv?.encoding = .utf8
                        self.doc.workbook.csv?.bom = true
                    }
                    self.host?.showNotice("已保存。部分字符无法用原编码表示，文件已改为 UTF-8 编码。", style: .warning, action: nil)
                } else {
                    self.flash(inPlace ? "已保存到原文件" : "已保存 \(dest.lastPathComponent)")
                }
            } catch {
                Log.write("save failed: \(error)")
                self.editNotice("保存失败：\(error.localizedDescription)")
            }
        }
    }
}
