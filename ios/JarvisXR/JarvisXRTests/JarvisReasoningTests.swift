import Foundation
import XCTest
@testable import JarvisXR

final class JarvisReasoningTests: XCTestCase {
    func testCancelledTurnDiscardsPendingLookup() {
        let turn = JarvisReasoningTurn()
        var pc: ((Bool) -> Void)?
        var lookup: ((JarvisAnswerPreparation.Article?) -> Void)?
        var callbacks = 0
        JarvisAnswerPreparation.run(turn: turn, checkPC: { pc = $0 }, lookup: { lookup = $0 }) { _, _ in
            XCTFail("Cancelled turn delivered")
        }
        turn.onCancel { callbacks += 1 }
        pc?(true)
        turn.cancel()
        lookup?(nil)
        turn.cancel()
        turn.onCancel { callbacks += 1 }
        XCTAssertEqual(callbacks, 2)
        XCTAssertFalse(turn.finish())
    }

    func testProcedureSurvivesReloadAndNeverSyncsOrLearnsItsExample() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = JarvisKnowledgeStore(folder: folder)
        let input = "Apprends la méthode Départ : J’aime le café. Ferme la porte."
        XCTAssertNotNil(first.procedureResponse(for: input))
        XCTAssertTrue(first.learn(said: input).isEmpty)
        let loaded = JarvisKnowledgeStore(folder: folder)
        XCTAssertEqual(loaded.procedureResponse(for: "Relis la méthode départ"), "J’aime le café. Ferme la porte.")
        XCTAssertTrue(loaded.syncPayload().isEmpty)
        XCTAssertNotNil(loaded.procedureResponse(for: "Modifie la méthode départ : Prends les clés."))
        XCTAssertEqual(loaded.notes.count, 1)
        XCTAssertNotNil(loaded.procedureResponse(for: "Oublie la méthode départ"))
        XCTAssertTrue(JarvisKnowledgeStore(folder: folder).notes.isEmpty)
    }

    func testPausedNoteSearchCanResumeAfterRestartAndErase() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = JarvisMemoryStore(defaults: defaults)
        _ = memory.saveNote("Essai du prototype Azur")
        let phrase = "Cherche en arrière-plan dans mes notes sur Azur"
        XCTAssertNotNil(memory.research.respond(to: "", original: phrase, memory: memory))
        memory.research.pause()
        let restarted = JarvisMemoryStore(defaults: defaults)
        func request(_ value: String) -> String? {
            restarted.research.respond(to: value, original: value, memory: restarted)
        }
        XCTAssertTrue(request("etat de la recherche")?.contains("suspendue") == true)
        XCTAssertNotNil(request("reprends la recherche"))
        let ready = NSPredicate { _, _ in request("resultat de la recherche") == "Essai du prototype Azur" }
        expectation(for: ready, evaluatedWith: nil)
        waitForExpectations(timeout: 3)
        restarted.clearNotes()
        XCTAssertEqual(request("etat de la recherche"), "Aucune recherche enregistrée.")
    }
}
