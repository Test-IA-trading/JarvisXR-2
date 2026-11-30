import Foundation

/// A result Jarvis computed itself: given to the brain before it writes, and checked in its
/// answer. `directAnswer`: what Jarvis says alone when the question asks only for this result.
struct JarvisVerifiedFact: Equatable {
    let statement: String
    let result: String
    let directAnswer: String?
}

/// The local brain's way of thinking (docs/VISION_JARVIS.md §5, §8.3, §12): before the model
/// writes, Jarvis gathers what it knows for sure — the end of an activity, the time between two
/// hours, a margin, a total, a percentage, a calculation — and gives it first, as verified
/// facts; the model understands and phrases. After, the code checks the result is in the
/// answer. A small model reasons; it does not compute. Pure rules, the same for every brain
/// (the iPhone's and the PC's get the same facts).
enum JarvisCognition {
    // MARK: Times and durations in French

    /// Lowercase, no accents, « j'ai » kept whole, « 17:30 » → « 17h30 », number words as
    /// digits (« deux heures quarante » → « 2 heures 40 »): the text times are read in.
    static func timeText(_ question: String) -> String {
        JarvisMathSolver.numbersFromWords(JarvisFrenchCommandRouter.normalize(question))
    }

    /// « De 9 h 15 à 17 h 30 », « à 14:20 », « midi »: minutes since midnight.
    static let clockPattern = #"(?:(\d{1,2})\s*(?:heures?|h|:)\s*(\d{2})?(?![\d])|(midi|minuit))"#
    /// « 2 h 50 », « deux heures et demie », « 45 minutes », « un quart d'heure ».
    static let durationPattern = #"(?:(\d+|une?)\s*(?:heures?|h)(?:\s*(?:et\s+)?(\d{1,2}|demie?|quart)(?:\s*min(?:utes?)?)?)?(?![\d])|(\d+)\s*min(?:utes?)?\b|(?:une\s+)?demie?[\s-]*heure|(un|1|trois|3)\s+quarts?\s+d'?\s*heure)"#

    struct Span {
        let minutes: Int
        let range: NSRange
    }

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern)
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: NSString) -> String? {
        let range = match.range(at: index)
        return range.location == NSNotFound ? nil : text.substring(with: range)
    }

    private static func number(_ word: String?) -> Int {
        guard let word else { return 0 }
        switch word {
        case "un", "une": return 1
        case "demi", "demie": return 30
        case "quart": return 15
        default: return Int(word) ?? 0
        }
    }

    static func durations(in text: String) -> [Span] {
        guard let regex = regex(durationPattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let whole = ns.substring(with: match.range)
            var minutes: Int
            if whole.contains("quart"), whole.contains("heure"), group(match, 1, in: ns) == nil {
                minutes = (["trois", "3"].contains(group(match, 4, in: ns) ?? "") ? 45 : 15)
            } else if whole.contains("demi"), group(match, 1, in: ns) == nil {
                minutes = 30
            } else if let alone = group(match, 3, in: ns) {
                minutes = number(alone)
            } else {
                minutes = 60 * number(group(match, 1, in: ns)) + number(group(match, 2, in: ns))
            }
            return minutes > 0 && minutes < 60 * 48 ? Span(minutes: minutes, range: match.range) : nil
        }
    }

    static func clocks(in text: String) -> [Span] {
        guard let regex = regex(clockPattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            if let word = group(match, 3, in: ns) { return Span(minutes: word == "midi" ? 720 : 0, range: match.range) }
            let hours = number(group(match, 1, in: ns)), minutes = number(group(match, 2, in: ns))
            guard hours < 24, minutes < 60 else { return nil }
            return Span(minutes: 60 * hours + minutes, range: match.range)
        }
    }

    /// The words just before `range` (« à », « vers », « dès »): they tell a clock time from a duration.
    private static func wordBefore(_ range: NSRange, in text: String) -> String {
        let head = (text as NSString).substring(to: range.location).trimmingCharacters(in: .whitespaces)
        let words = head.split(separator: " ").map(String.init)
        return words.suffix(2).joined(separator: " ")
    }

    private static let clockMarkers = ["a", "vers", "des", "depuis", "jusqu'a", "jusqu a", "il est", "est", "partir de", "a partir"]

    static func isClockContext(_ before: String) -> Bool {
        let last = before.split(separator: " ").last.map(String.init) ?? ""
        return clockMarkers.contains(last) || clockMarkers.contains(before)
    }

    static func clockText(_ minutes: Int) -> String {
        let value = ((minutes % 1_440) + 1_440) % 1_440
        let hours = value / 60, rest = value % 60
        return rest == 0 ? "\(hours) h" : String(format: "%d h %02d", hours, rest)
    }

    static func durationText(_ minutes: Int) -> String {
        let value = abs(minutes)
        if value < 60 { return "\(value) minute\(value > 1 ? "s" : "")" }
        let hours = value / 60, rest = value % 60
        return rest == 0 ? "\(hours) h" : String(format: "%d h %02d", hours, rest)
    }

    // MARK: Verified facts

    /// The exact results this request needs, computed from the user's own numbers (this
    /// request and the one before), never guessed. Empty when nothing is to be computed.
    static func verifiedFacts(for question: String, previousQuestion: String? = nil, now: Date = Date(),
                              calendar: Calendar = .current) -> [JarvisVerifiedFact] {
        let text = timeText(question)
        let padded = " \(text) "
        func asks(_ phrases: [String]) -> Bool { phrases.contains { padded.contains(" \($0)") } }
        let short = question.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count <= 30
        // Ranges and approximations are left to the brain, as the PC does (« entre 10 et 20 minutes »).
        let approximate = asks(["environ", "a peu pres", "presque", "au moins", "au plus", "minimum", "maximum"])
        var facts: [JarvisVerifiedFact] = []

        let allClocks = clocks(in: text)
        let allDurations = durations(in: text)
        let interval = regex(#"\b(?:entre|de)\s+"# + clockPattern + #"\s+(?:et|a|jusqu'a)\s+"# + clockPattern)
            .flatMap { $0.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) }

        // « Combien de temps entre 9 h 15 et 17 h 30 ? »
        if let interval, !approximate {
            let inside = clocks(in: (text as NSString).substring(with: interval.range))
            if inside.count == 2 {
                let length = (inside[1].minutes - inside[0].minutes + 1_440) % 1_440
                if length > 0 {
                    let result = durationText(length)
                    let statement = "De \(clockText(inside[0].minutes)) à \(clockText(inside[1].minutes)), il y a exactement \(result)."
                    let direct = short && asks(["combien de temps", "combien d'heures", "combien d heures", "duree", "ca fait combien", "cela fait combien"])
                        ? "Cela fait \(result)." : nil
                    facts.append(JarvisVerifiedFact(statement: statement, result: result, directAnswer: direct))
                }
            }
        }

        // Durations that are not clock times (« à 14 h 20 » is a time, « dure 2 h 50 » a duration).
        let intervalRange = interval?.range
        let clockStarts = allClocks.filter { clock in
            if let intervalRange, NSIntersectionRange(intervalRange, clock.range).length > 0 { return false }
            return isClockContext(wordBefore(clock.range, in: text))
        }
        let spans = allDurations.filter { duration in
            if let intervalRange, NSIntersectionRange(intervalRange, duration.range).length > 0 { return false }
            return !clockStarts.contains { NSIntersectionRange($0.range, duration.range).length > 0 }
        }

        // « Je pars à 14 h 20 et le trajet dure 2 h 50 : j'arrive à quelle heure ? »
        let asksTime = asks(["quelle heure", "a quelle heure", "heure d'arrivee", "heure d arrivee", "arriverai", "arrivera", "arriverons",
                             "finira", "finirai", "terminera", "termine a", "fini a", "sera fini", "sera termine", "il sera"])
        if asksTime, !approximate, !spans.isEmpty, interval == nil {
            let total = spans.reduce(0) { $0 + $1.minutes }
            var start: Int?
            var prefix = "Horaire : "
            if let clock = clockStarts.first {
                start = clock.minutes
            } else if asks(["dans"]) {
                let parts = calendar.dateComponents([.hour, .minute], from: now)
                start = 60 * (parts.hour ?? 0) + (parts.minute ?? 0)
                prefix = "Horaire, à partir de maintenant : "
            }
            if let start {
                let end = clockText(start + total)
                let pieces = spans.count > 1 ? " (" + spans.map { durationText($0.minutes) }.joined(separator: " + ") + ")" : ""
                let statement = "\(prefix)\(clockText(start)) + \(durationText(total))\(pieces) = \(end)."
                let direct: String?
                if !short {
                    direct = nil
                } else if text.contains("arriv") {
                    direct = "Vous arriverez à \(end)."
                } else if text.contains("fini") || text.contains("termin") {
                    direct = "Cela se terminera à \(end)."
                } else {
                    direct = "Il sera \(end)."
                }
                facts.append(JarvisVerifiedFact(statement: statement, result: end, directAnswer: direct))
            }
        }

        // « J'ai 1 h 10 : le musée dure 40 minutes, la balade une heure » (this request and the one before).
        let budgetPattern = #"\b(?:j'ai|j ai|il me reste|il nous reste|je dispose de|on a|nous avons|j'ai encore)\s+(?:encore\s+)?"# + durationPattern
        if !approximate, let budgetRegex = regex(budgetPattern),
           let budget = budgetRegex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           let available = durations(in: (text as NSString).substring(with: budget.range)).first?.minutes {
            var lengths = spans.filter { NSIntersectionRange($0.range, budget.range).length == 0 }.map(\.minutes)
            if lengths.isEmpty, let previousQuestion {
                lengths = durations(in: timeText(previousQuestion)).map(\.minutes)
            }
            var seen = Set<Int>()
            for length in lengths where length != available && seen.insert(length).inserted {
                let margin = available - length
                let result = durationText(margin)
                let statement = margin >= 0
                    ? "Avec \(durationText(available)) disponibles, une activité de \(durationText(length)) laisse une marge de \(result)."
                    : "Avec \(durationText(available)) disponibles, une activité de \(durationText(length)) dépasse de \(result) : il manque \(result)."
                facts.append(JarvisVerifiedFact(statement: statement, result: result, directAnswer: nil))
            }
        }

        // « Le film dure 2 h 10 et le trajet 40 minutes : ça fait combien en tout ? »
        if spans.count >= 2, !approximate, asks(["en tout", "au total", "total", "ensemble", "cumule", "additionne"]) {
            let total = spans.reduce(0) { $0 + $1.minutes }
            let result = durationText(total)
            let statement = spans.map { durationText($0.minutes) }.joined(separator: " + ") + " = \(result)."
            facts.append(JarvisVerifiedFact(statement: "Durées additionnées : \(statement)", result: result,
                                            directAnswer: short ? "Cela fait \(result) en tout." : nil))
        }

        // « Combien font 20 % de 85 ? »
        let math = JarvisMathSolver.prepare(question)
        if let percent = regex(#"(\d+(?:\.\d+)?)\s*(?:%|pour ?cents?|pourcents?)\s*(?:de|d'|d' |sur)\s*(\d+(?:\.\d+)?)"#)?
            .firstMatch(in: math, range: NSRange(location: 0, length: (math as NSString).length)) {
            let ns = math as NSString
            if let rate = Double(ns.substring(with: percent.range(at: 1))), let base = Double(ns.substring(with: percent.range(at: 2))) {
                let value = JarvisMathSolver.resultText(rate * base / 100).display
                let statement = "\(JarvisMathSolver.writtenNumber(ns.substring(with: percent.range(at: 1)))) % de \(JarvisMathSolver.writtenNumber(ns.substring(with: percent.range(at: 2)))) = \(value)."
                facts.append(JarvisVerifiedFact(statement: statement, result: value, directAnswer: short ? "Cela fait \(value)." : nil))
            }
        }

        // A calculation the solver reads in the request itself (« … 3,5 fois 12 … »), only when
        // the request speaks of calculating: a time or a date is not an operation.
        let calculates = asks(["combien font", "combien fait", "calcule", "fois", "divise", "multiplie", "puissance", "racine"])
            || text.contains { "+*/×÷".contains($0) }
        if facts.isEmpty, !approximate, calculates, let solved = JarvisMathSolver.answer(to: question) {
            facts.append(JarvisVerifiedFact(statement: "Calcul exact : \(solved.display)", result: solved.display, directAnswer: nil))
        }
        return facts
    }

    // MARK: References to what was just listed (CONVERSATION_NATURELLE: « et la deuxième ? »)

    static let ordinals: [(words: [String], index: Int)] = [
        (["premier", "premiere", "1er", "1re"], 0), (["deuxieme", "second", "seconde", "2e"], 1), (["troisieme", "3e"], 2),
        (["quatrieme", "4e"], 3), (["cinquieme", "5e"], 4), (["dernier", "derniere"], -1),
    ]

    /// The items of the last list said in `text`: after a colon (« trois options : le musée,
    /// la balade et le cinéma »), or a short choice (« le musée ou la balade ? »).
    static func listedItems(in text: String) -> [String] {
        let clean = text.replacingOccurrences(of: "\n", with: " ")
        func split(_ part: String) -> [String] {
            var pieces = part.components(separatedBy: ", ")
            if let last = pieces.popLast() {
                pieces += last.components(separatedBy: " et ").flatMap { $0.components(separatedBy: " ou ") }
            }
            return pieces.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .?!;…")) }.filter { !$0.isEmpty }
        }
        if let colon = clean.range(of: ":", options: .backwards) {
            var after = String(clean[colon.upperBound...])
            if let end = after.range(of: #"[.!?](\s|$)"#, options: .regularExpression) { after = String(after[..<end.lowerBound]) }
            let items = split(after)
            if (2...6).contains(items.count), items.allSatisfy({ $0.count <= 60 }) { return items }
        }
        let words = clean.split(separator: " ")
        if words.count <= 12, clean.components(separatedBy: " ou ").count == 2 {
            let items = split(clean)
            if items.count == 2, items.allSatisfy({ $0.count <= 60 }) { return items }
        }
        return []
    }

    /// « la deuxième », « le dernier », « l'autre »: what it designates in the list said just
    /// before, written out for the brain (nil words, nothing added).
    static func referenceLines(for question: String, history: [JarvisChatTurn]) -> [String] {
        let request = " " + JarvisFrenchCommandRouter.normalize(question) + " "
        // « la deuxième », « le dernier », not « ma première voiture »; every one of them
        // (« compare la dernière à la première »).
        let indices = ordinals.filter { entry in
            entry.words.contains { request.contains(" le \($0) ") || request.contains(" la \($0) ") }
        }.map { $0.index }
        let other = request.contains(" l'autre ") || request.contains(" l autre ")
        guard !indices.isEmpty || other else { return [] }
        var items: [String] = []
        for turn in history.reversed() {
            items = listedItems(in: turn.assistant)
            if items.isEmpty { items = listedItems(in: turn.user) }
            if !items.isEmpty { break }
        }
        guard !items.isEmpty else { return [] }
        let list = items.joined(separator: " ; ")
        if !indices.isEmpty {
            return indices.compactMap { index in
                let position = index < 0 ? items.count - 1 : index
                guard position < items.count else { return nil }
                return "Référence de l'utilisateur : l'élément \(position + 1) de la liste citée juste avant (\(list)) est « \(items[position]) »."
            }
        }
        guard items.count == 2 else { return [] }
        return ["Référence de l'utilisateur : « l'autre » désigne celui des deux éléments cités juste avant (\(list)) dont on ne vient pas de parler."]
    }

    /// The notes the person dictated that share words or lemmas with the question (« ma
    /// voiture » finds « la voiture est au niveau -2 »), for the brain, at most three.
    static func relevantNoteLines(for question: String, memory: JarvisMemoryStore) -> [String] {
        let asked = JarvisKnowledgeStore.words(of: question)
        guard !asked.isEmpty else { return [] }
        let ranked = memory.loadNotes()
            .filter { !$0.text.hasPrefix(JarvisFrenchCommandRouter.trialNotePrefix) }
            .map { note in (note, JarvisKnowledgeStore.words(of: note.text).intersection(asked).count) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .prefix(3)
        guard !ranked.isEmpty else { return [] }
        return ["Notes de l'utilisateur en rapport avec la question :"] + ranked.map { "• " + String($0.0.text.prefix(200)) }
    }

    /// The facts for the brain's context, first of all (CONVERSATION_NATURELLE: confirmed results).
    static func contextLines(_ facts: [JarvisVerifiedFact]) -> [String] {
        guard !facts.isEmpty else { return [] }
        return ["Faits vérifiés, calculés exactement par Jarvis à partir des nombres de l'utilisateur ; utilise-les tels quels, sans refaire le calcul :"]
            + facts.map { "• \($0.statement)" }
    }

    /// After the brain wrote: a computed result missing from its answer is added, never hidden.
    static func checked(_ answer: String, against facts: [JarvisVerifiedFact]) -> String {
        guard let fact = facts.first, !answer.isEmpty else { return answer }
        func squeezed(_ text: String) -> String {
            text.lowercased().replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: " ", with: "")
        }
        guard !squeezed(answer).contains(squeezed(fact.result)) else { return answer }
        return answer + " Mon calcul exact : " + fact.statement
    }
}

/// The brain's calculator (docs/VISION_JARVIS.md §12: verify, do not guess): the model writes
/// an operation as [[CALC: 3*12-5]] and Jarvis puts the exact result in its place, before the
/// answer is shown or said. An operation still being written is held back.
enum JarvisInlineCalculator {
    static let pattern = #"\[\[\s*CALC\s*:\s*([^\]\[]{1,80})\]\]"#

    static func resolve(_ text: String, final: Bool) -> String {
        guard text.contains("[[") else { return text }
        var output = text
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                let expression = ns.substring(with: match.range(at: 1))
                let replacement = evaluate(expression).map { JarvisMathSolver.resultText($0).display }
                    ?? expression.trimmingCharacters(in: .whitespaces)
                output = (output as NSString).replacingCharacters(in: match.range, with: replacement)
            }
        }
        // An operation not closed yet: nothing of it is shown or said before its result.
        if let open = output.range(of: "[[", options: .backwards), output.range(of: "]]", range: open.upperBound..<output.endIndex) == nil {
            output = final ? output.replacingOccurrences(of: "[[", with: "").replacingOccurrences(of: "CALC:", with: "") : String(output[..<open.lowerBound])
        }
        return output
    }

    /// + - * / ^ and parentheses on decimal numbers (« 3,5 » or « 3.5 », « × », « ÷ »); nil
    /// for anything else or a division by zero.
    static func evaluate(_ expression: String) -> Double? {
        var parser = Parser(Array(expression.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: ".")))
        guard let value = parser.sum(), parser.atEnd, value.isFinite else { return nil }
        return value
    }

    private struct Parser {
        let characters: [Character]
        var index = 0

        init(_ characters: [Character]) { self.characters = characters }

        var atEnd: Bool {
            var probe = self
            probe.skipSpaces()
            return probe.index >= probe.characters.count
        }

        mutating func skipSpaces() {
            while index < characters.count, characters[index] == " " { index += 1 }
        }

        mutating func peek() -> Character? {
            skipSpaces()
            return index < characters.count ? characters[index] : nil
        }

        mutating func sum() -> Double? {
            guard var value = product() else { return nil }
            while let next = peek(), next == "+" || next == "-" {
                index += 1
                guard let right = product() else { return nil }
                value = next == "+" ? value + right : value - right
            }
            return value
        }

        mutating func product() -> Double? {
            guard var value = power() else { return nil }
            while let next = peek(), next == "*" || next == "/" || next == "x" {
                index += 1
                guard let right = power() else { return nil }
                if next == "/" {
                    guard right != 0 else { return nil }
                    value /= right
                } else {
                    value *= right
                }
            }
            return value
        }

        mutating func power() -> Double? {
            guard let base = unary() else { return nil }
            if peek() == "^" {
                index += 1
                guard let exponent = power() else { return nil }
                return pow(base, exponent)
            }
            return base
        }

        mutating func unary() -> Double? {
            if peek() == "-" {
                index += 1
                return unary().map { -$0 }
            }
            return primary()
        }

        mutating func primary() -> Double? {
            guard let next = peek() else { return nil }
            if next == "(" {
                index += 1
                guard let value = sum(), peek() == ")" else { return nil }
                index += 1
                return value
            }
            var digits = ""
            while index < characters.count, characters[index].isNumber || characters[index] == "." {
                digits.append(characters[index])
                index += 1
            }
            return Double(digits)
        }
    }
}
