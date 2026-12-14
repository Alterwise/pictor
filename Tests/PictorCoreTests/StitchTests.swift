import PictorCore
import Testing

/// 人工构造的帧：一张「长页面」每行一个不同的指纹，屏幕上看到的是从 offset 开始的一段，
/// 可选顶上、底下各有几行固定不动的栏。
private struct FakePage {
    let body: [UInt64]
    let header: [UInt64]
    let footer: [UInt64]
    let visibleBody: Int

    init(length: Int, visibleBody: Int, header: Int = 0, footer: Int = 0) {
        body = (0..<length).map { UInt64(1000 + $0) }
        self.header = (0..<header).map { UInt64(10 + $0) }
        self.footer = (0..<footer).map { UInt64(500 + $0) }
        self.visibleBody = visibleBody
    }

    func frame(at offset: Int) -> [UInt64] {
        header + Array(body[offset..<(offset + visibleBody)]) + footer
    }

    /// 从开头滚到 offset 之后，应该拼出来的长图。
    func expected(through offset: Int) -> [UInt64] {
        header + Array(body[0..<(offset + visibleBody)]) + footer
    }
}

private func rows(_ plan: StitchPlan, frames: [[UInt64]]) -> [UInt64] {
    plan.segments.flatMap { Array(frames[$0.frame][$0.rows]) }
}

struct ScrollStitcherTests {
    @Test func knownShiftsAreStitchedInOrder() {
        let page = FakePage(length: 400, visibleBody: 100)
        var stitcher = ScrollStitcher(frameHeight: 100)
        let offsets = [0, 30, 55, 100, 160]
        var frames: [[UInt64]] = []
        var results: [ScrollStitcher.Result] = []
        for offset in offsets {
            frames.append(page.frame(at: offset))
            results.append(stitcher.add(frames.last!))
        }
        #expect(results == [.first, .appended(rows: 30), .appended(rows: 25), .appended(rows: 45), .appended(rows: 60)])
        #expect(stitcher.height == 260)
        #expect(rows(stitcher.plan, frames: frames) == page.expected(through: 160))
    }

    @Test func fixedHeaderAndFooterAppearOnce() {
        let page = FakePage(length: 300, visibleBody: 80, header: 12, footer: 8)
        var stitcher = ScrollStitcher(frameHeight: 100)
        var frames: [[UInt64]] = []
        for offset in [0, 20, 50, 90] {
            frames.append(page.frame(at: offset))
            _ = stitcher.add(frames.last!)
        }
        #expect(stitcher.header == 12)
        #expect(stitcher.footer == 8)
        #expect(stitcher.height == 12 + 170 + 8)
        #expect(rows(stitcher.plan, frames: frames) == page.expected(through: 90))
    }

    @Test func headerWithAChangingBandStillStitches() {
        // 顶栏 12 行里第 3～5 行在两帧之间变了（比如窗口标题栏从不活跃变成活跃），中间内容照样能对上。
        let page = FakePage(length: 300, visibleBody: 80, header: 12, footer: 8)
        var stitcher = ScrollStitcher(frameHeight: 100)
        var first = page.frame(at: 0)
        for i in 3...5 { first[i] = UInt64(900 + i) }
        var frames = [first]
        _ = stitcher.add(first)
        frames.append(page.frame(at: 25))
        #expect(stitcher.add(frames[1]) == .appended(rows: 25))
        frames.append(page.frame(at: 60))
        #expect(stitcher.add(frames[2]) == .appended(rows: 35))
        #expect(stitcher.footer == 8)
        var expected = page.expected(through: 60)
        for i in 3...5 { expected[i] = UInt64(900 + i) }
        #expect(rows(stitcher.plan, frames: frames) == expected)
    }

    @Test func tinyChangeCountsAsUnchanged() {
        // 只有一行变了（光标闪烁）：不算滚动，也不报对不上。
        let page = FakePage(length: 200, visibleBody: 100)
        var stitcher = ScrollStitcher(frameHeight: 100)
        _ = stitcher.add(page.frame(at: 0))
        var blink = page.frame(at: 0)
        blink[50] = 7
        #expect(stitcher.add(blink) == .unchanged)
    }

    @Test func sameFrameAddsNothing() {
        let page = FakePage(length: 200, visibleBody: 100)
        var stitcher = ScrollStitcher(frameHeight: 100)
        _ = stitcher.add(page.frame(at: 0))
        #expect(stitcher.add(page.frame(at: 0)) == .unchanged)
        #expect(stitcher.height == 100)
    }

    @Test func jumpBiggerThanTheViewIsAMismatch() {
        let page = FakePage(length: 400, visibleBody: 100)
        var stitcher = ScrollStitcher(frameHeight: 100)
        var frames = [page.frame(at: 0)]
        _ = stitcher.add(frames[0])
        // 一下滚了 150 行，两帧没有重叠：报「对不上」，不拼。
        #expect(stitcher.add(page.frame(at: 150)) == .mismatch)
        #expect(stitcher.height == 100)
        // 滚回能接上的位置后继续拼，结果仍然正确。
        frames.append(page.frame(at: 0))
        frames.append(page.frame(at: 60))
        #expect(stitcher.add(frames[2]) == .appended(rows: 60))
        let plan = stitcher.plan
        #expect(plan.segments.allSatisfy { $0.frame != 1 })
        #expect(rows(plan, frames: frames) == page.expected(through: 60))
    }

    @Test func blankRowsDoNotDecideTheShift() {
        // 中间一大段纯色（指纹 0）：只靠有内容的行定位移。
        var body = (0..<300).map { UInt64(1000 + $0) }
        for i in 40..<90 { body[i] = 0 }
        let frame = { (offset: Int) in Array(body[offset..<(offset + 100)]) }
        var stitcher = ScrollStitcher(frameHeight: 100)
        var frames = [frame(0)]
        _ = stitcher.add(frames[0])
        frames.append(frame(35))
        #expect(stitcher.add(frames[1]) == .appended(rows: 35))
        #expect(rows(stitcher.plan, frames: frames) == Array(body[0..<135]))
    }

    @Test func stopsGrowingAtTheLimit() {
        let page = FakePage(length: 400, visibleBody: 100)
        var stitcher = ScrollStitcher(frameHeight: 100, maxHeight: 150)
        _ = stitcher.add(page.frame(at: 0))
        #expect(stitcher.add(page.frame(at: 30)) == .appended(rows: 30))
        #expect(stitcher.add(page.frame(at: 80)) == .reachedLimit)
        #expect(stitcher.height == 130)
    }
}
