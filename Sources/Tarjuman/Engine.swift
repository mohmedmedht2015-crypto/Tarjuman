import AppKit
import AVFoundation
import ScreenCaptureKit
import Speech
import SwiftUI
import Translation

struct Line: Identifiable, Equatable {
    let id = UUID()
    var time = Date()
    var english: String
    var arabic: String?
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
    @Published var target: String = UserDefaults.standard.string(forKey: "target") ?? "ar" {
        didSet { UserDefaults.standard.set(target, forKey: "target"); updateConfig() }
    }
    @Published var config: TranslationSession.Configuration?

    private let engine = Engine()
    private var pendingCont: AsyncStream<Line>.Continuation?

    static let namer = Locale(identifier: "ar")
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

    func restart() { Task { await engine.stop(); start() } }

    func start() {
        running = true
        status = "بجهّز…"
        updateConfig()
        Task {
            do {
                startedAt = Date()
                try await engine.start(locale: Locale(identifier: source),
                    onLevel: { l in Task { @MainActor in self.level = l } },
                    onStatus: { s in Task { @MainActor in self.status = s } },
                    onVolatile: { t in Task { @MainActor in self.live = t } },
                    onFinal: { t in Task { @MainActor in self.addFinal(t) } })
                status = ""
            } catch {
                running = false
                startedAt = nil
                status = Engine.explain(error)
            }
        }
    }

    func stop() {
        running = false
        startedAt = nil
        level = 0
        live = ""
        status = ""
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

    /// Saves the conversation as a Markdown file in ~/Documents/Tarjuman and returns its URL.
    func exportTranscript() -> URL? {
        guard !lines.isEmpty else { return nil }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH.mm"
        let tf = DateFormatter(); tf.locale = Locale(identifier: "en_US_POSIX"); tf.dateFormat = "HH:mm:ss"
        let start = lines.first!.time
        var md = "# Tarjuman · \(df.string(from: start))\n\n"
        md += "\(Model.name(source)) → \(Model.name(target))\n\n"
        for l in lines {
            md += "**\(tf.string(from: l.time))**  \n"
            md += "\(l.english)  \n"
            if !sameLanguage, let ar = l.arabic { md += "\(ar)\n" }
            md += "\n"
        }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Tarjuman")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("Meeting \(df.string(from: start)).md")
        do { try md.write(to: url, atomically: true, encoding: .utf8); return url } catch { status = "ماقدرتش أحفظ: \(error.localizedDescription)"; return nil }
    }

    func copyTranscript() {
        let text = lines.map { sameLanguage ? $0.english : "\($0.english)\n\($0.arabic ?? "")" }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    }

    func clear() { lines.removeAll(); live = "" }

    private func addFinal(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        live = ""
        guard t.count > 1 else { return }
        let line = Line(english: t)
        lines.append(line)
        if lines.count > 200 { lines.removeFirst(lines.count - 200) }
        if sameLanguage { setArabic(line.id, t) } else { pendingCont?.yield(line) }
    }

    func setArabic(_ id: UUID, _ ar: String) {
        if let i = lines.firstIndex(where: { $0.id == id }) { lines[i].arabic = ar }
    }
}

final class Engine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private var analyzer: SpeechAnalyzer?
    private var inputCont: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var converter: AVAudioConverter?
    private var targetFormat: AVAudioFormat?
    private let audioQueue = DispatchQueue(label: "tarjuman.audio")

    static func explain(_ e: Error) -> String {
        let s = "\(e)"
        if s.contains("declined") || s.contains("TCC") || s.contains("-3801") {
            return "محتاج إذن «تسجيل الشاشة والصوت» من System Settings › Privacy & Security، وبعدها افتح البرنامج تاني."
        }
        return "حصلت مشكلة: \(e.localizedDescription)"
    }

    private var onLevel: ((Float) -> Void)?
    private var lastLevel = Date.distantPast

    func start(locale requested: Locale,
               onLevel: @escaping (Float) -> Void,
               onStatus: @escaping (String) -> Void,
               onVolatile: @escaping (String) -> Void,
               onFinal: @escaping (String) -> Void) async throws {
        self.onLevel = onLevel
        // 1. Speech model (on-device). SpeechTranscriber first, DictationTranscriber for the rest (e.g. Arabic).
        let module: any SpeechModule
        if let loc = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            let tr = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            module = tr
            resultsTask = Task {
                do { for try await r in tr.results { let t = String(r.text.characters); r.isFinal ? onFinal(t) : onVolatile(t) } }
                catch { onStatus("وقف التحويل لنص: \(error.localizedDescription)") }
            }
        } else if let loc = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            let tr = DictationTranscriber(locale: loc, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [])
            module = tr
            resultsTask = Task {
                do { for try await r in tr.results { let t = String(r.text.characters); r.isFinal ? onFinal(t) : onVolatile(t) } }
                catch { onStatus("وقف التحويل لنص: \(error.localizedDescription)") }
            }
        } else {
            throw NSError(domain: "Tarjuman", code: 2, userInfo: [NSLocalizedDescriptionKey: "اللغة دي مش مدعومة للسماع"])
        }
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            onStatus("بنزّل ملف اللغة (مرة واحدة بس)…")
            try await req.downloadAndInstall()
        }
        targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])

        let (input, cont) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(400))
        inputCont = cont
        let analyzer = SpeechAnalyzer(modules: [module])
        self.analyzer = analyzer

        try await analyzer.start(inputSequence: input)

        // 2. System audio capture (works with headphones too)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw NSError(domain: "Tarjuman", code: 1) }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.sampleRate = 48000
        cfg.channelCount = 1
        cfg.width = 2; cfg.height = 2
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try await s.startCapture()
        stream = s
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
        inputCont?.finish(); inputCont = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        analyzer = nil
        resultsTask?.cancel(); resultsTask = nil
        converter = nil
        onLevel = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sb.isValid, let cont = inputCont,
              let desc = CMSampleBufferGetFormatDescription(sb) else { return }
        let srcFormat = AVAudioFormat(cmAudioFormatDescription: desc)
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sb))
        guard frames > 0, let src = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frames) else { return }
        src.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(frames), into: src.mutableAudioBufferList) == noErr else { return }
        if let ch = src.floatChannelData, Date().timeIntervalSince(lastLevel) > 0.08 {
            lastLevel = Date()
            var sum: Float = 0
            for i in 0..<Int(frames) { sum += ch[0][i] * ch[0][i] }
            let rms = sqrt(sum / Float(frames))
            onLevel?(min(1, rms * 8))
        }

        guard let dst = targetFormat, dst != srcFormat else { cont.yield(AnalyzerInput(buffer: src)); return }
        if converter == nil || converter?.inputFormat != srcFormat { converter = AVAudioConverter(from: srcFormat, to: dst) }
        guard let conv = converter else { return }
        let cap = AVAudioFrameCount(Double(frames) * dst.sampleRate / srcFormat.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: dst, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return src
        }
        if err == nil, out.frameLength > 0 { cont.yield(AnalyzerInput(buffer: out)) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        inputCont?.finish()
    }
}
