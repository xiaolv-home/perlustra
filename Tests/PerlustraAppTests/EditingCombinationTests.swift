import AppKit
import Testing
@testable import PerlustraApp

@MainActor
@Suite("编辑组合操作")
struct EditingCombinationTests {
    @Test("源码首次加载时暂时关闭输入，且不会使用另一个编辑器的撤销记录")
    func sourceLoadingAndUndo() async throws {
        let renderer = WebDocumentRenderer()
        renderer.editableSource = true
        renderer.sourceText = "完整原文\n"
        renderer.buildShell(nil)
        renderer.mode = renderer.sourceMode
        let code = try #require(renderer.code)
        defer { renderer.cleanupWeb() }
        #expect(!code.textView.isEditable)
        for _ in 0..<80 where !renderer.sourceIsFilled {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(renderer.sourceIsFilled)
        #expect(code.textView.string == "完整原文\n")
        #expect(code.textView.isEditable)
        let other = CodeView()
        other.makeEditable(language: "markdown")
        await other.setText("另一页", language: "markdown", highlight: false)
        #expect(code.textView.undoManager === code.editHistory)
        #expect(other.textView.undoManager === other.editHistory)
        #expect(code.editHistory !== other.editHistory)
    }

    @Test("查找请求乱序完成或切换编辑器时，只显示当前请求结果")
    func latestFindResult() async throws {
        let bar = WebFindBar(frame: .zero)
        let first = SlowFindDriver(), second = SlowFindDriver()
        bar.driver = first
        bar.debugSet(find: "slow", replace: "")
        bar.next()
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<300 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(condition())
        }
        defer { first.finishAll(); second.finishAll() }
        try await waitFor { first.queries.count == 1 }
        bar.debugSet(find: "fast", replace: "")
        bar.next()
        try await waitFor { first.queries.count == 2 }
        first.finish("fast")
        try await waitFor { bar.debugStatus == "1 / 2" }
        first.finish("slow")
        try await waitFor { first.completed.count == 2 }
        #expect(first.queries == ["slow", "fast"])
        #expect(bar.debugStatus == "1 / 2")
        bar.debugSet(find: "slow", replace: "")
        bar.next()
        try await waitFor { first.queries.count == 3 }
        bar.driver = second
        bar.debugSet(find: "fast", replace: "")
        bar.next()
        try await waitFor { second.queries.count == 1 }
        second.finish("fast")
        try await waitFor { second.completed.count == 1 }
        first.finish("slow")
        try await waitFor { first.completed.count == 3 }
        #expect(second.queries == ["fast"])
        #expect(bar.debugStatus == "1 / 2")
    }
}

@MainActor
private final class SlowFindDriver: WebFindDriver {
    var queries: [String] = []
    var completed: [String] = []
    private var pending: [String: CheckedContinuation<(current: Int, total: Int), Never>] = [:]
    func search(_ query: String, step: Int) async -> (current: Int, total: Int) {
        let result = await withCheckedContinuation {
            pending[query] = $0
            queries.append(query)
        }
        completed.append(query)
        return result
    }

    func finish(_ query: String) {
        pending.removeValue(forKey: query)?.resume(returning: (1, query == "slow" ? 7 : 2))
    }

    func finishAll() {
        for query in Array(pending.keys) { finish(query) }
    }
    func replaceCurrent(_ query: String, with replacement: String) async -> (current: Int, total: Int) { (0, 0) }
    func replaceAll(_ query: String, with replacement: String) async -> Int { 0 }
    func endSearch() {}
}
