import AppKit
import PictorCore
import SwiftUI

/// 截图历史窗口：缩略图网格，新的在前；顶上搜索框按图里的文字搜。
@MainActor
final class HistoryWindowController {
    private let store: HistoryStore
    private var window: NSWindow?
    var onCopy: ((URL) -> Void)?
    var onPin: ((URL) -> Void)?
    var onEdit: ((URL) -> Void)?
    var onCompare: ((URL, URL) -> Void)?

    init(store: HistoryStore) {
        self.store = store
    }

    func show() {
        store.refresh()
        if window == nil {
            let actions = HistoryActions(copy: { [weak self] in self?.onCopy?($0) },
                                         pin: { [weak self] in self?.onPin?($0) },
                                         edit: { [weak self] in self?.onEdit?($0) },
                                         compare: { [weak self] in self?.onCompare?($0, $1) })
            let host = NSHostingView(rootView: HistoryView(store: store, actions: actions))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = L10n.text("history.title")
            window.contentView = host
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("PictorHistory")
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func languageChanged() {
        guard let window else { return }
        let visible = window.isVisible
        window.close()
        self.window = nil
        if visible { show() }
    }
}

struct HistoryActions {
    let copy: (URL) -> Void
    let pin: (URL) -> Void
    let edit: (URL) -> Void
    let compare: (URL, URL) -> Void
}

struct HistoryView: View {
    let store: HistoryStore
    let actions: HistoryActions
    @State private var query = ""
    @State private var selection: Set<String> = []

    private var names: [String] { store.search(query) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L10n.text("history.search"), text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor)))
                if store.pendingCount > 0 {
                    ProgressView().controlSize(.small)
                    Text(L10n.format("history.indexing", store.pendingCount)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.open(store.folder)
                } label: {
                    Label(L10n.text("history.openFolder"), systemImage: "folder")
                }
            }
            .padding(12)
            Divider()
            if names.isEmpty {
                ContentUnavailableView(query.isEmpty ? L10n.text("history.empty") : L10n.text("history.noMatch"),
                                       systemImage: query.isEmpty ? "photo.on.rectangle" : "magnifyingglass")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 14)], spacing: 14) {
                        ForEach(names, id: \.self) { name in
                            HistoryCell(store: store, name: name, selected: selection.contains(name))
                                .onTapGesture(count: 2) { actions.edit(store.url(for: name)) }
                                .onTapGesture { select(name) }
                                .contextMenu { menu(for: name) }
                        }
                    }
                    .padding(14)
                }
            }
            Divider()
            HStack {
                Text(selection.isEmpty ? L10n.format("history.count", names.count)
                                       : L10n.format("history.selected", selection.count))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                let single = selection.count == 1 ? selection.first : nil
                Button(L10n.text("history.copy")) { single.map { actions.copy(store.url(for: $0)) } }.disabled(single == nil)
                Button(L10n.text("history.pin")) { single.map { actions.pin(store.url(for: $0)) } }.disabled(single == nil)
                Button(L10n.text("history.edit")) { single.map { actions.edit(store.url(for: $0)) } }.disabled(single == nil)
                Button(L10n.text("history.compare")) {
                    let pair = selection.sorted()
                    if pair.count == 2 { actions.compare(store.url(for: pair[0]), store.url(for: pair[1])) }
                }
                .disabled(selection.count != 2)
                .help(L10n.text("history.compareHint"))
                Button(L10n.text("history.reveal")) {
                    NSWorkspace.shared.activateFileViewerSelecting(selection.map { store.url(for: $0) })
                }
                .disabled(selection.isEmpty)
                Button(L10n.text("history.trash"), role: .destructive) { trash(Array(selection)) }.disabled(selection.isEmpty)
            }
            .padding(12)
        }
        .frame(minWidth: 560, minHeight: 360)
    }

    private func select(_ name: String) {
        if NSEvent.modifierFlags.contains(.command) {
            if selection.contains(name) { selection.remove(name) } else { selection.insert(name) }
        } else {
            selection = [name]
        }
    }

    @ViewBuilder private func menu(for name: String) -> some View {
        let url = store.url(for: name)
        Button(L10n.text("history.copy")) { actions.copy(url) }
        Button(L10n.text("history.pin")) { actions.pin(url) }
        Button(L10n.text("history.edit")) { actions.edit(url) }
        Button(L10n.text("history.reveal")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Divider()
        Button(L10n.text("history.trash"), role: .destructive) { trash([name]) }
    }

    private func trash(_ names: [String]) {
        for name in names { try? FileManager.default.trashItem(at: store.url(for: name), resultingItemURL: nil) }
        selection.subtract(names)
        store.refresh()
    }
}

private struct HistoryCell: View {
    let store: HistoryStore
    let name: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .quaternaryLabelColor).opacity(0.3))
                if let image = store.thumbnail(for: name, maxPixel: 480) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(6)
                } else {
                    Image(systemName: "photo").foregroundStyle(.tertiary)
                }
            }
            .frame(height: 130)
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 3))
            Text(name.replacingOccurrences(of: "Pictor ", with: ""))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
    }
}
