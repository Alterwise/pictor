import Foundation

/// 用新版替换正在用的 .app，换不成就恢复原样。
struct BundleSwap {
    /// 改名。测试里换成会失败的版本。
    var rename: (_ from: String, _ to: String, _ flags: UInt32) -> Int32 = { from, to, flags in
        renamex_np(from, to, flags) == 0 ? 0 : errno
    }

    /// 把 staged 换到 target 的位置。成功后旧版在 staged 原来的位置，留着回退用。
    /// 换完再用 verify 查一遍，不对就换回去。抛 restoreFailed 时旧版没能回到原位，还在 staged 旁边，不能删。
    func install(_ staged: URL, over target: URL, verify: (URL) throws -> Void) throws {
        try exchange(staged, target)
        do {
            try verify(target)
        } catch {
            guard (try? exchange(staged, target)) != nil else { throw UpdateError.restoreFailed }
            throw error
        }
    }

    /// 两个 .app 互换位置。APFS 上是一步完成的，中间断电也不会缺一个；
    /// 别的磁盘格式没有这个功能，分三步改名，哪步失败就把前面的改回去。
    func exchange(_ staged: URL, _ target: URL) throws {
        let result = rename(staged.path, target.path, UInt32(RENAME_SWAP))
        if result == 0 { return }
        guard result == ENOTSUP || result == EINVAL else { throw UpdateError.replaceFailed }

        let parked = Self.parked(for: staged).path
        guard rename(target.path, parked, 0) == 0 else { throw UpdateError.replaceFailed }
        guard rename(staged.path, target.path, 0) == 0 else {
            throw rename(parked, target.path, 0) == 0 ? UpdateError.replaceFailed : UpdateError.restoreFailed
        }
        guard rename(parked, staged.path, 0) == 0 else {
            // 旧版挪不到回退的位置：新版撤下来，旧版放回去。
            let restored = rename(target.path, staged.path, 0) == 0 && rename(parked, target.path, 0) == 0
            throw restored ? UpdateError.replaceFailed : UpdateError.restoreFailed
        }
    }

    /// 三步改名时，旧版先挪到这里。名字是固定的，中途被打断了也找得到。
    private static func parked(for staged: URL) -> URL { staged.appendingPathExtension("previous") }

    /// 三步改名做到一半，进程被强制退出了：App 的位置空着就把旧版放回去，新版已经放好了就把旧版挪到回退的位置。
    func recover(_ staged: URL, _ target: URL) {
        let parked = Self.parked(for: staged).path, files = FileManager.default
        guard files.fileExists(atPath: parked) else { return }
        for place in [target.path, staged.path] where !files.fileExists(atPath: place) {
            _ = rename(parked, place, 0)
            return
        }
    }

    /// 能不能原地替换：不在只读磁盘上（直接从 DMG 打开），没有被系统挪到随机位置运行
    /// （刚下载没移动过就打开，App Translocation），并且当前用户有写权限。
    static func canReplace(_ app: URL) -> Bool {
        let values = try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey, .isSymbolicLinkKey])
        guard let values, values.volumeIsReadOnly != true, values.isSymbolicLink != true,
              !app.path.contains("/AppTranslocation/") else { return false }
        return [app.deletingLastPathComponent(), app, app.appending(path: "Contents")]
            .allSatisfy { access($0.path, W_OK) == 0 }
    }
}
