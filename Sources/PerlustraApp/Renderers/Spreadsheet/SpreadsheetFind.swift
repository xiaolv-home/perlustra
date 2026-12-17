import AppKit
import PerlustraCore

private struct SpreadsheetMatches: Sendable {
    var points: [GridPoint] = []
    var keys = Set<Int>()
    var truncated = false

    static func scan(workbook: Workbook, sheet index: Int, rows: [Int], columns: Set<Int>, query: String) -> Self {
        let sheet = workbook.sheets[index]
        var matches = Self()
        for (viewRow, row) in rows.enumerated() where sheet.rows.indices.contains(row) {
            if Task.isCancelled { return matches }
            for col in sheet.rows[row].indices where columns.contains(col) {
                let value = sheet.rows[row][col]
                let key = Sheet.key(row, col)
                guard
                    sheet.formulas[key]?.localizedCaseInsensitiveContains(query) == true
                        || sheet.delimitedLiterals[key]?.localizedCaseInsensitiveContains(query) == true
                        || (!value.isEmpty
                            && (value.display.localizedCaseInsensitiveContains(query)
                                || (workbook.style(index, row, col)?.numberFormat != nil
                                    && workbook.formatted(index, row, col).text.localizedCaseInsensitiveContains(query))))
                else { continue }
                if matches.points.count == 100_000 {
                    matches.truncated = true
                    return matches
                }
                matches.points.append(GridPoint(row: viewRow, col: col))
                matches.keys.insert(key)
            }
        }
        return matches
    }
}

extension SpreadsheetRenderer {
    @discardableResult
    func goToAddress(_ input: String) -> Bool {
        endEditing(commit: true)
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let range =
            MergeRange.parse(address)
            ?? MergeRange.cellRef(address).map {
                MergeRange(r0: $0.row, c0: $0.col, r1: $0.row, c1: $0.col)
            }
        guard let range else { editNotice("请输入单元格地址或区域，如 F20 或 F20:H25"); return false }
        func row(_ sheetRow: Int) -> Int? { viewRow(ofSheetRow: sheetRow) ?? visible.firstIndex(of: sheetRow) }
        guard let start = row(range.r0), let end = row(range.r1),
            layout.position(of: range.c0) != nil, layout.position(of: range.c1) != nil
        else { editNotice("地址超出当前表格范围，或对应的行列已隐藏"); return false }
        guard end - start == range.r1 - range.r0, visible[start...end].enumerated().allSatisfy({ range.r0 + $0.offset == $0.element })
        else { editNotice("筛选或排序打断了这段区域，可先定位单个单元格"); return false }
        let first = GridPoint(row: start, col: range.c0)
        let last = GridPoint(row: end, col: range.c1)
        gridSelect([GridRect(first, last)], active: first, anchor: first)
        grid.scrollTo(row: active.row, col: active.col)
        grid.window?.makeFirstResponder(grid)
        return true
    }

    private var normalizedSearch: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    func resetSearch() {
        searchTask?.cancel()
        searchTask = nil
        matchStep = nil
        matchQuery = ""
        matchCursor = -1
        matchList = []
        matchKeys = []
        matchTruncated = false
        searchInfo = ""
    }

    func recomputeMatches() {
        if !matchQuery.isEmpty { startSearch(matchQuery, step: matchStep) }
    }

    private func startSearch(_ q: String, step: Int?) {
        resetSearch()
        grid.redrawAll()
        guard !q.isEmpty, workbook.sheets.indices.contains(sheetIndex) else { return }
        matchQuery = q
        matchStep = step
        searchInfo = "正在查找…"
        let book = workbook, index = sheetIndex, rows = visible, cols = Set(layout.cols)
        searchTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                SpreadsheetMatches.scan(workbook: book, sheet: index, rows: rows, columns: cols, query: q)
            }
            let matches = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.searchTask = nil
            self.matchList = matches.points
            self.matchKeys = matches.keys
            self.matchTruncated = matches.truncated
            self.searchInfo = matches.points.isEmpty ? "无结果" : "\(self.matchTotal) 处"
            self.grid.redrawAll()
            let step = self.matchStep
            self.matchStep = nil
            if let step, self.editor == nil, self.formulaDraft == nil { self.findNext(step) }
        }
    }

    private var matchTotal: String { "\(Fmt.number(matchList.count))\(matchTruncated ? "+" : "")" }

    func searchTextChanged() {
        guard normalizedSearch != matchQuery else { return }
        resetSearch()
        grid.redrawAll()
    }

    func runSearch(backwards: Bool = false) {
        findNext(backwards ? -1 : 1)
    }

    func findNext(_ step: Int) {
        let q = normalizedSearch
        guard !q.isEmpty else { return }
        endEditing(commit: true)
        if q != matchQuery {
            startSearch(q, step: step)
            return
        }
        if searchTask != nil {
            matchStep = step
            return
        }
        guard !matchList.isEmpty else { return }
        if matchCursor >= 0 {
            matchCursor = (matchCursor + step + matchList.count) % matchList.count
        } else if step < 0 {
            matchCursor = matchList.lastIndex { $0.row < active.row || ($0.row == active.row && $0.col <= active.col) } ?? (matchList.count - 1)
        } else {
            matchCursor = matchList.firstIndex { $0.row > active.row || ($0.row == active.row && $0.col >= active.col) } ?? 0
        }
        let p = matchList[matchCursor]
        gridSelect([GridRect(p, p)], active: p, anchor: p)
        grid.scrollTo(row: p.row, col: p.col)
        searchInfo = "\(matchCursor + 1) / \(matchTotal)"
    }
}
