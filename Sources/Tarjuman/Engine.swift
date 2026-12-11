import AppKit
import AVFoundation
import ScreenCaptureKit
import Speech
import SwiftUI
import Translation

/// Interface language: Arabic when the Mac's first language is Arabic, English otherwise.
enum UI {
    static let ar: Bool = {
        if let o = UserDefaults.standard.string(forKey: "uiLanguage") { return o == "ar" }
        return Locale.preferredLanguages.first?.hasPrefix("ar") ?? false
    }()
    static var dir: LayoutDirection { ar ? .rightToLeft : .leftToRight }
}
func L(_ ar: String, _ en: String) -> String { UI.ar ? ar : en }

struct Line: Identifiable, Equatable {
    let id = UUID()
    var time = Date()
    var english: String
    var arabic: String?
    var mine = false
}

@MainActor
final class Model: ObservableObject {
    @Published var lines: [Line] = []
    @Published var live: String = ""
    @Published var running = false
    @Published var status = ""
    @Published var fontSize: CGFloat = 20
    @Published var level: Float = 0
    @Published var startedAt: Date?
    @Published var sources: [String] = []          // speech locale ids, e.g. en_US, ar_SA
    @Published var targets: [String] = []          // translation language ids, e.g. ar, en-GB
    @Published var source: String = UserDefaults.standard.string(forKey: "source") ?? "en_US" {
        didSet { UserDefaults.standard.set(source, forKey: "source"); if running { restart() } }
    }
    @Published var target: String = UserDefaults.standard.string(forKey: "target") ?? Model.defaultTarget {
        didSet { UserDefaults.standard.set(target, forKey: "target"); updateConfig() }
    }
    @Published var config: TranslationSession.Configuration?
    @Published var hint = ""
    @Published var includeMic: Bool = UserDefaults.standard.bool(forKey: "includeMic") {
        didSet { UserDefaults.standard.set(includeMic, forKey: "includeMic"); if running { restart() } }
    }
    private var recoveries = 0
    private var lowConf: [Double] = []
    private var observers: [NSObjectProtocol] = []

    private let engine = Engine()
    private var pendingCont: AsyncStream<Line>.Continuation?

    /// First non-English language of the Mac, otherwise Arabic.
    static let defaultTarget: String = {
        for id in Locale.preferredLanguages {
            if let c = Locale(identifier: id).language.languageCode?.identifier, c != "en" { return c }
        }
        return "ar"
    }()
    static let namer = Locale(identifier: UI.ar ? "ar" : "en")
    static func name(_ id: String) -> String { namer.localizedString(forIdentifier: id) ?? id }
    var sourceLanguage: Locale.Language { Locale(identifier: source).language }
    var targetLanguage: Locale.Language { Locale.Language(identifier: target) }
    var sameLanguage: Bool { sourceLanguage.languageCode == targetLanguage.languageCode }
    var targetIsRTL: Bool { targetLanguage.characterDirection == .rightToLeft }
    var sourceIsRTL: Bool { sourceLanguage.characterDirection == .rightToLeft }

    func loadLanguages() async {
        let tl = await LanguageAvailability().supportedLanguages
        let codes = Set(tl.compactMap { $0.languageCode?.identifier })
        var sp = Set(await SpeechTranscriber.supportedLocales.map { $0.identifier })
        sp.formUnion(await DictationTranscriber.supportedLocales.map { $0.identifier })
        sources = sp.filter { Locale(identifier: $0).language.languageCode.map { codes.contains($0.identifier) } ?? false }
            .sorted { Model.name($0) < Model.name($1) }
        var seen = Set<String>(); var t: [String] = []
        for l in tl { let id = l.minimalIdentifier; if seen.insert(id).inserted { t.append(id) } }
        targets = t.sorted { Model.name($0) < Model.name($1) }
        if !targets.contains(target) { target = targets.first { $0.hasPrefix(target) } ?? (targets.contains("ar") ? "ar" : targets.first ?? "ar") }
        if !sources.contains(source) { source = sources.first { $0.hasPrefix("en") } ?? sources.first ?? "en_US" }
        updateConfig()
    }

    func updateConfig() {
        config = sameLanguage ? nil : TranslationSession.Configuration(source: sourceLanguage, target: targetLanguage, preferredStrategy: .lowLatency)
    }

    func newPending() -> AsyncStream<Line> {
        pendingCont?.finish()
        let (s, c) = AsyncStream<Line>.makeStream()
        pendingCont = c
        for l in lines where l.arabic == nil { c.yield(l) }
        return s
    }

    func toggle() { running ? stop() : start() }

    func restart() { Task { await engine.stop(); start(keepStatus: true) } }

    func start(keepStatus: Bool = false) {
        running = true
        if !keepStatus { status = L("بجهّز…", "Getting ready…") }
        hint = ""; lowConf = []
        updateConfig()
        watchSystem()
        Task {
            do {
                if startedAt == nil { startedAt = Date() }
                try await engine.start(locale: Locale(identifier: source), includeMic: includeMic,
                    onLevel: { l in Task { @MainActor in self.level = l } },
                    onStatus: { s in Task { @MainActor in self.status = s } },
                    onVolatile: { t in Task { @MainActor in self.live = t } },
                    onFinal: { t, c, mine in Task { @MainActor in self.addFinal(t, confidence: c, mine: mine) } },
                    onStreamStopped: { Task { @MainActor in self.recover() } })
                status = ""
                recoveries = 0
            } catch {
                if keepStatus && recoveries < 3 { recover(); return }
                running = false
                startedAt = nil
                status = Engine.explain(error)
            }
        }
    }

    /// The capture or the speech model stopped on its own (sleep, display change, system hiccup): start again quietly.
    func recover() {
        guard running else { return }
        recoveries += 1
        if recoveries > 3 {
            stop()
            status = L("السماع وقف أكتر من مرة. اضغط «ابدأ الترجمة» تاني، ولو اتكررت اقفل البرنامج وافتحه.", "Listening stopped several times. Press “Start translating” again. If it keeps happening, quit and reopen Tarjuman.")
            return
        }
        status = L("السماع وقف لحظة، برجّعه…", "Listening paused for a moment, restarting…")
        live = ""
        Task {
            await engine.stop()
            try? await Task.sleep(for: .seconds(Double(recoveries)))
            if running { start(keepStatus: true) }
        }
    }

    /// Restart after the Mac wakes up or the displays change, since capture stops then.
    private func watchSystem() {
        guard observers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self, self.running else { return }; self.recoveries = 0; self.recover() } })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self, self.running else { return }; self.recoveries = 0; self.recover() } })
    }

    func stop() {
        running = false
        startedAt = nil
        level = 0
        live = ""
        status = ""
        hint = ""
        Task { await engine.stop() }
    }

    func loadDemo() {
        lines = [
            Line(english: "Thanks for joining today, Mohammad.", arabic: "شكرًا لانضمامك اليوم يا محمد."),
            Line(english: "Can you walk me through your design process?", arabic: "هل يمكنك أن تشرح لي عملية التصميم الخاصة بك؟"),
            Line(english: "How do you handle feedback from stakeholders?", arabic: "كيف تتعامل مع ملاحظات أصحاب المصلحة؟"),
        ]
        live = "And what would you change in our current app"
        running = true; startedAt = Date().addingTimeInterval(-754); level = 0.45
    }

    /// Saves the conversation as a Markdown file in ~/Downloads/Tarjuman and returns its URL.
    func exportTranscript() -> URL? {
        guard !lines.isEmpty else { return nil }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH.mm"
        let tf = DateFormatter(); tf.locale = Locale(identifier: "en_US_POSIX"); tf.dateFormat = "HH:mm:ss"
        let start = lines.first!.time
        var md = "Tarjuman · \(df.string(from: start))\n"
        md += "\(Model.name(source)) → \(Model.name(target))\n\n"
        for l in lines {
            md += "[\(tf.string(from: l.time))]\n"
            md += (l.mine ? L("أنا: ", "Me: ") : "") + "\(l.english)\n"
            if !sameLanguage, let ar = l.arabic { md += "\(ar)\n" }
            md += "\n"
        }
        // Real ~/Downloads (also inside the App Store sandbox, via the downloads entitlement).
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let dir = URL(fileURLWithPath: home).appendingPathComponent("Downloads/Tarjuman")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("Meeting \(df.string(from: start)).txt")
        do { try md.write(to: url, atomically: true, encoding: .utf8); return url } catch { status = L("ماقدرتش أحفظ الملف في Downloads › Tarjuman. اتأكد إن فيه مساحة على الماك وجرّب تاني.", "Couldn't save the file to Downloads › Tarjuman. Make sure your Mac has free space and try again."); return nil }
    }

    func copyTranscript() {
        let text = lines.map { sameLanguage ? $0.english : "\($0.english)\n\($0.arabic ?? "")" }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    }

    func clear() { lines.removeAll(); live = "" }

    private func addFinal(_ text: String, confidence: Double?, mine: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !mine { live = "" }
        guard t.count > 1 else { return }
        if !mine, let c = confidence { checkLanguage(c) }
        let line = Line(english: t, mine: mine)
        lines.append(line)
        if lines.count > 200 { lines.removeFirst(lines.count - 200) }
        if sameLanguage { setArabic(line.id, t) } else { pendingCont?.yield(line) }
    }

    /// Low recognition confidence for a while usually means the speaker uses another language (or audio is too quiet).
    private func checkLanguage(_ c: Double) {
        lowConf.append(c); if lowConf.count > 6 { lowConf.removeFirst() }
        let avg = lowConf.reduce(0, +) / Double(lowConf.count)
        if lowConf.count >= 4 && avg < 0.4 {
            hint = L("الكلام مش واضح لي. اتأكد إن المتكلم بيتكلم \(Model.name(source))، أو غيّر لغة الكلام من فوق.", "I can't make out the speech. Make sure the speaker is using \(Model.name(source)), or change the spoken language at the top.")
        } else if avg >= 0.55 { hint = "" }
    }

    func setArabic(_ id: UUID, _ ar: String) {
        if let i = lines.firstIndex(where: { $0.id == id }) { lines[i].arabic = ar }
    }
}

/// One speech pipeline: audio buffers in, text out (one per audio source).
final class Pipeline: @unchecked Sendable {
    private var analyzer: SpeechAnalyzer?
    private var inputCont: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var converter: AVAudioConverter?
    private var targetFormat: AVAudioFormat?
    private var confidences: [Double] = []

    func start(locale requested: Locale,
               onStatus: @escaping (String) -> Void,
               onVolatile: @escaping (String) -> Void,
               onFinal: @escaping (String, Double?) -> Void,
               onFailure: @escaping () -> Void) async throws {
        let module: any SpeechModule
        func handle(_ text: AttributedString, _ isFinal: Bool) {
            let t = String(text.characters)
            guard isFinal else { onVolatile(t); return }
            var sum = 0.0, n = 0.0
            for run in text.runs { if let c = run.transcriptionConfidence { let w = Double(text[run.range].characters.count); sum += c * w; n += w } }
            onFinal(t, n > 0 ? sum / n : nil)
        }
        if let loc = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            let tr = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.transcriptionConfidence])
            module = tr
            resultsTask = Task {
                do { for try await r in tr.results { handle(r.text, r.isFinal) } }
                catch { if !Task.isCancelled { onFailure() } }
            }
        } else if let loc = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            let tr = DictationTranscriber(locale: loc, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.transcriptionConfidence])
            module = tr
            resultsTask = Task {
                do { for try await r in tr.results { handle(r.text, r.isFinal) } }
                catch { if !Task.isCancelled { onFailure() } }
            }
        } else {
            throw TarjumanError.unsupportedLanguage
        }
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            onStatus(L("بنزّل ملف اللغة مرة واحدة بس، استنى ثواني…", "Downloading the language file (only once). This takes a few seconds…"))
            do { try await req.downloadAndInstall() } catch { throw TarjumanError.downloadFailed }
        }
        targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        let (input, cont) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(400))
        inputCont = cont
        let analyzer = SpeechAnalyzer(modules: [module])
        self.analyzer = analyzer
        try await analyzer.start(inputSequence: input)
    }

    func stop() async {
        inputCont?.finish(); inputCont = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        analyzer = nil
        resultsTask?.cancel(); resultsTask = nil
        converter = nil
    }

    func feed(_ src: AVAudioPCMBuffer) {
        guard let cont = inputCont else { return }
        let srcFormat = src.format
        guard let dst = targetFormat, dst != srcFormat else { cont.yield(AnalyzerInput(buffer: src)); return }
        if converter == nil || converter?.inputFormat != srcFormat { converter = AVAudioConverter(from: srcFormat, to: dst) }
        guard let conv = converter else { return }
        let cap = AVAudioFrameCount(Double(src.frameLength) * dst.sampleRate / srcFormat.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: dst, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return src
        }
        if err == nil, out.frameLength > 0 { cont.yield(AnalyzerInput(buffer: out)) }
    }
}

enum TarjumanError: Error { case unsupportedLanguage, downloadFailed, noDisplay }

final class Engine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let them = Pipeline()
    private let me = Pipeline()
    private var micOn = false
    private let audioQueue = DispatchQueue(label: "tarjuman.audio")
    private var onLevel: ((Float) -> Void)?
    private var onStreamStopped: (() -> Void)?
    private var lastLevel = Date.distantPast

    /// Plain-language explanation for anything that goes wrong.
    static func explain(_ e: Error) -> String {
        if let t = e as? TarjumanError {
            switch t {
            case .unsupportedLanguage: return L("اللغة دي لسه مش مدعومة للسماع على الماك. اختار لغة تانية للمتكلم.", "Your Mac can't listen in this language yet. Pick another spoken language.")
            case .downloadFailed: return L("محتاج إنترنت مرة واحدة عشان أنزّل ملف اللغة. اتأكد من النت واضغط «ابدأ الترجمة» تاني.", "I need internet once to download the language file. Check your connection and press “Start translating” again.")
            case .noDisplay: return L("مش لاقي شاشة أسمع منها الصوت. افتح غطا الماك أو وصّل الشاشة وجرّب تاني.", "No display found to capture audio from. Open your Mac's lid or connect a display and try again.")
            }
        }
        let s = "\(e)"
        if s.contains("declined") || s.contains("TCC") || s.contains("-3801") {
            return L("محتاج إذن «تسجيل الشاشة والصوت». افتح System Settings › Privacy & Security، وفعّل ترجمان، وبعدها افتح البرنامج تاني.", "Tarjuman needs “Screen & System Audio Recording” permission. Open System Settings › Privacy & Security, turn on Tarjuman, then reopen the app.")
        }
        if s.lowercased().contains("microphone") || s.contains("-3805") {
            return L("محتاج إذن الميكروفون عشان أسمع صوتك. فعّله من System Settings › Privacy & Security › Microphone، أو اقفل «اسمع صوتي».", "Tarjuman needs microphone permission to hear your voice. Turn it on in System Settings › Privacy & Security › Microphone, or turn off “Also hear my voice”.")
        }
        return L("حصلت مشكلة ووقف السماع. اضغط «ابدأ الترجمة» تاني، ولو اتكررت اقفل البرنامج وافتحه.", "Something went wrong and listening stopped. Press “Start translating” again. If it keeps happening, quit and reopen Tarjuman.")
    }

    func start(locale: Locale, includeMic: Bool,
               onLevel: @escaping (Float) -> Void,
               onStatus: @escaping (String) -> Void,
               onVolatile: @escaping (String) -> Void,
               onFinal: @escaping (String, Double?, Bool) -> Void,
               onStreamStopped: @escaping () -> Void) async throws {
        self.onLevel = onLevel
        self.onStreamStopped = onStreamStopped
        try await them.start(locale: locale, onStatus: onStatus, onVolatile: onVolatile,
                             onFinal: { t, c in onFinal(t, c, false) }, onFailure: onStreamStopped)
        micOn = includeMic
        if includeMic {
            try await me.start(locale: locale, onStatus: onStatus, onVolatile: { _ in },
                               onFinal: { t, c in onFinal(t, c, true) }, onFailure: onStreamStopped)
        }
        // System audio capture (works with headphones too) + optional microphone
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw TarjumanError.noDisplay }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.sampleRate = 48000
        cfg.channelCount = 1
        cfg.width = 2; cfg.height = 2
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        if includeMic { cfg.captureMicrophone = true }
        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        if includeMic { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: audioQueue) }
        try await s.startCapture()
        stream = s
    }

    func stop() async {
        onStreamStopped = nil
        try? await stream?.stopCapture()
        stream = nil
        await them.stop()
        await me.stop()
        onLevel = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio || type == .microphone, sb.isValid,
              let desc = CMSampleBufferGetFormatDescription(sb) else { return }
        let srcFormat = AVAudioFormat(cmAudioFormatDescription: desc)
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sb))
        guard frames > 0, let src = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frames) else { return }
        src.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(frames), into: src.mutableAudioBufferList) == noErr else { return }
        if type == .microphone { if micOn { me.feed(src) }; return }
        if let ch = src.floatChannelData, Date().timeIntervalSince(lastLevel) > 0.08 {
            lastLevel = Date()
            var sum: Float = 0
            for i in 0..<Int(frames) { sum += ch[0][i] * ch[0][i] }
            onLevel?(min(1, sqrt(sum / Float(frames)) * 8))
        }
        them.feed(src)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let cb = onStreamStopped
        DispatchQueue.main.async { cb?() }
    }
}

/// Work terms the translator gets wrong (e.g. "sprint" → «العدو»). English → Arabic only.
/// Each term is swapped for a token the model leaves alone, then put back in Arabic.
enum Glossary {
    static let terms: [(pattern: String, ar: String)] = [
        ("sprints?", "سبرنت"),
        ("stand-?ups?", "ستاند أب"),
        ("retros?|retrospectives?", "ريترو"),
        ("backlogs?", "باكلوج"),
        ("onboarding", "أونبوردنج"),
        ("check-?out", "الدفع"),
        ("MVPs?", "MVP"),
        ("pull requests?|PRs?", "طلب دمج (PR)"),
        ("QA", "QA"),
        ("UX", "UX"),
        ("UI", "UI"),
        ("Figma", "فيجما"),
        ("Jira", "جيرا"),
    ]

    static func protect(_ text: String) -> (String, [String: String]) {
        var out = text, map: [String: String] = [:]
        for (i, t) in terms.enumerated() {
            guard let re = try? NSRegularExpression(pattern: "\\b(" + t.pattern + ")\\b", options: [.caseInsensitive]) else { continue }
            let token = "XQ\(i + 1)"
            let range = NSRange(out.startIndex..., in: out)
            if re.firstMatch(in: out, range: range) != nil {
                out = re.stringByReplacingMatches(in: out, range: range, withTemplate: token)
                map[token] = t.ar
            }
        }
        return (out, map)
    }

    static func restore(_ text: String, _ map: [String: String]) -> String {
        var out = text
        for (token, ar) in map {
            let definite = !ar.unicodeScalars.contains { $0.isASCII && CharacterSet.letters.contains($0) } && !ar.hasPrefix("ال")
            // Arabic prefixes the model puts before the token: لل / ل / بال / ب / ال
            if definite, let re = try? NSRegularExpression(pattern: "(^|\\s)(لل|ل|بال|ب|ال) " + token) {
                // "ل XQ1" → "للسبرنت", only when the prefix is a word on its own
                let ns = out as NSString
                var result = "", last = 0
                for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                    let p = ns.substring(with: m.range(at: 2))
                    let joined = ["لل": "لل", "ل": "لل", "بال": "بال", "ب": "بال", "ال": "ال"][p] ?? p
                    result += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + ns.substring(with: m.range(at: 1)) + joined + ar
                    last = m.range.location + m.range.length
                }
                out = result + ns.substring(from: last)
            }
            out = out.replacingOccurrences(of: token, with: ar)
        }
        return out
    }
}
