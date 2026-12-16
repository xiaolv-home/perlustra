import PerlustraCore

extension SpreadsheetRenderer {
    func gridSelectionTrackingEnded() {
        guard isLargeSelection(statisticRanges()) else { return }
        updateStatistics(tracking: false)
        host?.rendererDidUpdate()
    }

    func cancelStatistics() {
        statsJob?.cancel()
        statsJob = nil
        statsGeneration &+= 1
    }

    func updateStatistics(tracking: Bool) {
        cancelStatistics()
        statsLimited = false
        let ranges = statisticRanges()
        let large = isLargeSelection(ranges)
        if large {
            stats = SelectionStats()
            if tracking { return }
        }
        let input = SelectionSnapshot(sheet: sheet, columns: layout.cols, visible: visible, merges: visibleMerges, ranges: ranges)
        guard large else {
            stats = input.calculate()?.stats ?? SelectionStats()
            return
        }
        let generation = statsGeneration
        statsJob = Task.detached(priority: .userInitiated) { [weak self] in
            guard let result = input.calculate(), !Task.isCancelled else { return }
            await self?.publishStatistics(result, generation: generation)
        }
    }

    private func publishStatistics(_ result: StatisticsResult, generation: Int) {
        guard generation == statsGeneration else { return }
        statsJob = nil
        stats = result.stats
        statsLimited = result.limited
        host?.rendererDidUpdate()
    }

    private func statisticRanges() -> [StatisticRange] {
        // A selected merged area counts as the one cell it shows.
        let counted = rects.count == 1 && mergeArea(row: active.row, col: active.col)?.area == rects[0] ? [GridRect(active, active)] : rects
        return counted.map { rect in
            StatisticRange(
                rect: rect, rows: (rect.r0..<(rect.r1 + 1)).clamped(to: visible.indices),
                columns: layout.columnPositions(from: rect.c0, through: rect.c1))
        }
    }

    private func isLargeSelection(_ ranges: [StatisticRange]) -> Bool {
        // Keep live summaries for small selections. A full column can contain up to one
        // million cells, so scanning it on every mouse move would stall drag and autoscroll.
        ranges.reduce(0) { $0 + $1.rows.count * $1.columns.count } > 10_000
    }

}

private struct StatisticRange: Sendable {
    let rect: GridRect
    let rows: Range<Int>
    let columns: Range<Int>
}

private struct StatisticsResult: Sendable {
    var stats = SelectionStats()
    var limited = false
}

/// Value snapshots keep the worker independent of AppKit, sorting and later edits.
private struct SelectionSnapshot: Sendable {
    let sheet: Sheet
    let columns: [Int]
    let visible: [Int]
    let merges: MergeIndex
    let ranges: [StatisticRange]

    func calculate() -> StatisticsResult? {
        var result = StatisticsResult()
        // A single bit per selected cell in sparse blocks, only for disjoint/multi-range selections.
        var seen: [Int: UInt64] = [:]
        let multiple = ranges.count > 1
        for range in ranges where !range.columns.isEmpty {
            let skipPartial = !merges.entries.isEmpty && range.rect.kind != .cells
            for viewRow in range.rows {
                if Task.isCancelled { return nil }
                let row = visible[viewRow]
                let values = sheet.rows.indices.contains(row) ? sheet.rows[row] : []
                for i in range.columns {
                    let col = columns[i]
                    if skipPartial, let merge = merges.at(row: viewRow, col: col), !range.rect.contains(merge.area) { continue }
                    if multiple {
                        let index = viewRow * columns.count + i
                        let bit = UInt64(1) << (index & 63)
                        if (seen[index >> 6, default: 0] & bit) != 0 { continue }
                        seen[index >> 6, default: 0] |= bit
                    }
                    if result.stats.cells == 2_000_000 { result.limited = true; return result }
                    result.stats.append(col < values.count ? values[col] : .empty)
                }
            }
        }
        return result
    }
}
