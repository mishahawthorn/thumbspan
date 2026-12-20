import Testing
import ThumbspanCore
@testable import thumbspan

@MainActor @Suite struct TypingPermissionTests {
    /// A Mac whose answers the test gives, when it chooses.
    final class FakeMac {
        var trusted: Bool
        var waiting: [(Bool?) -> Void] = []
        var asked = 0
        var changes: [TypingAccess] = []
        var permission: TypingPermission!

        init(trusted: Bool, atLaunch: Bool, canBeLimited: Bool = true) {
            self.trusted = trusted
            permission = TypingPermission(
                TypingQuestions(canBeLimited: canBeLimited, atLaunch: atLaunch, isTrusted: { [unowned self] in self.trusted },
                                ask: { [unowned self] done in asked += 1; waiting.append(done) }),
                onChange: { [unowned self] in changes.append($0) })
        }

        func answer(_ unrestricted: Bool?) { waiting.removeFirst()(unrestricted) }
    }

    @Test func noticesAGrantForSomeAppsThenForAll() {
        let mac = FakeMac(trusted: false, atLaunch: false)
        mac.trusted = true
        mac.permission.poll()
        mac.answer(false)
        #expect(mac.permission.access == .someApps)
        // Nothing to notice from here; leaving System Settings asks.
        mac.permission.poll()
        #expect(mac.asked == 1)
        mac.permission.refresh()
        mac.answer(true)
        #expect(mac.changes == [.someApps, .everywhere])
    }

    /// The timer comes round while an answer is slow: no second question, and the answer counts.
    @Test func aSlowAnswerStillCounts() {
        let mac = FakeMac(trusted: false, atLaunch: false)
        mac.trusted = true
        for _ in 0..<5 { mac.permission.poll() }
        mac.answer(true)
        #expect(mac.asked == 1)
        #expect(mac.permission.access == .everywhere)
    }

    @Test func aChangeDuringAQuestionAsksAgain() {
        let mac = FakeMac(trusted: true, atLaunch: false)
        mac.permission.refresh()
        mac.permission.refresh()
        mac.answer(false)
        #expect(mac.asked == 2)
        mac.answer(true)
        #expect(mac.changes == [.everywhere])
    }

    @Test func revokedDuringAQuestion() {
        let mac = FakeMac(trusted: true, atLaunch: true)
        mac.permission.refresh()
        mac.trusted = false
        mac.answer(true)
        #expect(mac.changes == [.none])
    }

    @Test func aFailedQuestionIsRepeatedButNotForever() {
        let mac = FakeMac(trusted: false, atLaunch: false)
        mac.trusted = true
        mac.permission.poll()
        mac.answer(nil)
        mac.answer(false)
        #expect(mac.permission.access == .someApps)

        mac.permission.refresh()
        for _ in 0..<3 { mac.answer(nil) }
        #expect(mac.waiting.isEmpty)
        #expect(mac.permission.access == .someApps)
    }

    @Test func olderSystemsNeverAsk() {
        let mac = FakeMac(trusted: false, atLaunch: false, canBeLimited: false)
        mac.trusted = true
        mac.permission.poll()
        mac.trusted = false
        mac.permission.refresh()
        #expect(mac.asked == 0)
        #expect(mac.changes == [.everywhere, .none])
    }
}
