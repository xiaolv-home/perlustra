import SwiftUI

struct MarkdownControls: View {
    @ObservedObject var r: MarkdownRenderer

    private var showsSource: Binding<Int> {
        Binding(get: { r.mode == r.sourceMode ? 1 : 0 }, set: { r.mode = $0 == 1 ? r.sourceMode : r.documentMode })
    }

    var body: some View {
        HStack(spacing: 4) {
            LensSegment(options: ["文档", "源码"], selection: showsSource)
            if r.mode == MarkdownRenderer.writeMode {
                LensButton(symbol: "list.bullet.indent", help: "大纲（⌃⌘1）", active: r.outline) { r.toggleOutline() }
            }
            LensButton(symbol: "magnifyingglass", help: "查找（⌘F）") { r.showFind() }
            Menu {
                Button("导出为 Word（.docx）…") { r.export(as: "docx") }
                Button("导出为 PDF…") { r.export(as: "pdf") }
                Button("导出为网页（.html）…") { r.export(as: "html") }
            } label: {
                Image(systemName: "square.and.arrow.up").font(.system(size: 12, weight: .medium))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("导出")
        }
        .fixedSize()
    }
}
