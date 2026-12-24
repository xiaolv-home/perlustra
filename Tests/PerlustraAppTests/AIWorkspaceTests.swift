import AppKit
import Testing
import PerlustraCore
@testable import PerlustraApp

/// The AI's tools work through a small protocol, so they run here with no window at all.
@MainActor
@Suite("AI 工具不依赖具体窗口")
struct AIWorkspaceTests {
    private final class FakeDocument: AIDocument {
        var file: FileContext?
        var renderer: Renderer?
    }

    private final class FakeWorkspace: AIWorkspace {
        var aiDocument: AIDocument?
        var aiBrowsingFolder: URL?
        var opened: [URL] = []
        func aiOpen(_ url: URL) { opened.append(url) }
    }

    private func toolbox(_ workspace: FakeWorkspace?) -> AIToolbox {
        AIToolbox(document: workspace?.aiDocument, workspace: workspace, skills: [], allowCommands: false) { _ in false }
    }

    @Test("打开文件交给所在窗口")
    func opensThroughWorkspace() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.txt")
        try Data("hi".utf8).write(to: file)
        let workspace = FakeWorkspace()
        workspace.aiBrowsingFolder = folder
        let out = await toolbox(workspace).run(
            AIToolCall(id: "1", name: "open_file", arguments: "{\"path\":\"a.txt\"}"), AIJSON.object(["path": .string("a.txt")]))
        #expect(!out.isError)
        #expect(workspace.opened.map(\.lastPathComponent) == ["a.txt"])
    }

    @Test("AI 请求期间切换目录或同一标签的文件，读文件和编辑目标不能跟着变")
    func fixedRequestDocument() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("first.txt")
        let second = dir.appendingPathComponent("second.txt")
        try Data("first contents".utf8).write(to: first)
        try Data("second contents".utf8).write(to: second)
        let doc = FakeDocument(), workspace = FakeWorkspace()
        let old = FakeEditable(), new = FakeEditable()
        doc.file = FileContext(url: first)
        doc.renderer = old
        workspace.aiDocument = doc
        workspace.aiBrowsingFolder = dir
        let tools = toolbox(workspace)
        #expect(tools.documentTools === old)
        doc.file = FileContext(url: second)
        doc.renderer = new
        workspace.aiBrowsingFolder = dir.deletingLastPathComponent()
        #expect(tools.currentFile == first)
        #expect(tools.base == dir)
        #expect(tools.documentTools == nil)
        let output = await tools.run(AIToolCall(id: "1", name: "edit_test", arguments: "{}"), .object([:]))
        #expect(output.isError)
        #expect(new.edits == 0)
        let read = await tools.run(AIToolCall(id: "2", name: "read_file", arguments: "{}"), .object([:]))
        #expect(read.text.contains("first contents"))
        #expect(!read.text.contains("second contents"))
    }

    private final class FakeEditable: Renderer, AIDocumentTools {
        static let engineName = "Test"
        static func canHandle(_ file: FileContext) -> Bool { true }
        required init() {}
        var edits = 0
        var aiContext: String { "" }
        var aiTools: [AIToolSpec] { [AIToolSpec("edit_test", "Edit", .object([:]))] }
        func makeView(for file: FileContext, host: RenderHost) async throws -> NSView { NSView() }
        func cleanup() {}
        func aiRun(_ name: String, _ args: AIJSON) async -> AIToolOutput {
            edits += 1
            return AIToolOutput("edited")
        }
    }

    @Test("AI 查看 PDF 页码越界时报错，不能把其他页当成所请求的页")
    func invalidPDFPage() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let pdf = repo.appendingPathComponent("fixtures/docs/outline.pdf")
        #expect(throws: AIError.self) { try AIVision.load(pdf, page: 0) }
        #expect(throws: AIError.self) { try AIVision.load(pdf, page: 13) }
        #expect(throws: AIError.self) { try AIVision.load(pdf, page: Int.max) }
        let (_, size) = try AIVision.load(pdf, page: 12)
        #expect(size.width > 0 && size.height > 0)
    }

    @Test("用户指令替换默认原则，当前模型身份仍随请求提供")
    func customizedInstructions() {
        let endpoint = AIEndpoint(proto: .openAI, baseURL: URL(string: "http://127.0.0.1:1234/v1")!, model: "fixture-model")
        let baseline = AISession.systemPrompt(skills: [], endpoint: endpoint, host: "本机")
        #expect(baseline.contains(AISession.defaultInstructions))
        let custom = AISession.systemPrompt(skills: [], endpoint: endpoint, host: "本机", instructions: "  请先给结论。  ")
        #expect(custom.hasSuffix("\n\n请先给结论。"))
        #expect(custom.contains("fixture-model"))
        #expect(!custom.contains(AISession.defaultInstructions))
        #expect(AISession.systemPrompt(skills: [], endpoint: endpoint, host: "本机", instructions: "  ") == baseline)
    }

    @Test("没有窗口时报错，不会崩")
    func noWindow() async throws {
        let folder = FileManager.default.temporaryDirectory
        let name = UUID().uuidString + ".txt"
        let file = folder.appendingPathComponent(name)
        try Data("hi".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let out = await toolbox(nil).run(AIToolCall(id: "1", name: "open_file", arguments: "{}"), AIJSON.object(["path": .string(file.path)]))
        #expect(out.isError)
    }
}
