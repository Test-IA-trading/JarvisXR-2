import AVFoundation
import Foundation
import Speech

// « Écoute nouvelle génération » (Réglages › Écoute): Apple's SpeechAnalyzer and
// SpeechTranscriber of iOS 26, made for long and natural speech, entirely on the iPhone and
// free (Apple's French model, downloaded once by iOS). Off by default until it is compared
// on the iPhone with the classic recognizer (docs/DECISIONS.md D8); any failure gives the
// turn back to the classic recognizer with the words already heard.

enum JarvisListeningSettings {
    static let analyzerKey = "JarvisXR.speechAnalyzer"

    static var usesSpeechAnalyzer: Bool {
        get { UserDefaults.standard.bool(forKey: analyzerKey) }
        set { UserDefaults.standard.set(newValue, forKey: analyzerKey) }
    }
}

/// The words of one turn from a transcriber that sends provisional (volatile) results, then
/// final ones segment after segment: the final segments in order, then the latest guess.
struct JarvisTranscriptAssembly {
    private(set) var finalized = ""
    private(set) var volatile = ""

    mutating func receive(_ text: String, isFinal: Bool) {
        if isFinal {
            finalized = JarvisTurnEndDetector.joined(finalized, text)
            volatile = ""
        } else {
            volatile = text
        }
    }

    var text: String { JarvisTurnEndDetector.joined(finalized, volatile) }
}

/// Whether the iOS 26 recognizer can listen in French on this iPhone. Read on the main queue;
/// checked in the background at launch and when the setting is switched on.
enum JarvisSpeechAnalyzerSupport {
    enum State: Equatable {
        case unknown
        case checking
        case installing
        case ready
        case unavailable(String)
    }

    static let locale = Locale(identifier: "fr-FR")
    private(set) static var state: State = .unknown

    static var isReady: Bool { state == .ready }

    static var description: String {
        switch state {
        case .unknown: return "Non vérifiée."
        case .checking: return "Vérification…"
        case .installing: return "Installation du modèle français d'Apple (une seule fois, gratuit)…"
        case .ready: return "Prête : reconnaissance d'iOS 26, sur l'iPhone."
        case .unavailable(let reason): return "Indisponible : \(reason). L'écoute classique est utilisée."
        }
    }

    /// `install`: downloads Apple's French model if it is missing (the person switched the option on).
    static func refresh(install: Bool, completion: (() -> Void)? = nil) {
        guard #available(iOS 26.0, *) else {
            state = .unavailable("il faut iOS 26 ou plus récent")
            completion?()
            return
        }
        state = install ? .installing : .checking
        Task {
            let result = await check(install: install)
            await MainActor.run {
                JarvisSpeechAnalyzerSupport.state = result
                completion?()
            }
        }
    }

    /// The engine failed during a turn: the classic recognizer is used until the next launch.
    static func noteFailure(_ error: Error) {
        state = .unavailable("erreur pendant l'écoute (\((error as NSError).domain) \((error as NSError).code))")
    }

    /// The user spoke and nothing was written: the classic recognizer until the next launch.
    static func noteSilence() {
        state = .unavailable("aucun mot reçu alors que vous parliez")
    }

    @available(iOS 26.0, *)
    private static func check(install: Bool) async -> State {
        let wanted = locale.identifier(.bcp47)
        let supported = await SpeechTranscriber.supportedLocales
        guard supported.contains(where: { $0.identifier(.bcp47) == wanted }) else {
            return .unavailable("le français n'est pas proposé par cette reconnaissance sur cet iPhone")
        }
        let installed = await SpeechTranscriber.installedLocales
        if installed.contains(where: { $0.identifier(.bcp47) == wanted }) { return .ready }
        guard install else { return .unavailable("le modèle français d'Apple n'est pas encore installé") }
        do {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            return .ready
        } catch {
            return .unavailable("le modèle français n'a pas pu être installé (\((error as NSError).code))")
        }
    }
}

/// A turn's transcription by another engine than SFSpeechRecognizer. `append` is called on
/// the audio thread; the rest on the main queue.
protocol JarvisTranscriptionSession: AnyObject {
    func append(_ buffer: AVAudioPCMBuffer)
    func cancel()
}

enum JarvisSpeechAnalyzerError: Error {
    case noAudioFormat
}

/// Microphone buffers converted to the format a recognizer asks for (sample rate, samples).
final class JarvisAudioFormatConverter {
    private var converter: AVAudioConverter?

    func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0 else { return nil }
        if buffer.format == format { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format || converter?.outputFormat != format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, failure == nil, output.frameLength > 0 else { return nil }
        return output
    }
}

@available(iOS 26.0, *)
final class JarvisSpeechAnalyzerSession: JarvisTranscriptionSession {
    private let lock = NSLock()
    private let converter = JarvisAudioFormatConverter()
    private let analyzer: SpeechAnalyzer
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private var format: AVAudioFormat?
    /// Sound received before the recognizer told its format (copies, at most 3 s).
    private var pending: [AVAudioPCMBuffer] = []
    private var pendingDuration: TimeInterval = 0
    private var cancelled = false
    private var resultsTask: Task<Void, Never>?

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// `onText`: every word of the turn so far; `onFailure`: the engine stopped before the end.
    /// Both on the main queue.
    init(locale: Locale, onText: @escaping (String) -> Void, onFailure: @escaping (Error) -> Void) {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.continuation = continuation
        resultsTask = Task { [weak self] in
            var assembly = JarvisTranscriptAssembly()
            do {
                for try await result in transcriber.results {
                    assembly.receive(String(result.text.characters), isFinal: result.isFinal)
                    let text = assembly.text
                    await MainActor.run { onText(text) }
                }
            } catch {
                guard let self, !self.isCancelled else { return }
                await MainActor.run { onFailure(error) }
            }
        }
        Task { [weak self] in
            let best: AVAudioFormat? = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
            guard let self, !self.isCancelled else { return }
            guard let best else {
                await MainActor.run { onFailure(JarvisSpeechAnalyzerError.noAudioFormat) }
                return
            }
            do {
                try await analyzer.start(inputSequence: stream)
                self.ready(with: best)
            } catch {
                guard !self.isCancelled else { return }
                await MainActor.run { onFailure(error) }
            }
        }
    }

    private func ready(with best: AVAudioFormat) {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return }
        format = best
        for buffer in pending {
            if let converted = converter.convert(buffer, to: best) {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }
        pending = []
        pendingDuration = 0
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return }
        if let format {
            if let converted = converter.convert(buffer, to: format) {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
            return
        }
        guard pendingDuration < 3, let copy = JarvisDuplexAudio.copy(buffer) else { return }
        pending.append(copy)
        pendingDuration += Double(buffer.frameLength) / max(buffer.format.sampleRate, 1)
    }

    func cancel() {
        lock.lock()
        let wasCancelled = cancelled
        cancelled = true
        pending = []
        lock.unlock()
        guard !wasCancelled else { return }
        continuation.finish()
        resultsTask?.cancel()
        let analyzer = self.analyzer
        Task { await analyzer.cancelAndFinishNow() }
    }
}
