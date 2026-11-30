import XCTest
@testable import JarvisXR

/// The local brain's way of thinking (docs/DECISIONS.md D9): exact results before the model,
/// the calculator inside its answer, the check after. The same sentences pass in the Python
/// port used without a Swift compiler.
final class JarvisCognitionTests: XCTestCase {
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14, minute: 20))!

    private func first(_ question: String, previous: String? = nil) -> JarvisVerifiedFact? {
        JarvisCognition.verifiedFacts(for: question, previousQuestion: previous, now: now).first
    }

    func testTimesAndDurationsAreComputedNotGuessed() {
        let arrival = first("Je pars à quatorze heures vingt et le trajet dure deux heures cinquante, j'arrive à quelle heure ?")
        XCTAssertEqual(arrival?.result, "17 h 10")
        XCTAssertEqual(arrival?.directAnswer, "Vous arriverez à 17 h 10.")
        XCTAssertEqual(first("Combien de temps entre 9h15 et 17:30 ?")?.directAnswer, "Cela fait 8 h 15.")
        XCTAssertEqual(first("De 22 h à 6 h 30, ça fait combien de temps ?")?.result, "8 h 30", "over midnight")
        XCTAssertEqual(first("Dans 2 heures 50, il sera quelle heure ?")?.directAnswer, "Il sera 17 h 10.")
        let meeting = first("Je commence à 9 h, la réunion dure une heure et demie puis une pause d'un quart d'heure, je finirai à quelle heure ?")
        XCTAssertEqual(meeting?.directAnswer, "Cela se terminera à 10 h 45.")
        XCTAssertEqual(first("Le film dure 2 h 10 et le trajet 40 minutes, ça fait combien en tout ?")?.directAnswer, "Cela fait 2 h 50 en tout.")
    }

    func testAMarginUsesTheDurationsOfTheTurnBefore() {
        let facts = JarvisCognition.verifiedFacts(for: "Et si finalement j'ai une heure dix ?",
                                                  previousQuestion: "Le musée dure quarante minutes, la balade une heure.", now: now)
        XCTAssertEqual(facts.map(\.result), ["30 minutes", "10 minutes"])
        XCTAssertNil(facts.first?.directAnswer, "which activity is meant stays for the brain to say")
    }

    func testPercentagesAndNothingWhenNothingIsToCompute() {
        XCTAssertEqual(first("Combien font 20 % de 85 ?")?.directAnswer, "Cela fait 17.")
        XCTAssertEqual(first("Combien font 12,5 % de 80 ?")?.result, "10")
        XCTAssertNil(first("Quelle est la capitale de la France ?"))
        XCTAssertNil(first("Le train part vers environ 14 h et dure 2 h, j'arrive à quelle heure ?"), "an approximation is not computed")
    }

    func testTheBrainsCalculatorGivesExactResults() {
        XCTAssertEqual(JarvisInlineCalculator.evaluate("3*12-5"), 31)
        XCTAssertEqual(JarvisInlineCalculator.evaluate("2^10"), 1_024)
        XCTAssertEqual(JarvisInlineCalculator.evaluate("(1,5+2)×4"), 14)
        XCTAssertNil(JarvisInlineCalculator.evaluate("3/0"))
        XCTAssertNil(JarvisInlineCalculator.evaluate("3 boîtes"))
        XCTAssertEqual(JarvisInlineCalculator.resolve("Il vous reste [[CALC: 3*12-5]] œufs.", final: true), "Il vous reste 31 œufs.")
        XCTAssertEqual(JarvisInlineCalculator.resolve("Il vous reste [[CALC: 3*1", final: false), "Il vous reste ", "nothing of an unfinished operation is said")
        XCTAssertEqual(JarvisInlineCalculator.resolve("Il faut [[CALC: 3 boîtes]] ici.", final: true), "Il faut 3 boîtes ici.")
    }

    func testAComputedResultMissingFromTheAnswerIsAdded() {
        let fact = JarvisVerifiedFact(statement: "Horaire : 14 h 20 + 2 h 50 = 17 h 10.", result: "17 h 10", directAnswer: nil)
        XCTAssertEqual(JarvisCognition.checked("Vous arriverez à 17h10.", against: [fact]), "Vous arriverez à 17h10.")
        XCTAssertTrue(JarvisCognition.checked("Vous arriverez vers 17 h.", against: [fact]).hasSuffix("Mon calcul exact : Horaire : 14 h 20 + 2 h 50 = 17 h 10."))
        XCTAssertEqual(JarvisCognition.checked("Bonjour.", against: []), "Bonjour.")
        XCTAssertTrue(JarvisCognition.contextLines([fact]).first?.contains("Faits vérifiés") == true)
    }

    func testTheSecondAndTheOtherAreFoundInTheListJustSaid() {
        let proposals = [JarvisChatTurn(user: "Que faire cet après-midi ?", assistant: "Je vous propose trois options : le musée, la balade au parc et le cinéma.")]
        XCTAssertEqual(JarvisCognition.listedItems(in: proposals[0].assistant), ["le musée", "la balade au parc", "le cinéma"])
        XCTAssertTrue(JarvisCognition.referenceLines(for: "Et la deuxième ?", history: proposals).first?.contains("« la balade au parc »") == true)
        let both = JarvisCognition.referenceLines(for: "Compare la dernière à la première", history: proposals)
        XCTAssertEqual(both.count, 2)
        XCTAssertTrue(both.joined().contains("« le musée »") && both.joined().contains("« le cinéma »"))
        let choice = [JarvisChatTurn(user: "Le musée ou la balade ?", assistant: "Le musée tient dans vos quarante-cinq minutes.")]
        XCTAssertTrue(JarvisCognition.referenceLines(for: "Et l'autre ?", history: choice).first?.contains("Le musée ; la balade") == true)
        XCTAssertTrue(JarvisCognition.referenceLines(for: "C'est ma première voiture", history: proposals).isEmpty)
        XCTAssertTrue(JarvisCognition.referenceLines(for: "Et la deuxième ?", history: [JarvisChatTurn(user: "Bonjour", assistant: "Bonjour, Monsieur.")]).isEmpty)
        XCTAssertTrue(JarvisCognition.listedItems(in: "Le train part à 14:20, le bus à 15:10.").isEmpty, "a time is not a list")
    }

    func testAHotOrSavingIPhoneWritesShorterAnswers() {
        XCTAssertEqual(JarvisLocalBrain.adaptedBudget(384, thermal: .nominal, lowPower: false), 384)
        XCTAssertEqual(JarvisLocalBrain.adaptedBudget(384, thermal: .nominal, lowPower: true), 192)
        XCTAssertEqual(JarvisLocalBrain.adaptedBudget(384, thermal: .serious, lowPower: false), 160)
        XCTAssertEqual(JarvisLocalBrain.adaptedBudget(384, thermal: .critical, lowPower: true), 96)
        XCTAssertEqual(JarvisLocalBrain.adaptedBudget(128, thermal: .serious, lowPower: false), 128, "a short answer stays as it is")
        XCTAssertTrue(JarvisLocalBrain(downloader: JarvisModelDownloader(model: .qwen35_2B, directory: FileManager.default.temporaryDirectory))
            .measurementDescription.contains("pas encore"), "Diagnostics never shows a measure that was not taken")
    }

    func testTheBrainIsToldToUseTheFactsAndTheCalculator() {
        let system = JarvisChatPrompt.systemPrompt(now: now, context: [])
        XCTAssertTrue(system.contains("[[CALC:") && system.contains("Faits vérifiés"))
        XCTAssertTrue(JarvisChatPrompt.staticPrefix.contains("[[CALC:"), "a fixed rule, reused from one question to the next")
    }
}
