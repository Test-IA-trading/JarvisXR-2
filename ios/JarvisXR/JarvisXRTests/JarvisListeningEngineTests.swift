import AVFoundation
import Speech
import XCTest
@testable import JarvisXR

/// Réglages › Écoute: the iOS 26 recognizer as an option, with the classic one as fallback
/// (docs/DECISIONS.md D8). The recognizer itself is heard only on the iPhone.
final class JarvisListeningEngineTests: XCTestCase {
    private final class CountingSession: JarvisTranscriptionSession {
        var frames: AVAudioFrameCount = 0
        var cancelled = false
        func append(_ buffer: AVAudioPCMBuffer) { frames += buffer.frameLength }
        func cancel() { cancelled = true }
    }

    private func tone(frames: AVAudioFrameCount, rate: Double) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for index in 0..<Int(frames) {
            buffer.floatChannelData![0][index] = Float(sin(Double(index) * 2 * .pi * 440 / rate)) * 0.3
        }
        return buffer
    }

    func testTheTurnsWordsAreTheFinalSegmentsThenTheLatestGuess() {
        var assembly = JarvisTranscriptAssembly()
        assembly.receive("Je voudrais", isFinal: false)
        XCTAssertEqual(assembly.text, "Je voudrais")
        assembly.receive("Je voudrais que", isFinal: false)
        assembly.receive("Je voudrais.", isFinal: true)
        XCTAssertEqual(assembly.text, "Je voudrais.")
        assembly.receive("que tu m'expliques", isFinal: false)
        XCTAssertEqual(assembly.text, "Je voudrais que tu m'expliques", "the recognizer's period is not the end of the idea")
        assembly.receive("que tu m'expliques ce mot.", isFinal: true)
        XCTAssertEqual(assembly.text, "Je voudrais que tu m'expliques ce mot.")
    }

    func testTheNewRecognizerIsAnOptionOffByDefault() {
        let key = JarvisListeningSettings.analyzerKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(JarvisListeningSettings.usesSpeechAnalyzer, "the classic recognizer listens until the comparison on the iPhone")
        XCTAssertFalse(JarvisSpeechAnalyzerSupport.description.isEmpty)
    }

    func testTheMicrophoneIsConvertedToTheRecognizersFormat() {
        let converter = JarvisAudioFormatConverter()
        let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        // A stream of microphone buffers: the converter's filter keeps a few milliseconds from
        // one buffer to the next (1 365 frames out of 1 600 for the first one in the CI), so
        // the whole stream, not one buffer, comes out at a third of the frames.
        var total: AVAudioFrameCount = 0
        for _ in 0..<10 {
            let converted = converter.convert(tone(frames: 4_800, rate: 48_000), to: target)
            XCTAssertNotNil(converted)
            XCTAssertEqual(converted?.format.sampleRate, 16_000)
            total += converted?.frameLength ?? 0
        }
        XCTAssertEqual(Double(total), 16_000, accuracy: 400, "at most ~25 ms held in the filter")
        // The same format comes back as it is.
        let same = tone(frames: 160, rate: 16_000)
        XCTAssertTrue(converter.convert(same, to: same.format) === same)
    }

    func testTheMicrophoneFeedsOnlyTheRecognizerOfTheTurn() {
        let sink = JarvisRecognitionSink()
        let session = CountingSession()
        sink.replace(session: session)
        sink.append(tone(frames: 480, rate: 48_000))
        XCTAssertEqual(session.frames, 480)
        // Back to the classic recognizer (fallback): the session hears nothing more.
        sink.replace(SFSpeechAudioBufferRecognitionRequest())
        sink.append(tone(frames: 480, rate: 48_000))
        XCTAssertEqual(session.frames, 480)

        let listener = JarvisDuplexListener()
        let second = CountingSession()
        listener.ingest(tone(frames: 960, rate: 48_000))
        listener.attach(session: second, withPreRoll: true)
        XCTAssertEqual(second.frames, 960, "the first words said are kept (pre-roll)")
        listener.ingest(tone(frames: 480, rate: 48_000))
        XCTAssertEqual(second.frames, 1_440)
        listener.detach()
        listener.ingest(tone(frames: 480, rate: 48_000))
        XCTAssertEqual(second.frames, 1_440)
    }
}
