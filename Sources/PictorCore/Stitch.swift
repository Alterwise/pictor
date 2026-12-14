import Foundation

/// 长图里的一段：从第 frame 帧（按送进来的顺序编号，从 0 开始）取 rows 这几行。
public struct StitchSegment: Equatable, Sendable {
    public var frame: Int
    public var rows: Range<Int>

    public init(frame: Int, rows: Range<Int>) {
        self.frame = frame
        self.rows = rows
    }
}

/// 拼接方案：按顺序把各段接起来就是长图。
public struct StitchPlan: Equatable, Sendable {
    public var segments: [StitchSegment]
    public var height: Int { segments.reduce(0) { $0 + $1.rows.count } }
}

/// 滚动长截图的拼接：每帧给一串行指纹（每行一个数，纯色的行给 0），算出和上一张用上的帧差了几行，
/// 把滚出来的新内容接到下面。顶上、底下固定不动的栏（吸顶导航、底部输入框）只保留一次。
/// 对不上（滚太快、两帧没有重叠）时不拼，报 mismatch，等用户滚回能接上的地方。
public struct ScrollStitcher: Sendable {
    public enum Result: Equatable, Sendable {
        case first
        case appended(rows: Int)
        case unchanged
        case mismatch
        case reachedLimit
    }

    public let frameHeight: Int
    public let maxHeight: Int
    /// 顶上、底下固定不动的行数（第一次滚动时定下来）。
    public private(set) var header = 0
    public private(set) var footer = 0
    /// 最近一张用上的帧的编号（底栏从它取）。
    public private(set) var referenceIndex = -1

    private var body: [StitchSegment] = []
    private var reference: [UInt64] = []
    private var nextIndex = 0
    private var calibrated = false

    public init(frameHeight: Int, maxHeight: Int = 30_000) {
        self.frameHeight = frameHeight
        self.maxHeight = maxHeight
    }

    public var plan: StitchPlan {
        var segments = body
        if footer > 0, referenceIndex >= 0 {
            segments.append(StitchSegment(frame: referenceIndex, rows: (frameHeight - footer)..<frameHeight))
        }
        return StitchPlan(segments: segments)
    }

    public var height: Int { plan.height }

    /// 送进一帧。返回这一帧有没有用上。
    public mutating func add(_ rows: [UInt64]) -> Result {
        let index = nextIndex
        nextIndex += 1
        guard rows.count == frameHeight else { return .mismatch }
        guard referenceIndex >= 0 else {
            reference = rows
            referenceIndex = index
            body = [StitchSegment(frame: index, rows: 0..<frameHeight)]
            return .first
        }
        let (top, bottom) = calibrated ? (header, footer) : Self.fixedBands(reference, rows)
        if top + bottom >= frameHeight { return .unchanged }
        guard let shift = Self.shift(from: reference, to: rows, top: top, bottom: bottom) else { return .mismatch }
        if shift == 0 { return .unchanged }
        if height + shift > maxHeight { return .reachedLimit }
        if !calibrated {
            header = top
            footer = bottom
            calibrated = true
            body[0].rows = 0..<(frameHeight - footer)
        }
        body.append(StitchSegment(frame: index, rows: (frameHeight - footer - shift)..<(frameHeight - footer)))
        reference = rows
        referenceIndex = index
        return .appended(rows: shift)
    }

    /// 两帧顶上、底下各有几行完全一样。
    static func fixedBands(_ a: [UInt64], _ b: [UInt64]) -> (Int, Int) {
        var top = 0
        while top < a.count, a[top] == b[top] { top += 1 }
        var bottom = 0
        while bottom < a.count - top, a[a.count - 1 - bottom] == b[b.count - 1 - bottom] { bottom += 1 }
        return (top, bottom)
    }

    /// 中间那段往上滚了几行：新帧第 i 行等于旧帧第 i + shift 行。从小到大找第一个对得上的位移；
    /// 纯色行（0）两边都是时不算数，只看有内容的行；对得上要求重叠够长、有内容的行几乎全一样。
    static func shift(from a: [UInt64], to b: [UInt64], top: Int, bottom: Int) -> Int? {
        let old = Array(a[top..<(a.count - bottom)])
        let new = Array(b[top..<(b.count - bottom)])
        let length = old.count
        let minOverlap = max(4, length / 10)
        guard length > minOverlap else { return nil }
        for shift in 0...(length - minOverlap) {
            var informative = 0, mismatches = 0
            for i in 0..<(length - shift) {
                let x = new[i], y = old[i + shift]
                if x == 0 && y == 0 { continue }
                informative += 1
                if x != y { mismatches += 1 }
            }
            let enough = informative >= max(3, min(8, (length - shift) / 4))
            if enough, Double(mismatches) <= Double(informative) * 0.02 { return shift }
        }
        return nil
    }
}
