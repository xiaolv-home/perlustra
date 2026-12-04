import AppKit
import SwiftUI
import PerlustraCore

/// Controls emit one property change, so editing a mixed selection preserves all its other formatting.
struct CellFormatPanel: View {
    @ObservedObject var renderer: SpreadsheetRenderer
    @State private var customCode = ""
    private var current: CellStyle { renderer.activeStyle }
    private func apply(_ change: CellFormatChange) { renderer.applyFormat(change) }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow {
                Text("字体")
                HStack {
                    Menu(current.fontName ?? "默认字体") {
                        ForEach(NSFontManager.shared.availableFontFamilies.sorted(), id: \.self) { name in Button(name) { apply(.fontName(name)) } }
                    }
                    Menu("\(Int(current.fontSize ?? 11)) 磅") {
                        ForEach([8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48], id: \.self) { size in
                            Button("\(size)") { apply(.fontSize(Double(size))) }
                        }
                    }.frame(width: 75)
                }
            }
            GridRow {
                Text("字形")
                HStack {
                    toggle("粗体", "bold", current.bold) { apply(.bold(!current.bold)) }
                    toggle("斜体", "italic", current.italic) { apply(.italic(!current.italic)) }
                    toggle("下划线", "underline", current.underline) { apply(.underline(!current.underline)) }
                    toggle("删除线", "strikethrough", current.strike) { apply(.strike(!current.strike)) }
                }
            }
            GridRow {
                Text("颜色")
                HStack {
                    colorWell("文字", color: current.fontColor ?? RGBA(r: 0, g: 0, b: 0)) { apply(.fontColor($0)) }
                    Button("自动") { apply(.fontColor(nil)) }
                    colorWell("填充", color: current.fill ?? RGBA(r: 255, g: 255, b: 255)) { apply(.fill($0)) }
                    Button("无填充") { apply(.fill(nil)) }
                }
            }
            GridRow {
                Text("对齐")
                HStack {
                    Menu(horizontalLabel) {
                        ForEach(Self.horizontal, id: \.0) { title, align in Button(title) { apply(.horizontal(align)) } }
                    }
                    Menu(verticalLabel) {
                        ForEach(Self.vertical, id: \.0) { title, align in Button(title) { apply(.vertical(align)) } }
                    }
                    toggle("自动换行", "text.line.first.and.arrowtriangle.forward", current.wrap) { apply(.wrap(!current.wrap)) }
                }
            }
            GridRow {
                Text("边框")
                HStack {
                    Button("全部") { apply(.borders([.top, .bottom, .left, .right])) }
                    Button("下边框") { apply(.borders(.bottom)) }
                    Button("无边框") { apply(.borders([])) }
                }
            }
            GridRow {
                Text("数字")
                Menu(Self.numbers.first { $0.1 == (current.numberFormat ?? "General") }?.0 ?? "自定义") {
                    ForEach(Self.numbers, id: \.0) { label, code in Button(label) { apply(.numberFormat(code)) } }
                }
            }
            GridRow {
                Text("格式代码")
                HStack {
                    TextField("例如 #,##0.00", text: $customCode).onSubmit { applyCode() }
                    Button("应用") { applyCode() }.disabled(!validCode)
                }
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Button("清除所选单元格的格式") { apply(.clear) }
            }
        }
        .padding(14).frame(width: 350).controlSize(.small)
        .onAppear { customCode = current.numberFormat ?? "General" }
        .onChange(of: current.numberFormat) { _, code in customCode = code ?? "General" }
        .accessibilityLabel("单元格格式")
    }

    private var validCode: Bool { !customCode.isEmpty && customCode.utf16.count <= 255 }
    private func applyCode() { if validCode { apply(.numberFormat(customCode)) } }
    private static let horizontal: [(String, HAlign)] = [("常规对齐", .general), ("左对齐", .left), ("水平居中", .center), ("右对齐", .right), ("两端对齐", .justify)]
    private static let vertical: [(String, VAlign)] = [("顶端对齐", .top), ("垂直居中", .center), ("底端对齐", .bottom)]
    private var horizontalLabel: String { Self.horizontal.first { $0.1 == current.hAlign }?.0 ?? "常规对齐" }
    private var verticalLabel: String { Self.vertical.first { $0.1 == current.vAlign }?.0 ?? "底端对齐" }
    private static let numbers = [
        ("常规", "General"), ("整数", "0"), ("两位小数", "0.00"), ("千分位", "#,##0.00"), ("货币", "\"¥\"#,##0.00"),
        ("百分比", "0.00%"), ("日期", "yyyy-mm-dd"), ("时间", "hh:mm:ss"), ("日期和时间", "yyyy-mm-dd hh:mm"),
        ("科学计数", "0.00E+00"), ("文本", "@"),
    ]

    private func toggle(_ label: String, _ symbol: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { _ in action() })) { Image(systemName: symbol).accessibilityLabel(label) }
            .toggleStyle(.button).help(label)
    }

    private func colorWell(_ title: String, color: RGBA, update: @escaping (RGBA) -> Void) -> some View {
        ColorPicker(
            title,
            selection: Binding(
                get: { Color(nsColor: SpreadsheetRenderer.color(color)) },
                set: { selected in
                    guard let rgb = NSColor(selected).usingColorSpace(.sRGB) else { return }
                    func byte(_ component: CGFloat) -> UInt8 { UInt8(clamping: Int((component * 255).rounded())) }
                    update(RGBA(r: byte(rgb.redComponent), g: byte(rgb.greenComponent), b: byte(rgb.blueComponent)))
                }), supportsOpacity: false
        ).fixedSize()
    }
}
