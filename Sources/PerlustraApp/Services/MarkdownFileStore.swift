import CryptoKit
import Darwin
import Foundation
import PerlustraCore

/// Immutable snapshot for a background save. The editor can keep receiving changes.
struct MarkdownFileStore: Sendable {
    struct Version: Sendable {
        let file: DocumentFileVersion
        private let digest: SHA256.Digest?

        fileprivate init(file: DocumentFileVersion, bytes: Data?) {
            self.file = file
            digest = bytes.map { SHA256.hash(data: $0) }
        }

        /// Save As has no baseline bytes for an existing destination. Require an exact version.
        static func destination(at url: URL) throws -> Self? {
            try DocumentFileVersion.read(at: url.resolvingSymlinksInPath()).map { Self(file: $0, bytes: nil) }
        }

        /// Tags and sync metadata can change ctime without changing a single byte.
        /// Compare raw bytes, including the BOM and original line endings, only on a timestamp mismatch.
        fileprivate func matchesContents(at url: URL, current: DocumentFileVersion) throws -> Bool {
            guard let digest, file.hasSameIdentityAndSize(as: current) else { return false }
            return try SHA256.hash(data: Data(contentsOf: url)) == digest && DocumentFileVersion.read(at: url) == current
        }
    }

    struct Saved: Sendable {
        let text: String
        let version: Version
        let keptEncoding: Bool
    }

    let original: String
    let baseline: String
    let edited: String
    let format: TextFileFormat

    static func read(_ url: URL) throws -> (String, TextFileFormat, Version) {
        let before = DocumentFileVersion(at: url)
        let data = try Data(contentsOf: url)
        guard let before, before == DocumentFileVersion(at: url) else {
            throw SaveError("读取期间文件发生了变化，请重新打开")
        }
        let (text, format) = TextFileFormat.decode(data)
        return (text, format, Version(file: before, bytes: data))
    }

    func save(to destination: URL, expected: Version?, assetsFrom draft: URL? = nil) throws -> Saved {
        let resolved = destination.resolvingSymlinksInPath().standardizedFileURL
        var verified = expected?.file
        func validate() throws {
            let conflict = SaveError("文件已在其他地方修改或移动。请另存为副本，避免覆盖")
            guard destination.resolvingSymlinksInPath().standardizedFileURL == resolved else { throw conflict }
            let current = try DocumentFileVersion.read(at: resolved)
            if current == verified { return }
            guard let expected, let current, try expected.matchesContents(at: resolved, current: current),
                destination.resolvingSymlinksInPath().standardizedFileURL == resolved
            else { throw conflict }
            verified = current
        }
        try validate()
        let text = LineMerge.merge(original: original, base: baseline, edited: edited)
        let encoded = format.encode(text)
        if let draft {
            try Self.copyAssets(in: text, from: draft.deletingLastPathComponent(), to: resolved.deletingLastPathComponent())
        }
        try Task.checkCancellation()
        try validate()
        if expected == nil {
            let stage = resolved.deletingLastPathComponent().appendingPathComponent(".markdown-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: stage) }
            try encoded.data.write(to: stage, options: .withoutOverwriting)
            guard renamex_np(stage.path, resolved.path, UInt32(RENAME_EXCL)) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        } else {
            try encoded.data.write(to: resolved, options: .atomic)
        }
        guard let version = DocumentFileVersion(at: resolved) else { throw SaveError("未能确认文件已保存，请核对磁盘文件") }
        return Saved(text: text, version: Version(file: version, bytes: encoded.data), keptEncoding: encoded.keptEncoding)
    }

    /// A draft can only bring its own regular pictures. Do not follow links out of either assets directory.
    static func copyAssets(in text: String, from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let regex = try NSRegularExpression(pattern: #"\((assets/[^)\s]+)\)"#)
        let paths = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match -> String? in
            guard let range = Range(match.range(at: 1), in: text) else { return nil }
            let path = String(text[range])
            return path.removingPercentEncoding ?? path
        }
        for path in Set(paths) {
            guard !path.contains("\0"), !path.split(separator: "/").contains("..") else { throw SaveError("草稿图片路径无效") }
            let src = try asset(path, under: source)
            let dst = try asset(path, under: destination)
            guard src != dst, fm.fileExists(atPath: src.path) else { continue }
            guard try DocumentFileVersion.read(at: src) != nil else { throw SaveError("无法读取草稿图片") }
            if try DocumentFileVersion.read(at: dst) != nil {
                guard fm.contentsEqual(atPath: src.path, andPath: dst.path) else {
                    throw SaveError("目标文件夹已存在不同的同名图片 \(dst.lastPathComponent)，请换一个位置")
                }
                continue
            }
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: dst)
        }
    }

    /// Use one encoding for picked, pasted and dropped pictures, including draft copies.
    static func pictureMarkdown(named name: String, label: String) -> String? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/%()[]#?")
        guard let file = name.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        let alt = label.components(separatedBy: .newlines).joined(separator: " ")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
        return "![\(alt)](assets/\(file))"
    }

    static func writePicture(_ data: Data, named name: String, under folder: URL) throws {
        guard name == (name as NSString).lastPathComponent, !name.contains("\0") else { throw SaveError("图片名称无效") }
        let destination = try asset("assets/" + name, under: folder)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .withoutOverwriting)
    }

    private static func asset(_ path: String, under folder: URL) throws -> URL {
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        // Resolving a missing leaf can leave an existing parent link unresolved.
        var parent = root
        for component in path.split(separator: "/").dropLast() {
            parent.appendPathComponent(String(component), isDirectory: false)
            var info = stat()
            if lstat(parent.path, &info) == 0 {
                guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { throw SaveError("草稿图片目录无效") }
            } else if errno != ENOENT {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
        let file = root.appendingPathComponent(path).standardizedFileURL
        guard file.path.hasPrefix(root.appendingPathComponent("assets").path + "/"),
            FileAccessPolicy.fileInsideRoot(file, root: root) == file
        else { throw SaveError("草稿图片必须位于当前文件夹的 assets 目录内") }
        return file
    }
}
