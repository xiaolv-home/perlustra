import Foundation
import Testing

@testable import PerlustraApp

@Suite struct HomePageTests {
    /// The canvas draws only while something moves, so every motion has to end.
    @Test func springComesToRest() {
        var spring = SpringValue(SIMD2(0, 0))
        spring.target = SIMD2(400, -120)
        #expect(!spring.isSettled(within: 0.02))
        var frames = 0
        while !spring.isSettled(within: 0.02) && frames < 1000 {
            spring.step(by: 1.0 / 60, stiffness: 8)
            frames += 1
        }
        #expect(frames < 300)
    }

    @Test func springNeverOvershootsFromRest() {
        var spring = SpringValue(SIMD2(0, 0))
        spring.target = SIMD2(100, 0)
        for _ in 0..<600 {
            spring.step(by: 1.0 / 20, stiffness: 24)
            #expect(spring.value.x <= 100.001)
        }
    }

    @Test func perlustraRestsOnTheLinesAndClearOfTheTitle() {
        for (width, height, title) in [(Float(1000), Float(291), Float(310)), (1500, 480, 460), (604, 280, 240)] {
            let layout = GuillocheLayout(width: width, height: height, titleEnd: title)
            #expect(layout.lensRest.x - layout.lensRadius > title)
            #expect(layout.lensRest.x + layout.lensRadius < width)
            #expect(layout.lensRest.y > 0 && layout.lensRest.y < height)
        }
    }

    @Test func pointerCannotPushThePerlustraOutOfTheCanvas() {
        let layout = GuillocheLayout(width: 1000, height: 291, titleEnd: 310)
        let corner = layout.lensPosition(forPointer: SIMD2(5000, -300))
        #expect(corner.x + layout.lensRadius < 1000)
        #expect(corner.y - layout.lensRadius > 0)
        let left = layout.lensPosition(forPointer: SIMD2(0, 150))
        #expect(left.x >= layout.reachStart)
    }

    @Test func wideHomeUsesSpaceForLargerCardsAndMoreColumns() {
        let normal = HomeLayout(width: 1200, height: 800)
        let wide = HomeLayout(width: 2200, height: 1200)
        let ultrawide = HomeLayout(width: 3400, height: 1250)

        #expect(normal.contentWidth == 1120)
        #expect(normal.scale == 1)
        #expect(wide.contentWidth >= 1750)
        #expect(wide.margin < 260)
        #expect(wide.scale > normal.scale)
        #expect(wide.titleSize > normal.titleSize)
        #expect(wide.columns > normal.columns)
        #expect(wide.cardWidth > normal.cardWidth)
        #expect(wide.rows >= 2)
        #expect(ultrawide.contentWidth == 2000)
        #expect(ultrawide.scale == 1.32)
        #expect(abs(HomeLayout(width: 760, height: 800).titleSize - HomeLayout(width: 761, height: 800).titleSize) < 1)

        let wideArt = GuillocheLayout(width: Float(wide.width), height: Float(wide.heroHeight), titleEnd: Float(wide.titleEnd))
        let normalArt = GuillocheLayout(width: Float(normal.width), height: Float(normal.heroHeight), titleEnd: Float(normal.titleEnd))
        let oldPointerTarget = wideArt.lensPosition(forPointer: SIMD2(Float(wide.width), 160))
        let resizedTarget = normalArt.lensPosition(forPointer: oldPointerTarget)
        #expect(resizedTarget.x + normalArt.lensRadius < Float(normal.width))
    }

    @Test func compactHomeFitsOneColumnAndKeepsGeometryValid() {
        for width in [CGFloat(0), 200, 320, 480, 600, 800, 1200, 2200, 3400] {
            for height in [CGFloat(380), 800, 1300] {
                let layout = HomeLayout(width: width, height: height)
                #expect(layout.columns >= 1)
                #expect(layout.rows >= 1)
                #expect(layout.cardWidth >= 0)
                #expect(layout.contentWidth <= width)
                #expect(layout.margin >= 0)
                #expect(abs(layout.cardWidth * CGFloat(layout.columns) + layout.cardGap * CGFloat(layout.columns - 1) - layout.contentWidth) < 0.01)
                #expect((1...4).contains(layout.formatColumns))
                if layout.showsArtwork {
                    let art = GuillocheLayout(width: Float(width), height: Float(layout.heroHeight), titleEnd: Float(layout.titleEnd))
                    #expect(art.lensRest.x - art.lensRadius > Float(layout.titleEnd))
                    #expect(art.lensPosition(forPointer: SIMD2(0, 0)).x - art.lensRadius >= Float(layout.titleEnd))
                }
            }
        }
        let narrow = HomeLayout(width: 320, height: 800)
        #expect(narrow.columns == 1)
        #expect(narrow.compactHeader)
        #expect(!narrow.showsArtwork)
    }

    /// Opening a file has to put it on the start page's list, and taking it off has to stick.
    @MainActor
    @Test func openedFileIsListedUntilRemoved() {
        let url = URL(fileURLWithPath: "/private/tmp/perlustra-tests/opened-\(UUID().uuidString).md")
        RecentFiles.add(url)
        #expect(RecentFiles.listed().first == url)
        RecentFiles.remove(url)
        #expect(!RecentFiles.listed().contains(url))
    }

    @Test func filterNeedsEveryWordInNameOrFolder() {
        let files = ["/a/工作/周报.xlsx", "/a/工作/月报.pdf", "/b/Photos/IMG.HEIC"].map { RecentFile(url: URL(fileURLWithPath: $0), modified: nil) }
        #expect(RecentFiles.matching(files, query: "").count == 3)
        #expect(RecentFiles.matching(files, query: "  ").count == 3)
        #expect(RecentFiles.matching(files, query: "工作").count == 2)
        #expect(RecentFiles.matching(files, query: "工作 周报").map(\.name) == ["周报.xlsx"])
        #expect(RecentFiles.matching(files, query: "img").map(\.name) == ["IMG.HEIC"])
        #expect(RecentFiles.matching(files, query: "没有").isEmpty)
    }

    @Test func timeLabelIsAsShortAsItCanBe() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 5) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }
        let now = at(2026, 11, 6, 15, 0)
        #expect(RecentFile.timeLabel(at(2026, 11, 6), now: now, calendar: calendar) == "今天 09:05")
        #expect(RecentFile.timeLabel(at(2026, 11, 5), now: now, calendar: calendar) == "昨天 09:05")
        #expect(RecentFile.timeLabel(at(2026, 3, 2), now: now, calendar: calendar) == "3月2日")
        #expect(RecentFile.timeLabel(at(2025, 12, 31), now: now, calendar: calendar) == "2025年12月31日")
    }
}
