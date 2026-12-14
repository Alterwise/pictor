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
        guard let match = Self.match(from: reference, to: rows) else { return .mismatch }
        guard case let .moved(shift, top, bottom) = match else { return .unchanged }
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

    enum Match: Equatable {
        case unchanged
        /// 往上滚了 shift 行；top 是第一行在动的内容的位置（上面是固定的顶栏），bottom 是底下固定不动的行数。
        case moved(shift: Int, top: Int, bottom: Int)
    }

    /// 两帧比较：底下从下往上数一模一样的行当底栏；其余部分只看「同一位置变了」的行，
    /// 找让这些行和旧帧往下错开 shift 行后对上最多的位移。顶栏里有几行在变（窗口标题栏变色、时钟）也不影响。
    /// 纯色行（0）两边都是时不算数。变的行太少（光标闪烁）算没变；找不到够多、够准的位移返回 nil（对不上）。
    static func match(from a: [UInt64], to b: [UInt64]) -> Match? {
        let n = a.count
        var bottom = 0
        while bottom < n, a[n - 1 - bottom] == b[n - 1 - bottom] { bottom += 1 }
        if bottom == n { return .unchanged }
        let limit = n - bottom
        let changed = (0..<limit).filter { a[$0] != b[$0] }.count
        if changed <= max(2, limit / 50) { return .unchanged }
        let minOverlap = max(4, limit / 10)
        guard limit > minOverlap else { return nil }
        var best: (shift: Int, matches: Int)?
        for shift in 1...(limit - minOverlap) {
            var informative = 0, matches = 0
            for i in 0..<(limit - shift) where a[i] != b[i] {
                let x = b[i], y = a[i + shift]
                if x == 0 && y == 0 { continue }
                informative += 1
                if x == y { matches += 1 }
            }
            guard matches >= max(3, min(8, (limit - shift) / 4)), Double(matches) >= Double(informative) * 0.8 else { continue }
            if best == nil || matches > best!.matches { best = (shift, matches) }
        }
        guard let best else { return nil }
        let top = (0..<(limit - best.shift)).first { a[$0] != b[$0] && b[$0] != 0 && b[$0] == a[$0 + best.shift] } ?? 0
        return .moved(shift: best.shift, top: top, bottom: bottom)
    }
}
