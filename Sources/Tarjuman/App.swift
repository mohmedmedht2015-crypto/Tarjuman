import AppKit
import SwiftUI
import Translation

// MARK: - Tokens
enum T {
    static let mint = Color(red: 0.20, green: 0.83, blue: 0.60)
    static let ink = Color.white
    static let ink2 = Color.white.opacity(0.62)
    static let ink3 = Color.white.opacity(0.38)
    static let chip = Color.white.opacity(0.09)
    static let line = Color.white.opacity(0.08)
    static let r: CGFloat = 22
}

// MARK: - Root
struct ContentView: View {
    @ObservedObject var model: Model
    @State private var hover = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.line).frame(height: 1)
            if model.lines.isEmpty && model.live.isEmpty {
                EmptyStateView(running: model.running, status: model.status)
            } else {
                transcript
            }
            if !(model.lines.isEmpty && model.live.isEmpty), !(model.status.isEmpty && model.hint.isEmpty) {
                Text(model.status.isEmpty ? model.hint : model.status)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(T.ink)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Color.orange.opacity(0.22)))
                    .padding(.horizontal, 16).padding(.top, 6)
                    .environment(\.layoutDirection, UI.dir)
            }
            footer
        }
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 380, minHeight: 240)
        .background(
            ZStack {
                VisualEffect()
                LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            }
        )
        .onHover { hover = $0 }
        .translationTask(model.config) { session in
            do { try await session.prepareTranslation() } catch {
                await MainActor.run { model.status = L("محتاج أنزّل ملف الترجمة للغة دي مرة واحدة. اتأكد من النت وجرّب تاني.", "I need to download the translation files for this language once. Check your internet and try again.") }
            }
            let pending = await MainActor.run { model.newPending() }
            for await line in pending {
                if Task.isCancelled { break }
                let useGlossary = await MainActor.run { model.sourceLanguage.languageCode == "en" && model.targetLanguage.languageCode == "ar" }
                let (text, map) = useGlossary ? Glossary.protect(line.english) : (line.english, [:])
                if let r = try? await session.translate(text) {
                    let out = Glossary.restore(r.targetText, map)
                    await MainActor.run { model.setArabic(line.id, out) }
                }
            }
        }
        .task { await model.loadLanguages() }
    }

    // Header: status on the right, language chip in the middle, tools on the left (RTL)
    private var header: some View {
        HStack(spacing: 10) {
            StatusPill(running: model.running, level: model.level, startedAt: model.startedAt)
            Spacer(minLength: 4)
            LanguageChip(model: model)
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                IconButton(symbol: "minus", help: L("إخفاء الشباك (رجّعه من أيقونة المنيو بار)", "Hide window (bring it back from the menu bar icon)")) { Win.panel?.orderOut(nil) }
                IconButton(symbol: model.includeMic ? "mic.fill" : "mic.slash", help: model.includeMic ? L("بيسمع صوتك كمان (اقفلها لو مش لابس سماعة)", "Also hearing your voice (turn off if you're not wearing headphones)") : L("اسمع صوتي كمان", "Also hear my voice")) { model.includeMic.toggle() }
                    .foregroundStyle(model.includeMic ? T.mint : T.ink)
                IconButton(symbol: "textformat.size.smaller", help: L("تصغير الخط", "Smaller text")) { model.fontSize = max(14, model.fontSize - 2) }
                IconButton(symbol: "textformat.size.larger", help: L("تكبير الخط", "Larger text")) { model.fontSize = min(40, model.fontSize + 2) }
                IconButton(symbol: "square.and.arrow.down", help: L("احفظ الكلام كملف (Downloads › Tarjuman)", "Save as a file (Downloads › Tarjuman)")) {
                    if let url = model.exportTranscript() { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                .disabled(model.lines.isEmpty)
                IconButton(symbol: "doc.on.doc", help: L("انسخ الكلام كله", "Copy everything")) { model.copyTranscript() }
                    .disabled(model.lines.isEmpty)
                IconButton(symbol: "trash", help: L("امسح الكلام", "Clear")) { withAnimation { model.clear() } }
                    .disabled(model.lines.isEmpty)
            }
            .opacity(hover ? 1 : 0.55)
            .animation(.easeOut(duration: 0.2), value: hover)
        }
        .padding(.leading, 14).padding(.trailing, 14)
        .padding(.top, 14).padding(.bottom, 12)
        .background(DragArea())
        .environment(\.layoutDirection, UI.dir)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    let lastID = model.lines.last?.id
                    ForEach(model.lines) { line in
                        LineView(line: line, model: model, isLatest: line.id == lastID)
                            .id(line.id)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if !model.live.isEmpty {
                        HStack(alignment: .center, spacing: 8) {
                            Text(model.live)
                                .font(.system(size: max(12, model.fontSize * 0.62)))
                                .foregroundStyle(T.ink2)
                                .frame(maxWidth: .infinity, alignment: model.targetIsRTL ? .trailing : .leading)
                                .multilineTextAlignment(model.targetIsRTL ? .trailing : .leading)
                            TypingDots()
                        }
                        .id("live")
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
                .animation(.easeOut(duration: 0.22), value: model.lines.count)
            }
            .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { scrollDown(proxy) } }
            .onChange(of: model.lines.last?.arabic) { _, _ in scrollDown(proxy) }
            .onChange(of: model.lines.count) { _, _ in scrollDown(proxy) }
            .onChange(of: model.live) { _, _ in scrollDown(proxy) }
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button { model.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: model.running ? "stop.fill" : "waveform")
                        .font(.system(size: 13, weight: .bold))
                    Text(model.running ? L("إيقاف", "Stop") : L("ابدأ الترجمة", "Start translating"))
                        .font(.system(size: 14, weight: .semibold))
                }
                .padding(.horizontal, 22).frame(height: 38)
                .foregroundStyle(model.running ? T.ink : Color.black)
                .background(Capsule().fill(model.running ? T.chip : Color.white))
                .overlay(Capsule().stroke(model.running ? T.line : .clear, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .keyboardShortcut(.space, modifiers: [.command])
            .help("⌘ Space")
            Spacer()
        }
        .padding(.bottom, 16).padding(.top, 12)
        .background(DragArea())
        .overlay(alignment: .bottomTrailing) { ResizeGrip().frame(width: 22, height: 22).padding(4) }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func scrollDown(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            if !model.live.isEmpty { proxy.scrollTo("live", anchor: .bottom) }
            else if let id = model.lines.last?.id { proxy.scrollTo(id, anchor: .bottom) }
        }
    }
}

// MARK: - Pieces
struct LineView: View {
    let line: Line
    @ObservedObject var model: Model
    let isLatest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if line.mine {
                Text(L("أنا", "Me")).font(.system(size: 11, weight: .bold)).foregroundStyle(T.mint)
                    .frame(maxWidth: .infinity, alignment: model.targetIsRTL ? .trailing : .leading)
            }
            Group {
                if let ar = line.arabic {
                    Text(ar)
                } else {
                    Text(L("بيترجم…", "Translating…")).foregroundStyle(T.ink3)
                }
            }
            .font(.system(size: model.fontSize, weight: isLatest ? .semibold : .regular))
            .foregroundStyle(isLatest ? T.ink : T.ink2)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: model.targetIsRTL ? .trailing : .leading)
            .multilineTextAlignment(model.targetIsRTL ? .trailing : .leading)
            .textSelection(.enabled)

            if !model.sameLanguage {
                Text(line.english)
                    .font(.system(size: max(12, model.fontSize * 0.62)))
                    .foregroundStyle(T.ink3)
                    .frame(maxWidth: .infinity, alignment: model.targetIsRTL ? .trailing : .leading)
                    .multilineTextAlignment(model.targetIsRTL ? .trailing : .leading)
                    .textSelection(.enabled)
            }
        }
        .opacity(isLatest ? 1 : 0.8)
        .animation(.easeOut(duration: 0.25), value: line.arabic)
    }
}

struct StatusPill: View {
    let running: Bool
    let level: Float
    let startedAt: Date?

    var body: some View {
        HStack(spacing: 7) {
            Bars(running: running, level: level)
            if running, let s = startedAt {
                TimelineView(.periodic(from: s, by: 1)) { ctx in
                    Text(elapsed(from: s, to: ctx.date))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(T.ink2)
                        .environment(\.layoutDirection, .leftToRight)
                }
            } else {
                Text(L("ترجمان", "Tarjuman")).font(.system(size: 13, weight: .semibold)).foregroundStyle(T.ink)
            }
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(Capsule().fill(T.chip))
    }

    private func elapsed(from a: Date, to b: Date) -> String {
        let s = max(0, Int(b.timeIntervalSince(a)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

struct Bars: View {
    let running: Bool
    let level: Float
    private let weights: [CGFloat] = [0.55, 1.0, 0.75, 0.4]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<weights.count, id: \.self) { i in
                Capsule()
                    .fill(running ? T.mint : T.ink3)
                    .frame(width: 3, height: height(i))
            }
        }
        .frame(height: 14)
        .animation(.easeOut(duration: 0.12), value: level)
    }

    private func height(_ i: Int) -> CGFloat {
        guard running else { return 4 }
        return 4 + 10 * min(1, CGFloat(level) * weights[i] * 1.6)
    }
}

struct LanguageChip: View {
    @ObservedObject var model: Model

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(model.sources, id: \.self) { id in
                    Button(Model.name(id)) { model.source = id }
                }
            } label: { chipLabel(short(model.source)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(L("لغة الكلام", "Spoken language"))

            Image(systemName: UI.ar ? "arrow.left" : "arrow.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(T.ink3)

            Menu {
                ForEach(model.targets, id: \.self) { id in
                    Button(Model.name(id)) { model.target = id }
                }
            } label: { chipLabel(short(model.target)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(L("اترجم لـ", "Translate to"))
        }
        .padding(.horizontal, 6).frame(height: 28)
        .background(Capsule().fill(T.chip))
    }

    private func chipLabel(_ s: String) -> some View {
        Text(s).font(.system(size: 12.5, weight: .medium)).foregroundStyle(T.ink).padding(.horizontal, 6)
    }

    // "الإنجليزية (الولايات المتحدة)" -> "الإنجليزية"
    private func short(_ id: String) -> String {
        let n = Model.name(id)
        if let i = n.firstIndex(of: "(") { return String(n[..<i]).trimmingCharacters(in: .whitespaces) }
        return n
    }
}

struct EmptyStateView: View {
    let running: Bool
    let status: String

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            ZStack {
                Circle().fill(T.chip).frame(width: 52, height: 52)
                Image(systemName: running ? "ear" : "captions.bubble")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(running ? T.mint : T.ink2)
                    .symbolEffect(.pulse, isActive: running)
            }
            Text(status.isEmpty ? (running ? L("مستني حد يتكلم…", "Waiting for someone to speak…") : L("شغّل الميتنج واضغط «ابدأ الترجمة»", "Join your meeting and press “Start translating”")) : status)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(T.ink)
                .multilineTextAlignment(.center)
            Text(L("بيسمع صوت الجهاز حتى مع السماعة · كله على جهازك", "Hears your Mac's audio, even with headphones · Everything stays on your Mac"))
                .font(.system(size: 12))
                .foregroundStyle(T.ink3)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .background(DragArea())
    }
}

struct TypingDots: View {
    @State private var on = false
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3) { i in
                Circle().fill(T.mint).frame(width: 4, height: 4)
                    .opacity(on ? 1 : 0.25)
                    .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(i) * 0.15), value: on)
            }
        }
        .onAppear { on = true }
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(T.ink2)
                .frame(width: 28, height: 28)
                .background(Circle().fill(hover ? T.chip : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Window helpers
enum Win { static weak var panel: NSPanel? }

/// Drag the window from any empty spot it covers.
struct DragArea: NSViewRepresentable {
    final class V: NSView {
        override func mouseDown(with e: NSEvent) { window?.performDrag(with: e) }
        override var mouseDownCanMoveWindow: Bool { true }
    }
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// Corner grip that resizes the window (top edge stays put).
struct ResizeGrip: NSViewRepresentable {
    final class V: NSView {
        var start: NSPoint = .zero
        var startFrame: NSRect = .zero
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
        override func mouseDown(with e: NSEvent) { start = NSEvent.mouseLocation; startFrame = window?.frame ?? .zero }
        override func mouseDragged(with e: NSEvent) {
            guard let w = window else { return }
            let p = NSEvent.mouseLocation
            let minS = w.minSize
            let nw = max(minS.width, startFrame.width + (p.x - start.x))
            let nh = max(minS.height, startFrame.height - (p.y - start.y))
            w.setFrame(NSRect(x: startFrame.minX, y: startFrame.maxY - nh, width: nw, height: nh), display: true)
        }
        override func draw(_ r: NSRect) {
            NSColor.white.withAlphaComponent(0.35).setStroke()
            for i in 0..<3 {
                let o = CGFloat(i) * 5 + 6
                let path = NSBezierPath()
                path.move(to: NSPoint(x: bounds.maxX - o, y: 3)); path.line(to: NSPoint(x: bounds.maxX - 3, y: o))
                path.lineWidth = 1.4; path.lineCapStyle = .round; path.stroke()
            }
        }
    }
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ v: NSView, context: Context) {}
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// MARK: - Window
final class AppDelegate: NSObject, NSApplicationDelegate {
    var panel: NSPanel!
    var statusItem: NSStatusItem!
    let model = MainActor.assumeIsolated { Model() }

    func applicationDidFinishLaunching(_ n: Notification) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 340),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
                        backing: .buffered, defer: false)
        panel.title = L("ترجمان", "Tarjuman")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        // Hidden from screen sharing. Debug: `defaults write com.momedhat.tarjuman allowCapture -bool true`
        panel.sharingType = UserDefaults.standard.bool(forKey: "allowCapture") ? .readOnly : .none
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 380, height: 240)
        panel.becomesKeyOnlyIfNeeded = true
        Win.panel = panel
        panel.contentView = NSHostingView(rootView: ContentView(model: model))
        panel.setFrameAutosaveName("TarjumanPanel")
        if !panel.setFrameUsingName("TarjumanPanel"), let f = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: f.maxX - 580, y: f.minY + 40))
        }
        panel.orderFrontRegardless()
        if UserDefaults.standard.bool(forKey: "demo") { MainActor.assumeIsolated { model.loadDemo() } }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "captions.bubble", accessibilityDescription: L("ترجمان", "Tarjuman"))
        let menu = NSMenu()
        menu.addItem(withTitle: L("إظهار الشباك", "Show window"), action: #selector(showPanel), keyEquivalent: "")
        menu.addItem(withTitle: L("إخفاء الشباك", "Hide window"), action: #selector(hidePanel), keyEquivalent: "")
        menu.addItem(withTitle: L("ابدأ / إيقاف", "Start / Stop"), action: #selector(toggle), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: L("أبلغ عن مشكلة أو اقترح فكرة…", "Report a problem or suggest an idea…"), action: #selector(feedback), keyEquivalent: "")
        menu.addItem(withTitle: L("دوّر على نسخة أحدث", "Check for updates"), action: #selector(updates), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: L("خروج", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for i in menu.items where i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
        statusItem.menu = menu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.orderFrontRegardless(); return false
    }

    @objc func feedback() { NSWorkspace.shared.open(URL(string: "https://github.com/mohmedmedht2015-crypto/Tarjuman/issues/new/choose")!) }
    @objc func updates() { NSWorkspace.shared.open(URL(string: "https://github.com/mohmedmedht2015-crypto/Tarjuman/releases/latest")!) }
    @objc func showPanel() { panel.orderFrontRegardless() }
    @objc func hidePanel() { panel.orderOut(nil) }
    @objc func toggle() { MainActor.assumeIsolated { model.toggle() } }
}

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let d = AppDelegate()
        app.delegate = d
        app.setActivationPolicy(.regular)
        let main = NSMenu(); let item = NSMenuItem(); main.addItem(item)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("خروج من ترجمان", "Quit Tarjuman"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = appMenu
        app.mainMenu = main
        app.run()
    }
}
