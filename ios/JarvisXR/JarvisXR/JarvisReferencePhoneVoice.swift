import AVFoundation
import os
import UIKit
import QwenANE

/// Core ML models and the private speaker profile are installed separately via Files.
final class JarvisReferencePhoneVoice {
    static let shared = JarvisReferencePhoneVoice()
    static let folderName = "Voix de reference"
    static let sampleRate = 24_000.0

    private let queue = DispatchQueue(label: "jarvis.reference-voice", qos: .userInitiated)
    private var engine: QwenANEEngine?
    private var voice: QwenVoiceFiles?
    private var reply = JarvisReasoningTurn()
    private var failedAt: Date?

    private var folder: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Self.folderName, isDirectory: true)
    }

    var isInstalled: Bool {
        guard let folder else { return false }
        return Self.isInstalled(in: folder)
    }

    static func isInstalled(in folder: URL) -> Bool {
        let required = ["host/config.json", "coreml/talker0.mlmodelc", "coreml/talker1.mlmodelc",
                        "vochead", "voices/jarvis/voice.json", "voices/jarvis/spk_embed.npy", "voices/jarvis/ref_codes.npy"]
        return required.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    var isUsable: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return isInstalled && ProcessInfo.processInfo.thermalState != .critical
            && (failedAt.map { Date().timeIntervalSince($0) > 60 } ?? true)
        #endif
    }

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.unload()
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.unload()
        }
    }

    func cancelAll() {
        reply.cancel()
        reply = JarvisReasoningTurn()
    }

    func unload() {
        queue.async { [weak self] in
            self?.engine = nil
            self?.voice = nil
        }
    }

    func render(_ text: String, onAudio: @escaping (AVAudioPCMBuffer) -> Void, finished: @escaping () -> Void) {
        guard isUsable, let folder else { finished(); return }
        if !JarvisLocalBrain.shared.isGenerating { JarvisLocalBrain.shared.unloadIfIdle() }
        let request = reply
        queue.async { [weak self] in
            guard let self, request.isActive else { return }
            do {
                if self.engine == nil {
                    let available = os_proc_available_memory()
                    guard available == 0 || available > 1_500_000_000 else {
                        DispatchQueue.main.async { if request.isActive { finished() } }
                        return
                    }
                    guard request.isActive else { return }
                    let engine = try QwenANEEngine(modelsDirectory: folder)
                    self.voice = try engine.loadVoice(named: "jarvis")
                    self.engine = engine
                }
                if let engine = self.engine, let voice = self.voice, request.isActive {
                    _ = try engine.render(text: text, voice: voice, maxFrames: 240, language: "fr",
                                          cancelled: { !request.isActive }, onAudio: { samples in
                        guard request.isActive, let pcm = Self.buffer(samples) else { return }
                        DispatchQueue.main.async { if request.isActive { onAudio(pcm) } }
                    })
                }
                DispatchQueue.main.async { if request.isActive { finished() } }
            } catch {
                self.engine = nil
                self.voice = nil
                DispatchQueue.main.async {
                    guard request.isActive else { return }
                    self.failedAt = Date()
                    finished()
                }
            }
        }
    }

    private static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let destination = pcm.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { destination.update(from: base, count: samples.count) }
        }
        pcm.frameLength = AVAudioFrameCount(samples.count)
        return pcm
    }
}
