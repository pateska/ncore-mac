import AppKit
import NCoreKit
import SwiftUI

/// Hol nyíljanak meg a részletek; a listának és a rácsnak külön beállítása van.
enum DetailPlace: String, CaseIterable {
    case side, below, popup

    func label(grid: Bool) -> String {
        switch self {
        case .side: "Oldalt"
        case .below: grid ? "A borító alatt" : "A torrent alatt"
        case .popup: "Felugró ablakban"
        }
    }

    /// A lista a korábbi kapcsoló szerint indul. A rács eddig külön lapot nyitott, ahhoz a felugró ablak áll közel.
    static func migrate(_ d: UserDefaults = .standard) {
        guard d.object(forKey: SettingsKey.listDetails) == nil, let old = d.object(forKey: SettingsKey.inlineDetails) as? Bool else { return }
        d.set((old ? DetailPlace.below : .side).rawValue, forKey: SettingsKey.listDetails)
    }
}

private struct DetailPlaceKey: EnvironmentKey { static let defaultValue = DetailPlace.popup }
private struct GridColumnsKey: EnvironmentKey { static let defaultValue = 1 }
private struct GridTargetKey: EnvironmentKey { static let defaultValue: String? = nil }
private struct LoadDelayKey: EnvironmentKey { static let defaultValue = Duration.zero }
extension EnvironmentValues {
    /// Hol nyissa meg egy csempe a lapját.
    var detailPlace: DetailPlace { get { self[DetailPlaceKey.self] } set { self[DetailPlaceKey.self] = newValue } }
    var gridColumns: Int { get { self[GridColumnsKey.self] } set { self[GridColumnsKey.self] = newValue } }
    /// A rácsban megnyitott csempe; megnyitáskor a rács odagördül.
    var gridTarget: String? { get { self[GridTargetKey.self] } set { self[GridTargetKey.self] = newValue } }
    /// Nyíllal lépkedve csak rövid megállás után indulnak a kérések, hogy az átugrott elemekhez egy se menjen el.
    var loadDelay: Duration { get { self[LoadDelayKey.self] } set { self[LoadDelayKey.self] = newValue } }
}

/// A felugró ablak egy lapja.
enum Popup: Identifiable {
    case torrent(Torrent), page(ReleasePage)

    var id: String {
        switch self {
        case .torrent(let t): "torrent:\(t.id)"
        case .page(let p): p.id
        }
    }
    var page: ReleasePage? { if case .page(let p) = self { p } else { nil } }
}

/// Az egymásból megnyitott lapok; a hasonló filmekről vissza lehet lépni.
struct PopupStack {
    private(set) var items: [Popup] = []
    /// Nyíllal érkezett-e ide, nem kattintással.
    private(set) var stepped = false
    var top: Popup? { items.last }

    mutating func open(_ p: Popup) {
        stepped = false
        if top?.id != p.id { items.append(p) }
    }
    mutating func back() {
        stepped = false
        _ = items.popLast()
    }
    mutating func close() { self = PopupStack() }
    /// Lépés a szomszédra; a visszalépés útja megmarad.
    mutating func step(to p: Popup) {
        guard !items.isEmpty else { return }
        items[items.count - 1] = p
        stepped = true
    }
}

/// Lépés a következő vagy az előző elemre; a lista végén előbb betölti a folytatást.
@MainActor
final class PopupPager: ObservableObject {
    struct Source {
        var order: () -> [Popup]
        var current: () -> Popup?
        var hasMore: () -> Bool
        var loading: () -> Bool
        var failed: () -> Bool
        var load: () -> Void
        var show: (Popup) -> Void
    }

    @Published private(set) var waiting = false
    private var task: Task<Void, Never>?

    func step(_ direction: Int, in source: Source) {
        guard let id = source.current()?.id else { return }
        let list = source.order()
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        if list.indices.contains(i + direction) {
            task?.cancel()
            waiting = false
            source.show(list[i + direction])
        } else if direction > 0, !waiting, source.hasMore() || source.loading() {
            waiting = true
            task = Task {
                await continueList(after: id, source)
                if !Task.isCancelled { waiting = false }
            }
        }
    }

    private func continueList(after id: String, _ source: Source) async {
        // A rácsban egy új oldal minden torrentje egy meglévő csempéhez is tartozhat.
        for _ in 0..<5 {
            if !source.loading() {
                guard source.hasMore() else { return }
                source.load()
            }
            while source.loading() {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
            }
            guard source.current()?.id == id else { return }
            let list = source.order()
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            if i + 1 < list.count { return source.show(list[i + 1]) }
            if source.failed() { return }
        }
    }
}

enum PopupKey: Equatable {
    case close, previous, next

    /// nil, ha a billentyű nem az ablakot vezérli. Szövegmezőben minden a mezőé marad.
    init?(code: UInt16, modifiers: NSEvent.ModifierFlags, editing: Bool) {
        guard !editing, modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return nil }
        switch code {
        case 53: self = .close
        case 126: self = .previous
        case 125: self = .next
        default: return nil
        }
    }
}

/// Sötétít, és minden egér- és görgetőeseményt elfog, hogy a lista alatta a helyén maradjon.
private struct Backdrop: NSViewRepresentable {
    let close: () -> Void
    let key: (PopupKey) -> Void

    func makeNSView(context: Context) -> Shield { Shield() }
    func updateNSView(_ v: Shield, context: Context) { (v.close, v.key) = (close, key) }
    static func dismantleNSView(_ v: Shield, coordinator: ()) { v.stop() }

    final class Shield: NSView {
        var close: () -> Void = {}
        var key: (PopupKey) -> Void = { _ in }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            // Figyelő kell hozzá: a fókusz az oldalsávon is lehet, ott a nyíl a kijelölést léptetné.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, let window, e.window === window, window.attachedSheet == nil,
                      let k = PopupKey(code: e.keyCode, modifiers: e.modifierFlags, editing: (window.firstResponder as? NSText)?.isEditable == true) else { return e }
                key(k)
                return nil
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        override func draw(_ r: NSRect) {
            NSColor.black.withAlphaComponent(0.4).setFill()
            bounds.fill()
        }
        override func mouseDown(with e: NSEvent) {}
        override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { close() } }
        override func rightMouseDown(with e: NSEvent) {}
        override func scrollWheel(with e: NSEvent) {}
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { false }
        override func isAccessibilityElement() -> Bool { false }
    }
}

/// A részletek a lista fölött, az app saját ablakán belül.
struct PopupOverlay: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var pager = PopupPager()
    @AccessibilityFocusState private var focused: Bool
    let popup: Popup
    let source: PopupPager.Source

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Backdrop { model.closePopups() } key: { k in
                    switch k {
                    case .close: model.backFromPopup()
                    case .previous: pager.step(-1, in: source)
                    case .next: pager.step(1, in: source)
                    }
                }
                Group {
                    switch popup {
                    case .torrent(let t): torrent(t)
                    case .page(let p): ReleasePageView(page: p, place: .popup) { controls }
                    }
                }
                // Lépéskor a lap az elejéről indul.
                .id(popup.id)
                .environment(\.loadDelay, model.popups.stepped ? .milliseconds(350) : .zero)
                .frame(width: max(min(geo.size.width - 64, 940), 1), height: max(min(geo.size.height - 48, 900), 1))
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
                .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
                .accessibilityElement(children: .contain).accessibilityLabel("Részletek")
                .accessibilityAddTraits(.isModal).accessibilityAction(.escape) { model.backFromPopup() }
            }
        }
        .onAppear { focused = true }
    }

    private func torrent(_ t: Torrent) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) { Spacer(); controls }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            ScrollView { DetailBody(torrent: t, inline: false).padding(20) }
        }
    }

    @ViewBuilder private var controls: some View {
        if pager.waiting { ProgressView().controlSize(.small).accessibilityLabel("További elemek betöltése") }
        if model.popups.items.count > 1 { Button("Vissza") { model.backFromPopup() } }
        ZoomSlider(grid: false)
        Button("Bezárás") { model.closePopups() }.help("Esc").accessibilityFocused($focused)
    }
}
