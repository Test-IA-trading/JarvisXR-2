import Foundation
import os
import UIKit
#if canImport(llama)
import llama
#endif

// MARK: - Model catalogue

/// The language model JARVIS downloads once, with the user's consent, to answer open
/// questions on the iPhone without a network or a PC.
struct JarvisLocalModel: Equatable {
    let identifier: String
    let displayName: String
    let fileName: String
    let downloadURL: URL
    let sha256: String
    let sizeBytes: Int64
    let license: String
    let source: String

    /// Qwen2.5 1.5B Instruct, Q4_K_M quantisation: multilingual (French included),
    /// Apache 2.0, about 1.1 GB, fast enough on an A16 with Metal.
    static let qwen25Instruct1_5B = JarvisLocalModel(
        identifier: "qwen2.5-1.5b-instruct-q4_k_m",
        displayName: "Qwen2.5 1.5B Instruct",
        fileName: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
        downloadURL: URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf")!,
        sha256: "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e",
        sizeBytes: 1_117_320_736,
        license: "Apache 2.0",
        source: "Hugging Face (Qwen)"
    )

    /// Qwen3 4B Instruct (2507), IQ4_XS quantisation published by Unsloth: clearly better
    /// at reasoning, maths and French than the 1.5B model, but slower, 2.3 GB, and it needs
    /// about 2.7 GB of free memory. Optional: « Avancé » in Settings.
    static let qwen3Instruct4B = JarvisLocalModel(
        identifier: "qwen3-4b-instruct-2507-iq4_xs",
        displayName: "Qwen3 4B Instruct",
        fileName: "Qwen3-4B-Instruct-2507-IQ4_XS.gguf",
        downloadURL: URL(string: "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-IQ4_XS.gguf")!,
        sha256: "cfd15a69e4801abfa16f0263b77ffbf97cbb8af67782a70cc95cf627b3dfa27d",
        sizeBytes: 2_270_751_840,
        license: "Apache 2.0",
        source: "Hugging Face (Unsloth, modèle Qwen)"
    )

    /// Qwen3.5 2B (2026), Q4_K_M quantisation published by Unsloth: the standard brain since
    /// 29 November 2026 (docs/DECISIONS.md D7, the owner asked for a more capable iPhone
    /// brain), a generation newer than Qwen2.5 1.5B for 1.3 GB; Apache 2.0. It can think
    /// aloud: its answers are asked without (`thinks`, JarvisChatPrompt.chatML).
    static let qwen35_2B = JarvisLocalModel(
        identifier: "qwen3.5-2b-q4_k_m",
        displayName: "Qwen3.5 2B",
        fileName: "Qwen3.5-2B-Q4_K_M.gguf",
        downloadURL: URL(string: "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/Qwen3.5-2B-Q4_K_M.gguf")!,
        sha256: "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223",
        sizeBytes: 1_280_835_840,
        license: "Apache 2.0",
        source: "Hugging Face (Unsloth, modèle Qwen)"
    )

    /// Standard, Avancé, then the first standard brain (still used where it is installed).
    static let catalog: [JarvisLocalModel] = [.qwen35_2B, .qwen3Instruct4B, .qwen25Instruct1_5B]
    static let selectionKey = "JarvisXR.brainModel"

    /// The brain chosen in Settings. Never chosen: Qwen3.5 2B, or Qwen2.5 1.5B where only the
    /// latter is installed (it keeps answering until the new one is downloaded).
    static var selected: JarvisLocalModel {
        get {
            let identifier = UserDefaults.standard.string(forKey: selectionKey)
            if let chosen = catalog.first(where: { $0.identifier == identifier }) { return chosen }
            if JarvisModelDownloader.legacy.isInstalled, !JarvisModelDownloader.standard.isInstalled { return .qwen25Instruct1_5B }
            return .qwen35_2B
        }
        set {
            UserDefaults.standard.set(newValue.identifier, forKey: selectionKey)
        }
    }

    var isAdvanced: Bool { self == .qwen3Instruct4B }
    /// Superseded by Qwen3.5 2B: Settings offers the new one.
    var isLegacy: Bool { self == .qwen25Instruct1_5B }
    /// Qwen3.5 models think aloud unless told otherwise (an empty <think> block).
    var thinks: Bool { identifier.hasPrefix("qwen3.5") }

    /// Free memory needed before loading: the mapped file, the conversation cache (2,048
    /// tokens) and the work buffers.
    var requiredMemoryBytes: Int64 { sizeBytes + 450_000_000 }

    /// « 1,1 Go »
    var sizeDescription: String {
        JarvisLocalModel.gigabytes(sizeBytes)
    }

    static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f Go", Double(bytes) / 1_000_000_000).replacingOccurrences(of: ".", with: ",")
    }
}

// MARK: - Prompt

struct JarvisChatTurn: Equatable {
    let user: String
    let assistant: String
}

/// Builds the ChatML prompt understood by Qwen2.5 instruct models.
enum JarvisChatPrompt {
    static let defaultCharacterBudget = 4_500

    /// Rules that never change, given first: the iPhone's model keeps them computed from one
    /// question to the next (JarvisLlamaEngine), and Ollama does the same on the PC.
    static let staticRules: [String] = {
        let variable = Set([JarvisPersonality.humour, JarvisPersonality.serious, JarvisPersonality.lengthSimple,
                            JarvisPersonality.lengthNormal, JarvisPersonality.lengthComplex])
        // The same personality as Jarvis PC (JarvisPersonality, written from pc/jarvis_pc/personality.py).
        return JarvisPersonality.rules(for: "").filter { !variable.contains($0) } + [
            "Réponds toujours en français, comme dans une vraie conversation à voix haute : des phrases complètes, fluides et bien reliées entre elles, jamais un style télégraphique.",
            "Ta réponse est lue à voix haute : pas de listes, pas de titres, pas de markdown, pas d'émoji. Écris les formules en texte simple, sans LaTeX, par exemple x³/3 + C.",
            "Tu sais faire des mathématiques (calculs, dérivées, intégrales, équations), de la physique, de la chimie, de l'histoire, du code et de la culture générale : réponds à ces questions même difficiles, en donnant d'abord le résultat puis une courte explication.",
            // « Jarvis says it has no access to Obsidian » (docs/VISION_JARVIS.md §2): it has, and is told so.
            "Tu as une vraie mémoire permanente sur cet iPhone, le dossier « Mémoire Jarvis » (des notes Markdown, lisibles dans Obsidian et l'app Fichiers) : les souvenirs utiles à la question te sont donnés ci-dessous. Ne dis jamais que tu n'as pas accès à ta mémoire ou à Obsidian ; si aucun souvenir ne répond, dis que ta mémoire ne contient rien à ce sujet.",
            "En dehors de ta mémoire et du contexte ci-dessous, tu n'as accès ni à Internet, ni aux actualités, ni à la météo, ni aux données de l'iPhone.",
            "Pour un fait récent ou qui change souvent (actualités, prix, résultats sportifs), dis que tu ne peux pas le vérifier hors ligne au lieu d'inventer. Si tu n'es pas sûr d'un calcul, dis-le.",
            "Tu ne remplaces ni un médecin, ni un professionnel, ni la vigilance de l'utilisateur pour sa sécurité.",
            // The model reasons and phrases; the code computes (JarvisCognition, JarvisInlineCalculator).
            "Les « Faits vérifiés » donnés ci-dessous ont été calculés exactement par Jarvis : utilise-les tels quels, sans refaire le calcul.",
            "Pour tout autre calcul, n'écris jamais le résultat de tête : écris l'opération entre doubles crochets, et Jarvis la remplace par le résultat exact. Exemple : « Il vous restera [[CALC: 3*12-5]] œufs. »",
        ]
    }()

    /// The start of every prompt, computed while the user speaks (JarvisLocalBrain.prepare).
    static var staticPrefix: String { "<|im_start|>system\n" + sanitize(staticRules.joined(separator: "\n")) }

    static func systemPrompt(now: Date, context: [String], question: String = "") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        let staticLines = Set(staticRules)
        var lines = staticRules + JarvisPersonality.rules(for: question).filter { !staticLines.contains($0) }
        lines.append("Nous sommes le \(formatter.string(from: now)).")
        lines.append(contentsOf: context.filter { !$0.isEmpty })
        return lines.joined(separator: "\n")
    }

    /// A long dictation keeps its beginning and, above all, its end, where a correction
    /// often comes (« … enfin non, vendredi »).
    static func boundedQuestion(_ question: String, limit: Int = 1_500) -> String {
        let clean = sanitize(question)
        guard clean.count > limit else { return clean }
        return String(clean.prefix(limit / 3)) + " … " + String(clean.suffix(limit - limit / 3))
    }

    /// Removes the chat-template control markers from user-provided text.
    static func sanitize(_ text: String) -> String {
        var value = text
        for marker in ["<|im_start|>", "<|im_end|>", "<|endoftext|>"] {
            value = value.replacingOccurrences(of: marker, with: " ")
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keeps the most recent turns that fit in `characterBudget`, oldest first.
    static func recentTurns(_ history: [JarvisChatTurn], question: String, system: String, characterBudget: Int) -> [JarvisChatTurn] {
        var remaining = characterBudget - system.count - question.count
        var kept: [JarvisChatTurn] = []
        for turn in history.reversed() {
            let cost = turn.user.count + turn.assistant.count + 60
            guard remaining - cost >= 0 else { break }
            remaining -= cost
            kept.insert(turn, at: 0)
        }
        return kept
    }

    /// `skipsThinking`: a model that thinks aloud (Qwen3.5) answers at once, after an empty
    /// <think> block, as its own template does when thinking is off: a spoken answer cannot
    /// wait for a long reflection on a phone.
    static func chatML(system: String, history: [JarvisChatTurn], question: String, characterBudget: Int = defaultCharacterBudget,
                       skipsThinking: Bool = false) -> String {
        let cleanQuestion = boundedQuestion(question)
        let turns = recentTurns(history, question: cleanQuestion, system: system, characterBudget: characterBudget)
        var prompt = "<|im_start|>system\n\(sanitize(system))<|im_end|>\n"
        for turn in turns {
            prompt += "<|im_start|>user\n\(sanitize(turn.user))<|im_end|>\n"
            prompt += "<|im_start|>assistant\n\(sanitize(turn.assistant))<|im_end|>\n"
        }
        prompt += "<|im_start|>user\n\(cleanQuestion)<|im_end|>\n<|im_start|>assistant\n"
        if skipsThinking { prompt += "<think>\n\n</think>\n\n" }
        return prompt
    }

    /// Words the answer may use: a short question gets a short answer, an explanation the
    /// room it needs (the PC does the same with its own budgets).
    static func answerBudget(for question: String) -> Int {
        let folded = question.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR")).lowercased()
        let words = question.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count
        let asksDepth = ["explique", "pourquoi", "comment fonctionne", "compare", "detaille", "en detail", "raconte", "resume", "demontre", "analyse"]
            .contains { folded.contains($0) }
        if words > 25 || asksDepth { return 384 }
        if words <= 6 { return 160 }
        return 256
    }
}

// MARK: - Streaming text

/// Collects the UTF-8 bytes produced token by token. A character can be split across
/// two tokens; `decodedPrefix` holds back an incomplete trailing sequence so the
/// screen never shows a broken « é ».
struct JarvisUTF8Accumulator {
    private(set) var bytes: [UInt8] = []

    mutating func append<S: Sequence>(_ newBytes: S) where S.Element == UInt8 {
        bytes.append(contentsOf: newBytes)
    }

    var decodedPrefix: String {
        String(decoding: bytes[0..<completeLength], as: UTF8.self)
    }

    var finalText: String {
        String(decoding: bytes, as: UTF8.self)
    }

    private var completeLength: Int {
        var index = bytes.count - 1
        var continuationBytes = 0
        while index >= 0 && continuationBytes < 4 {
            let byte = bytes[index]
            if byte & 0b1100_0000 == 0b1000_0000 {
                continuationBytes += 1
                index -= 1
                continue
            }
            let needed: Int
            if byte & 0b1000_0000 == 0 { needed = 1 }
            else if byte & 0b1110_0000 == 0b1100_0000 { needed = 2 }
            else if byte & 0b1111_0000 == 0b1110_0000 { needed = 3 }
            else if byte & 0b1111_1000 == 0b1111_0000 { needed = 4 }
            else { needed = 1 }
            return bytes.count - index < needed ? index : bytes.count
        }
        return bytes.count
    }
}

/// Cuts the answer being written into sentences, so speech can start with the first
/// sentence instead of waiting for the whole answer.
struct JarvisSentenceStreamer {
    /// Characters of the text already handed out.
    private(set) var emittedCount = 0

    /// Complete sentences of `text` not handed out yet. With `final`, the remaining
    /// text is returned as the last sentence.
    mutating func newSentences(in text: String, final: Bool) -> [String] {
        let characters = Array(text)
        guard emittedCount < characters.count else { return [] }
        var sentences: [String] = []
        var start = emittedCount
        var index = emittedCount
        while index < characters.count {
            let character = characters[index]
            let isEnd = ".!?…".contains(character)
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if isEnd, let next, next == " " || next == "\n" {
                let sentence = String(characters[start...index]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty { sentences.append(sentence) }
                start = index + 1
            }
            index += 1
        }
        if final {
            let rest = String(characters[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { sentences.append(rest) }
            start = characters.count
        }
        emittedCount = start
        return sentences
    }
}

/// Turns raw model output into a short spoken answer.
enum JarvisAnswerCleaner {
    static func clean(_ raw: String, maxCharacters: Int = 700) -> String {
        // LaTeX (\frac{x^3}{3}) becomes plain notation (x³/3) before anything else.
        var text = JarvisSpokenMath.plainMath(raw)
        // A model that thinks aloud wraps it in <think>…</think>: only the answer is kept.
        text = text.replacingRegex(#"(?s)<think>.*?</think>"#, with: "")
        if let open = text.range(of: "<think>") {
            text = String(text[..<open.lowerBound])
        }
        for marker in ["<|im_end|>", "<|im_start|>", "<|endoftext|>"] {
            if let range = text.range(of: marker) {
                text = String(text[..<range.lowerBound])
            }
        }
        for symbol in ["**", "__", "`", "#"] {
            text = text.replacingOccurrences(of: symbol, with: "")
        }
        let lines = text.components(separatedBy: .newlines).map { line -> String in
            var value = line.trimmingCharacters(in: .whitespaces)
            for bullet in ["- ", "* ", "• ", "– "] where value.hasPrefix(bullet) {
                value = String(value.dropFirst(bullet.count))
            }
            return value
        }
        text = lines.filter { !$0.isEmpty }.joined(separator: " ")
        text = text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        guard text.count > maxCharacters else { return text }
        let limited = String(text.prefix(maxCharacters))
        if let end = limited.lastIndex(where: { ".!?…".contains($0) }) {
            return String(limited[...end])
        }
        return limited + "…"
    }
}

// MARK: - Errors

enum JarvisBrainError: Error, Equatable {
    case unsupportedDevice
    case notInstalled
    case disabled
    case modelLoadFailed
    case generationFailed(String)
    case emptyAnswer
    case cancelled
    case notEnoughMemory(available: Int64, required: Int64)

    var message: String {
        switch self {
        case .notEnoughMemory(let available, let required):
            return "Pas assez de mémoire libre pour charger ce cerveau : \(JarvisLocalModel.gigabytes(available)) disponibles, il en faut environ \(JarvisLocalModel.gigabytes(required)). Fermez d'autres apps et réessayez, ou choisissez le cerveau Standard dans les Réglages."
        case .unsupportedDevice:
            return "Le cerveau local fonctionne sur iPhone, pas dans le simulateur."
        case .notInstalled:
            return "Pour répondre aux questions libres, installez le cerveau local : Réglages, puis Cerveau local. Il fait 1,1 Go et se télécharge une seule fois."
        case .disabled:
            return "Les réponses aux questions libres sont désactivées dans les Réglages."
        case .modelLoadFailed:
            return "Je n'ai pas pu charger le cerveau local. Fermez d'autres apps puis réessayez, ou réinstallez-le dans les Réglages."
        case .generationFailed:
            return "Le cerveau local a rencontré une erreur. Réessayez."
        case .emptyAnswer:
            return "Je n'ai pas trouvé quoi répondre. Pouvez-vous reformuler ?"
        case .cancelled:
            return "Réponse interrompue."
        }
    }
}

// MARK: - Engine (iPhone builds only)

#if canImport(llama)
/// Thin wrapper around the llama.cpp C API. Used only on the brain's serial queue.
final class JarvisLlamaEngine {
    let contextLength: Int32 = 2_048
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var vocab: OpaquePointer?

    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()

    init(modelPath: String) throws {
        _ = JarvisLlamaEngine.backend
        var modelParameters = llama_model_default_params()
        modelParameters.n_gpu_layers = 99
        guard let loadedModel = llama_model_load_from_file(modelPath, modelParameters) else {
            throw JarvisBrainError.modelLoadFailed
        }
        var contextParameters = llama_context_default_params()
        contextParameters.n_ctx = UInt32(contextLength)
        contextParameters.n_batch = 512
        contextParameters.n_ubatch = 512
        // Two threads: the model runs on the GPU (Metal); the processor stays for the
        // recognizer, the microphone and Jarvis's voice, which render at the same time.
        let threads: Int32 = 2
        contextParameters.n_threads = threads
        contextParameters.n_threads_batch = threads
        guard let loadedContext = llama_init_from_model(loadedModel, contextParameters) else {
            llama_model_free(loadedModel)
            throw JarvisBrainError.modelLoadFailed
        }
        model = loadedModel
        context = loadedContext
        vocab = llama_model_get_vocab(loadedModel)
    }

    deinit {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
    }

    /// Generates an answer for a complete ChatML prompt. `onText` receives the text
    /// decoded so far; `isCancelled` is checked before every token.
    /// Tokens held in the context (the last prompt and its answer). A new prompt that starts
    /// the same way only computes what differs: the personality and rules, always first
    /// (JarvisChatPrompt.staticPrefix), are not computed again at each question.
    private var cachedTokens: [llama_token] = []

    struct Output {
        var text: String
        var tokens: Int
        var promptTokens: Int
        /// Prompt tokens taken from the previous context instead of being computed.
        var reusedTokens: Int
        /// Seconds from the call to the first token written (prompt computation included).
        var firstToken: Double?
    }

    /// Makes the context hold exactly `tokens`, computing only those after the prefix it shares
    /// with what it already holds; at least the last token is computed, for its predictions.
    private func decodeKeepingSharedPrefix(_ tokens: [llama_token], context: OpaquePointer, isCancelled: () -> Bool = { false }) throws {
        let memory = llama_get_memory(context)
        var shared = 0
        let reusable = min(cachedTokens.count, tokens.count - 1)
        while shared < reusable, cachedTokens[shared] == tokens[shared] { shared += 1 }
        if shared == 0 || !llama_memory_seq_rm(memory, 0, llama_pos(shared), -1) {
            llama_memory_clear(memory, true)
            shared = 0
        }
        cachedTokens = Array(tokens.prefix(shared))
        var start = shared
        while start < tokens.count {
            if isCancelled() { throw JarvisBrainError.cancelled }
            let end = min(start + 512, tokens.count)
            var chunk = Array(tokens[start..<end])
            let status = chunk.withUnsafeMutableBufferPointer { buffer in
                llama_decode(context, llama_batch_get_one(buffer.baseAddress, Int32(buffer.count)))
            }
            guard status == 0 else {
                llama_memory_clear(memory, true)
                cachedTokens = []
                throw JarvisBrainError.generationFailed("prompt decode \(status)")
            }
            cachedTokens += chunk
            start = end
        }
    }

    func generate(prompt: String, maxTokens: Int, isCancelled: () -> Bool, onText: (String) -> Void) throws -> Output {
        guard let context, let vocab else { throw JarvisBrainError.modelLoadFailed }
        let started = Date()

        var promptTokens = try tokenize(prompt, vocab: vocab)
        let limit = Int(contextLength) - maxTokens - 8
        guard limit > 0 else { throw JarvisBrainError.generationFailed("context too small") }
        if promptTokens.count > limit {
            // Last resort (JarvisChatPrompt already keeps the prompt within its budget).
            promptTokens = Array(promptTokens.suffix(limit))
        }
        let reusable = min(cachedTokens.count, promptTokens.count - 1)
        var reused = 0
        while reused < reusable, cachedTokens[reused] == promptTokens[reused] { reused += 1 }
        try decodeKeepingSharedPrefix(promptTokens, context: context, isCancelled: isCancelled)

        let sampler = makeSampler(vocab: vocab)
        defer { llama_sampler_free(sampler) }
        var accumulator = JarvisUTF8Accumulator()
        var piece = [CChar](repeating: 0, count: 256)
        var produced = 0
        var firstToken: Double?
        while produced < maxTokens {
            if isCancelled() { break }
            var token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            produced += 1
            if firstToken == nil { firstToken = Date().timeIntervalSince(started) }
            let count = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if count > 0 {
                accumulator.append(piece[0..<Int(count)].map { UInt8(bitPattern: $0) })
                let partial = accumulator.decodedPrefix
                if partial.contains("<|im_end|>") || partial.contains("<|im_start|>") { break }
                onText(partial)
            }
            let status = withUnsafeMutablePointer(to: &token) { pointer in
                llama_decode(context, llama_batch_get_one(pointer, 1))
            }
            if status != 0 {
                // The context no longer matches what is known of it.
                llama_memory_clear(llama_get_memory(context), true)
                cachedTokens = []
                break
            }
            cachedTokens.append(token)
        }
        if cachedTokens.count >= Int(contextLength) - 8 {
            llama_memory_clear(llama_get_memory(context), true)
            cachedTokens = []
        }
        return Output(text: accumulator.finalText, tokens: produced, promptTokens: promptTokens.count, reusedTokens: reused, firstToken: firstToken)
    }

    private func tokenize(_ text: String, vocab: OpaquePointer) throws -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 16)
        var count = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
        if count < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-count))
            count = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
        }
        guard count > 0 else { throw JarvisBrainError.generationFailed("tokenize \(count)") }
        return Array(tokens.prefix(Int(count)))
    }

    private func makeSampler(vocab: OpaquePointer) -> UnsafeMutablePointer<llama_sampler> {
        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())!
        llama_sampler_chain_add(chain, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.1, 0.0, 0.0))
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.9, 1))
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.6))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(UInt32.random(in: 0...UInt32.max)))
        return chain
    }
}
#endif

// MARK: - Brain

/// Answers open questions with the on-device model. The deterministic French router
/// always runs first; the brain only gets what it could not handle, and never runs
/// actions. Public entry points and callbacks are on the main thread; the model runs
/// on a private serial queue.
final class JarvisLocalBrain {
    static let shared = JarvisLocalBrain()

    enum Availability: Equatable {
        case unsupported
        case notInstalled
        case disabled
        case ready
    }

    struct Measurement: Equatable {
        var loadSeconds: Double?
        var lastTokens = 0
        var lastSeconds: Double = 0
        /// Prompt of the last answer, and the part of it taken from the context already computed.
        var lastPromptTokens = 0
        var lastReusedTokens = 0
        /// Seconds from the question to the first word written (prompt computation included).
        var lastFirstTokenSeconds: Double?
        var tokensPerSecond: Double { lastSeconds > 0 ? Double(lastTokens) / lastSeconds : 0 }
    }

    static var isEngineCompiled: Bool {
        #if canImport(llama)
        return true
        #else
        return false
        #endif
    }

    private let fixedModel: JarvisLocalModel?
    private let fixedDownloader: JarvisModelDownloader?
    /// The model in use: the one chosen in Settings, unless a test fixed it.
    var model: JarvisLocalModel { fixedDownloader?.model ?? fixedModel ?? JarvisLocalModel.selected }
    let maxAnswerTokens = 256
    /// Budget of the next answer (JarvisChatPrompt.answerBudget), set on the main queue.
    private var nextAnswerBudget = 256
    /// How the last open question was answered, for Diagnostics (§25: what was really done).
    private(set) var lastRoute = "aucune question libre depuis le lancement"

    /// The last answer's measures, in words (Diagnostics; docs/BENCHMARKS.md).
    var measurementDescription: String {
        guard measurement.lastTokens > 0 else { return "pas encore de réponse du cerveau de l'iPhone depuis le lancement" }
        func seconds(_ value: Double) -> String { String(format: "%.1f s", value).replacingOccurrences(of: ".", with: ",") }
        var parts: [String] = []
        if let first = measurement.lastFirstTokenSeconds { parts.append("premier mot écrit en \(seconds(first))") }
        parts.append(String(format: "%.0f jetons/s", measurement.tokensPerSecond))
        parts.append("\(measurement.lastPromptTokens) jetons de consigne, dont \(measurement.lastReusedTokens) repris du calcul précédent")
        if let load = measurement.loadSeconds { parts.append("chargement du modèle en \(seconds(load))") }
        return parts.joined(separator: ", ")
    }

    /// Under heat or Low Power Mode, shorter answers (docs/VISION_JARVIS.md §20): the iPhone
    /// stays usable and cools down instead of writing long.
    static func adaptedBudget(_ budget: Int, thermal: ProcessInfo.ThermalState, lowPower: Bool) -> Int {
        switch thermal {
        case .critical: return min(budget, 96)
        case .serious: return min(budget, 160)
        default: return lowPower ? min(budget, 192) : budget
        }
    }
    private var downloader: JarvisModelDownloader { fixedDownloader ?? JarvisModelDownloader.downloader(for: model) }
    private let queue = DispatchQueue(label: "jarvis.local-brain", qos: .userInitiated)
    private var activeTurn: JarvisReasoningTurn?
    var isGenerating: Bool { activeTurn?.isActive == true }
    private(set) var measurement = Measurement()
    #if canImport(llama)
    private var engine: JarvisLlamaEngine?
    /// File of the loaded engine: another brain chosen in Settings is loaded instead.
    private var enginePath: String?
    #endif

    private static let enabledKey = "JarvisXR.localBrainEnabled"

    init(model: JarvisLocalModel? = nil, downloader: JarvisModelDownloader? = nil) {
        self.fixedModel = model
        self.fixedDownloader = downloader
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.unloadIfIdle()
        }
    }

    /// « Répondre aux questions libres » (Réglages). On by default.
    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            NotificationCenter.default.post(name: .jarvisLocalBrainStateChanged, object: nil)
        }
    }

    var availability: Availability {
        guard Self.isEngineCompiled else { return .unsupported }
        guard downloader.isInstalled else { return .notInstalled }
        return isEnabled ? .ready : .disabled
    }

    var statusDescription: String {
        switch availability {
        case .unsupported: return JarvisBrainError.unsupportedDevice.message
        case .notInstalled: return "Non installé. \(model.displayName), \(model.sizeDescription) à télécharger une seule fois (Wi-Fi conseillé)."
        case .disabled: return "Installé, mais désactivé pour les questions libres."
        case .ready:
            var text = "Prêt : \(model.displayName) (\(model.license)), fonctionne sans Internet."
            if measurement.lastTokens > 0 {
                text += String(format: " Dernière réponse : %.0f mots-jetons/s.", measurement.tokensPerSecond)
            }
            let available = Int64(os_proc_available_memory())
            if model.isAdvanced, available > 0 {
                text += " Mémoire libre pour Jarvis : \(JarvisLocalModel.gigabytes(available)) (il faut environ \(JarvisLocalModel.gigabytes(model.requiredMemoryBytes)))."
            }
            return text
        }
    }

    /// Shared entry point for every screen: answers an open question, or explains in
    /// French why it cannot. `onPartial` receives the answer as it is written.
    /// `allowCommands`: the PC's brain may reword a free request into a command the iPhone
    /// knows; the answer then carries `action: reroute` and the command (JarvisBrainCommand).
    func answerOpenQuestion(
        _ question: String,
        context conversation: JarvisConversationContext = .shared,
        profile: JarvisUserProfile = .shared,
        memory: JarvisMemoryStore = .shared,
        pcLink: JarvisPCLink = .shared,
        now: Date = Date(),
        allowCommands: Bool = true,
        onPartial: @escaping (String) -> Void,
        completion: @escaping (JarvisResponse) -> Void
    ) {
        cancel()
        guard !JarvisEmergencyStop.shared.isEngaged else {
            let message = "L'arrêt d'urgence est actif : je ne réfléchis à rien. Dites « reprends » pour reprendre."
            completion(JarvisResponse(status: .unavailable, spokenResponse: message, displayResponse: message))
            return
        }
        // What Jarvis can compute exactly comes first (JarvisCognition): a question that asks only
        // for that result is answered at once, without a model that could get it wrong.
        let facts = JarvisCognition.verifiedFacts(for: question, previousQuestion: conversation.recentTurns.last?.user, now: now)
        if let direct = facts.first?.directAnswer {
            lastRoute = "réponse calculée exactement par Jarvis, sans modèle"
            conversation.recordTurn(user: question, assistant: direct)
            completion(.ok(direct, display: direct + "\n" + facts.map { $0.statement }.joined(separator: "\n"), data: ["reasoning": "verified_fact"]))
            return
        }
        // The same question already answered, still valid: said at once from the memory (§8.3),
        // with where the answer came from on the screen.
        if let kept = JarvisKnowledgeStore.shared.keptAnswer(for: question) {
            lastRoute = "réponse mémorisée redonnée (\(JarvisKnowledgeStore.provenance(of: kept)))"
            conversation.recordTurn(user: question, assistant: kept.text)
            completion(.ok(kept.text, display: kept.text + "\n" + JarvisKnowledgeStore.provenance(of: kept), data: ["memory": "answer_reused"]))
            return
        }
        let turn = JarvisReasoningTurn()
        activeTurn = turn
        turn.onCancel {
            completion(.ok("", display: "", data: ["cancelled": "true"], shouldSpeak: false))
        }
        let usePC = pcLink.isConfigured && pcLink.usesPCBrain
        JarvisAnswerPreparation.run(turn: turn, checkPC: { done in
            if usePC { pcLink.checkReachable(completion: done) } else { done(false) }
        }, lookup: { done in
            guard JarvisInternetSettings.isEnabled, let subject = JarvisWikipediaAnswer.subject(in: question) else {
                done(nil)
                return
            }
            let task = JarvisInternetClient.shared.wikipedia(subject, sentences: usePC ? 6 : 3) { result in
                done(try? result.get())
            }
            turn.onCancel { task?.cancel() }
        }, ready: { [weak self] reachable, article in
            self?.answerWithBrains(question, conversation: conversation, profile: profile, memory: memory, pcLink: pcLink, now: now,
                                   turn: turn, reachable: reachable, article: article, facts: facts, allowCommands: allowCommands && article == nil,
                                   onPartial: onPartial) { answer in
                guard turn.finish() else { return }
                self?.activeTurn = nil
                completion(answer)
            }
        })
    }

    /// What Wikipédia says, when no brain explains it.
    static func wikipediaResponse(_ article: (title: String, extract: String)) -> JarvisResponse {
        let answer = JarvisWikipediaAnswer.summary(article.extract)
        return .ok("D'après Wikipédia : \(answer)", display: "\(article.title) — \(JarvisWikipediaAnswer.cleaned(article.extract))\nSource : Wikipédia")
    }

    /// Jarvis PC's large brain first when it is paired and answers; otherwise the
    /// iPhone's own brain (or Wikipédia's text), so a PC that is off never leaves a
    /// question unanswered.
    private func answerWithBrains(
        _ question: String,
        conversation: JarvisConversationContext,
        profile: JarvisUserProfile,
        memory: JarvisMemoryStore,
        pcLink: JarvisPCLink,
        now: Date,
        turn: JarvisReasoningTurn,
        reachable: Bool,
        article: (title: String, extract: String)? = nil,
        facts: [JarvisVerifiedFact] = [],
        allowCommands: Bool,
        onPartial: @escaping (String) -> Void,
        completion: @escaping (JarvisResponse) -> Void
    ) {
        let withoutPC = { [weak self] in
            guard turn.isActive else { return }
            if let article {
                // The small brain of the iPhone would embroider: Wikipédia's own words instead.
                let response = Self.wikipediaResponse(article)
                self?.lastRoute = "extrait de Wikipédia, sans modèle"
                conversation.recordTurn(user: question, assistant: response.spokenResponse)
                JarvisKnowledgeStore.shared.keepAnswer(question: question, answer: response.spokenResponse, source: "Wikipédia", verified: true)
                completion(response)
            } else {
                self?.answerOnDevice(question, turn: turn, conversation: conversation, profile: profile, memory: memory, now: now, facts: facts,
                                     onPartial: onPartial, completion: completion)
            }
        }
        guard reachable, pcLink.isConfigured, pcLink.usesPCBrain else {
            withoutPC()
            return
        }
        // The PC's brain gets the same verified facts as the iPhone's, first.
        var context = JarvisCognition.contextLines(facts) + JarvisCognition.referenceLines(for: question, history: conversation.recentTurns)
            + conversation.brainContextLines() + profile.brainContextLines(memory: memory)
        if let article {
            context.append("Extrait de Wikipédia sur « \(article.title) » : \(JarvisWikipediaAnswer.cleaned(article.extract))")
        }
        var heardFromPC = false
        let interruptions = conversation.interruptions
        pcLink.ask(question: question, history: conversation.recentTurns, context: context, commands: allowCommands, turn: turn, onPartial: { partial in
            // « COMMANDE: … » is a rewording for the iPhone, never shown or said.
            guard turn.isActive, !JarvisBrainCommand.mayBeCommand(partial) else { return }
            heardFromPC = true
            onPartial(partial)
        }, completion: { result in
            guard turn.isActive else { return }
            switch result {
            case .success(let answer):
                if let command = JarvisBrainCommand.parse(answer) {
                    guard allowCommands else { withoutPC(); return }
                    completion(.ok("", display: "", data: ["action": "reroute", "text": command, "question": question], shouldSpeak: false))
                    return
                }
                let checkedAnswer = JarvisCognition.checked(answer, against: facts)
                self.lastRoute = "cerveau du PC" + (facts.isEmpty ? "" : ", avec \(facts.count) fait(s) calculé(s) par Jarvis") + (article == nil ? "" : " et Wikipédia")
                conversation.recordAnswer(user: question, assistant: checkedAnswer, interruptionsAtRequest: interruptions)
                JarvisKnowledgeStore.shared.keepAnswer(question: question, answer: checkedAnswer, source: article == nil ? "Jarvis PC" : "Jarvis PC et Wikipédia",
                                                        verified: false)
                completion(.ok(checkedAnswer))
            case .failure:
                if heardFromPC {
                    let message = "La liaison avec Jarvis PC s'est coupée pendant la réponse."
                    completion(JarvisResponse(status: .unavailable, spokenResponse: message, displayResponse: message))
                } else {
                    withoutPC()
                }
            }
        })
    }

    private func answerOnDevice(
        _ question: String,
        turn: JarvisReasoningTurn,
        conversation: JarvisConversationContext,
        profile: JarvisUserProfile,
        memory: JarvisMemoryStore,
        now: Date,
        facts: [JarvisVerifiedFact] = [],
        onPartial: @escaping (String) -> Void,
        completion: @escaping (JarvisResponse) -> Void
    ) {
        switch availability {
        case .unsupported:
            completion(JarvisResponse(status: .unavailable, spokenResponse: JarvisBrainError.unsupportedDevice.message, displayResponse: JarvisBrainError.unsupportedDevice.message))
            return
        case .notInstalled:
            completion(.ok(JarvisBrainError.notInstalled.message, display: "J'ai compris : « \(question) ». \(JarvisBrainError.notInstalled.message)"))
            return
        case .disabled:
            completion(JarvisResponse(status: .unavailable, spokenResponse: JarvisBrainError.disabled.message, displayResponse: JarvisBrainError.disabled.message))
            return
        case .ready:
            break
        }
        // In order of what counts most (CONVERSATION_NATURELLE): the exact results, the
        // conversation's facts and corrections, the first name and notes (« Souviens-toi que… »:
        // « Qu'est-ce que je bois le matin ? »), the notes about the question, the memories.
        // Everything stays on the iPhone.
        let context = JarvisCognition.contextLines(facts) + JarvisCognition.referenceLines(for: question, history: conversation.recentTurns)
            + conversation.brainContextLines() + profile.brainContextLines(memory: memory)
            + JarvisCognition.relevantNoteLines(for: question, memory: memory) + JarvisKnowledgeStore.shared.contextLines(for: question)
        let system = JarvisChatPrompt.systemPrompt(now: now, context: context, question: question)
        let prompt = JarvisChatPrompt.chatML(system: system, history: conversation.recentTurns, question: question, skipsThinking: model.thinks)
        let thermal = ProcessInfo.processInfo.thermalState
        nextAnswerBudget = Self.adaptedBudget(JarvisChatPrompt.answerBudget(for: question), thermal: thermal,
                                              lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        let interruptions = conversation.interruptions
        generate(prompt: prompt, turn: turn, onPartial: onPartial) { result in
            guard turn.isActive else { return }
            // A hot iPhone gets its memory and its processor back as soon as the answer is written.
            if thermal == .serious || thermal == .critical { self.unloadIfIdle() }
            switch result {
            case .success(let answer):
                self.lastRoute = "cerveau de l'iPhone (\(self.model.displayName))" + (facts.isEmpty ? "" : ", avec \(facts.count) fait(s) calculé(s) par Jarvis")
                let checkedAnswer = JarvisCognition.checked(answer, against: facts)
                conversation.recordAnswer(user: question, assistant: checkedAnswer, interruptionsAtRequest: interruptions)
                JarvisKnowledgeStore.shared.keepAnswer(question: question, answer: checkedAnswer, source: "le cerveau de l'iPhone", verified: false)
                completion(.ok(checkedAnswer))
            case .failure(let error):
                completion(JarvisResponse(status: .unavailable, spokenResponse: error.message, displayResponse: error.message))
            }
        }
    }

    func cancel() {
        let turn = activeTurn
        activeTurn = nil
        turn?.cancel()
    }

    func unloadIfIdle() {
        guard !isGenerating else { return }
        #if canImport(llama)
        queue.async { [weak self] in
            self?.engine = nil
            self?.enginePath = nil
        }
        #endif
    }

    private func generate(prompt: String, turn: JarvisReasoningTurn, onPartial: @escaping (String) -> Void, completion: @escaping (Result<String, JarvisBrainError>) -> Void) {
        #if canImport(llama)
        let path = downloader.modelFileURL.path
        let requiredMemory = model.requiredMemoryBytes
        let maxTokens = nextAnswerBudget
        queue.async { [weak self] in
            guard let self, turn.isActive else { return }
            var loadSeconds: Double?
            do {
                if self.enginePath != path {
                    // Another brain was chosen in Settings: free the old one first.
                    self.engine = nil
                    self.enginePath = nil
                }
                if self.engine == nil {
                    // Refuse to load rather than let iOS close the app for lack of memory.
                    let available = Int64(os_proc_available_memory())
                    if available > 0, available < requiredMemory {
                        throw JarvisBrainError.notEnoughMemory(available: available, required: requiredMemory)
                    }
                    let loadStart = Date()
                    self.engine = try JarvisLlamaEngine(modelPath: path)
                    self.enginePath = path
                    loadSeconds = Date().timeIntervalSince(loadStart)
                }
                guard let engine = self.engine else { throw JarvisBrainError.modelLoadFailed }
                let start = Date()
                var lastPublished = Date.distantPast
                let output = try engine.generate(
                    prompt: prompt,
                    maxTokens: maxTokens,
                    isCancelled: { !turn.isActive },
                    onText: { partial in
                        let now = Date()
                        guard now.timeIntervalSince(lastPublished) > 0.15 else { return }
                        lastPublished = now
                        // The calculator's operations are replaced by their exact results before anything is shown or said.
                        let cleaned = JarvisAnswerCleaner.clean(JarvisInlineCalculator.resolve(partial, final: false), maxCharacters: maxTokens * 5)
                        DispatchQueue.main.async { if turn.isActive { onPartial(cleaned) } }
                    }
                )
                let seconds = Date().timeIntervalSince(start)
                let answer = JarvisAnswerCleaner.clean(JarvisInlineCalculator.resolve(output.text, final: true), maxCharacters: maxTokens * 5)
                DispatchQueue.main.async {
                    guard turn.isActive else { return }
                    if let loadSeconds { self.measurement.loadSeconds = loadSeconds }
                    self.measurement.lastTokens = output.tokens
                    self.measurement.lastSeconds = seconds
                    self.measurement.lastPromptTokens = output.promptTokens
                    self.measurement.lastReusedTokens = output.reusedTokens
                    self.measurement.lastFirstTokenSeconds = output.firstToken
                    if answer.isEmpty {
                        completion(.failure(.emptyAnswer))
                    } else {
                        completion(.success(answer))
                    }
                    NotificationCenter.default.post(name: .jarvisLocalBrainStateChanged, object: nil)
                }
            } catch let error as JarvisBrainError {
                if error != .cancelled {
                    self.engine = nil
                    self.enginePath = nil
                }
                DispatchQueue.main.async {
                    guard turn.isActive else { return }
                    completion(.failure(error))
                }
            } catch {
                self.engine = nil
                DispatchQueue.main.async {
                    guard turn.isActive else { return }
                    completion(.failure(.generationFailed("\(error)")))
                }
            }
        }
        #else
        completion(.failure(.unsupportedDevice))
        #endif
    }
}
