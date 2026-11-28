import Foundation

/// One user-requested index scan at utility priority. Only note IDs and the query
/// survive suspension. Reading the result always resolves IDs against current notes.
final class JarvisNoteResearch {
    private struct Job: Codable {
        var query: String
        var matches: [UUID]?
    }

    private let defaults: UserDefaults
    private let key = "JarvisXR.noteResearch"
    private let queue = DispatchQueue(label: "jarvis.notes.research", qos: .utility)
    private var active: JarvisReasoningTurn?
    private var job: Job?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key) { job = try? JSONDecoder().decode(Job.self, from: data) }
    }

    func pause() {
        active?.cancel()
        active = nil
    }

    func erase() {
        pause()
        job = nil
        defaults.removeObject(forKey: key)
    }

    private func save(_ value: Job) {
        job = value
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    func respond(to words: String, original: String, memory: JarvisMemoryStore) -> String? {
        switch words {
        case "suspends la recherche", "mets la recherche en pause":
            guard active != nil else { return "Aucune recherche en cours." }
            pause()
            return "Recherche suspendue."
        case "annule la recherche":
            erase()
            return "La recherche est effacée."
        case "reprends la recherche":
            guard let job, job.matches == nil, active == nil else { return "Aucune recherche à reprendre." }
            start(job.query, memory: memory)
            return "Je reprends la recherche dans vos notes."
        case "etat de la recherche", "resultat de la recherche", "le resultat de la recherche", "ou en est la recherche":
            guard let job else { return "Aucune recherche enregistrée." }
            guard let matches = job.matches else {
                return active == nil ? "Recherche suspendue. Dites « reprends la recherche »." : "Je cherche encore dans vos notes."
            }
            let ids = Set(matches)
            let lines = memory.loadNotes().filter { ids.contains($0.id) }.map(\.text)
            return lines.isEmpty ? "Je n’ai trouvé aucune note correspondante." : lines.joined(separator: "\n")
        default:
            let pattern = #"(?i)^(?:jarvis[ ,]+)?cherche en (?:arrière|arriere)[ -]plan dans mes notes\s+(?:sur\s+)?(.+?)[.!?]?$"#
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: original, range: NSRange(original.startIndex..., in: original)),
                  let range = Range(match.range(at: 1), in: original) else { return nil }
            let query = String(original[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !JarvisKnowledgeStore.tokens(query).isEmpty else { return "Quel sujet dois-je chercher ?" }
            guard active == nil, job == nil || job?.matches != nil else {
                return "Une recherche est déjà enregistrée. Dites « annule la recherche » pour la remplacer."
            }
            start(query, memory: memory)
            return "Je cherche dans vos notes. Vous pouvez continuer à me parler puis demander le résultat de la recherche."
        }
    }

    private func start(_ query: String, memory: JarvisMemoryStore) {
        let turn = JarvisReasoningTurn()
        active = turn
        save(Job(query: query, matches: nil))
        queue.async { [weak self] in
            guard turn.isActive else { return }
            var result: [UUID]?
            if let notes = try? memory.readNotesForResearch() {
                let terms = Set(JarvisKnowledgeStore.tokens(query))
                var matches: [UUID] = []
                for note in notes {
                    guard turn.isActive else { return }
                    if terms.isSubset(of: Set(JarvisKnowledgeStore.tokens(note.text))) {
                        matches.append(note.id)
                        if matches.count == 5 { break }
                    }
                }
                result = matches
            }
            let matches = result
            DispatchQueue.main.async {
                guard let self, turn.finish() else { return }
                self.active = nil
                self.save(Job(query: query, matches: matches))
            }
        }
    }
}
