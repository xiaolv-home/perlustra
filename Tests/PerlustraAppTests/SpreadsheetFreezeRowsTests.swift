import AppKit
import Testing
@testable import PerlustraApp
import PerlustraCore

@MainActor
struct SpreadsheetFreezeRowsTests {
    @Test("读取冻结行，按活动单元格冻结，取消冻结并撤销")
    func freezeAndUndo() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("fixtures/office/report-styled.xlsx")
        let renderer = SpreadsheetRenderer()
        let host = FreezeRowsHost()
        defer { renderer.cleanup() }
        _ = try await renderer.makeView(for: FileContext(url: fixture), host: host)
        renderer.query.headerRowIndex = nil
        renderer.reloadSheet()
        #expect(renderer.gridLayout.frozenRows == 2)
        #expect(renderer.gridRowLabel(1).pinned)
        #expect(!renderer.gridRowLabel(2).pinned)

        let point = GridPoint(row: 3, col: 0)
        renderer.gridSelect([GridRect(point, point)], active: point, anchor: point)
        #expect(renderer.canFreezeRowsAboveActiveCell)
        renderer.history.groupsByEvent = false
        renderer.history.beginUndoGrouping()
        renderer.freezeRowsAboveActiveCell()
        renderer.history.endUndoGrouping()
        #expect(renderer.gridLayout.frozenRows == 3)
        #expect(renderer.dirty)

        renderer.history.beginUndoGrouping()
        renderer.unfreezeRows()
        renderer.history.endUndoGrouping()
        #expect(renderer.gridLayout.frozenRows == 0)
        #expect(!renderer.hasFrozenRows)
        renderer.history.undo()
        #expect(renderer.gridLayout.frozenRows == 3)
        #expect(renderer.hasFrozenRows)
    }
}

@MainActor
private final class FreezeRowsHost: RenderHost {
    let window: NSWindow? = nil
    var notice: Notice?
    func reportProgress(_ fraction: Double?, label: String?) {}
    func requestFallback(from renderer: Renderer, reason: String) {}
    func rendererDidUpdate() {}
    func showNotice(_ text: String, style: NoticeStyle, action: NoticeAction?) {}
    func open(_ url: URL) {}
    func openInNewTab(_ url: URL) {}
}
