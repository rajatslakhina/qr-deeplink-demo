import Foundation
import Testing
@testable import QRDeepLinkDemo

@MainActor
final class FakePasteboard: Pasteboard {
    var stored: String?
    var denyRead = false
    var string: String? {
        get { denyRead ? nil : stored }
        set { stored = newValue }
    }
    var hasStrings: Bool { stored != nil }
    func clear() { stored = nil }
}

@MainActor
struct ClipboardHandoffTests {
    let now = Date(timeIntervalSince1970: 1_765_000_000)

    private func makeHandoff(_ board: FakePasteboard) -> ClipboardHandoff {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        return ClipboardHandoff(pasteboard: board, defaults: defaults, now: { now })
    }

    @Test func claimsOurTokenOnceAndClearsClipboard() {
        let board = FakePasteboard()
        board.string = QRPayload.makeToken(query: "src=poster&ref=r9", copiedAt: now)
        let handoff = makeHandoff(board)

        guard case .token(.valid(let p)) = handoff.claimOnFirstLaunch() else { Issue.record("expected payload"); return }
        #expect(p.referrer == "r9")
        #expect(board.string == nil)

        board.string = QRPayload.makeToken(query: "src=again", copiedAt: now)
        #expect(handoff.claimOnFirstLaunch() == .nothing, "runs only once per install")
        #expect(board.string != nil)
    }

    @Test func leavesForeignClipboardAlone() {
        let board = FakePasteboard()
        board.string = "someone's copied text"
        #expect(makeHandoff(board).claimOnFirstLaunch() == .token(.notOurs))
        #expect(board.string == "someone's copied text")
    }

    @Test func clearsExpiredToken() {
        let board = FakePasteboard()
        board.string = QRPayload.makeToken(query: "src=a", copiedAt: now.addingTimeInterval(-2 * QRPayload.tokenLifetime))
        #expect(makeHandoff(board).claimOnFirstLaunch() == .token(.expired))
        #expect(board.string == nil)
    }

    @Test func resetAllowsAnotherCheck() {
        let board = FakePasteboard()
        let handoff = makeHandoff(board)
        _ = handoff.claimOnFirstLaunch()
        handoff.reset()
        board.string = QRPayload.makeToken(query: "src=b", copiedAt: now)
        guard case .token(.valid) = handoff.claimOnFirstLaunch() else { Issue.record("expected payload after reset"); return }
    }

    @Test func deepLinkWithHandoffMarkerClearsClipboard() throws {
        let board = FakePasteboard()
        board.string = "token"
        makeHandoff(board).clearAfterDeepLink(try #require(URL(string: "qrdemo://open?src=a&_h=1")))
        #expect(board.string == nil)
    }

    @Test func deepLinkWithoutMarkerKeepsClipboard() throws {
        let board = FakePasteboard()
        board.string = "user text"
        makeHandoff(board).clearAfterDeepLink(try #require(URL(string: "qrdemo://open?src=a")))
        #expect(board.string == "user text")
    }

    @Test func emptyClipboardReportsNothing() {
        #expect(makeHandoff(FakePasteboard()).claimOnFirstLaunch() == .nothing)
    }

    @Test func refusedReadFallsBackToPasteButton() {
        let board = FakePasteboard()
        board.string = QRPayload.makeToken(query: "src=poster", copiedAt: now)
        board.denyRead = true
        let handoff = makeHandoff(board)
        #expect(handoff.claimOnFirstLaunch() == .readDenied)
        #expect(board.stored != nil, "nothing cleared before the user pastes")

        // The PasteButton delivers the text; the claim decodes it and clears the clipboard.
        guard case .valid(let p) = handoff.claim(board.stored!) else { Issue.record("expected payload"); return }
        #expect(p.source == "poster")
        #expect(board.stored == nil)
    }

    @Test func pastedForeignTextIsLeftAlone() {
        let board = FakePasteboard()
        board.string = "shopping list"
        #expect(makeHandoff(board).claim("shopping list") == .notOurs)
        #expect(board.stored == "shopping list")
    }
}
