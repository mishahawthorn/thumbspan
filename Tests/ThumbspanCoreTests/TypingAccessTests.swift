import Testing
import ThumbspanCore

@Suite struct TypingAccessTests {
    @Test func noPermissionMeansNoTyping() {
        for unrestricted in [true, false, nil] {
            for canBeLimited in [true, false] {
                #expect(TypingAccess(trusted: false, unrestricted: unrestricted, canBeLimited: canBeLimited) == .none)
            }
        }
    }

    /// Trusted, but only for chosen apps: not a full permission.
    @Test func chosenAppsOnlyIsNotEverywhere() {
        #expect(TypingAccess(trusted: true, unrestricted: false, canBeLimited: true) == .someApps)
        #expect(TypingAccess(trusted: true, unrestricted: true, canBeLimited: true) == .everywhere)
    }

    /// Before 27.3 the second answer may only be out of date.
    @Test func olderSystemsGoByTrustAlone() {
        #expect(TypingAccess(trusted: true, unrestricted: false, canBeLimited: false) == .everywhere)
    }

    @Test func anUnansweredQuestionIsNotAWarning() {
        #expect(TypingAccess(trusted: true, unrestricted: nil, canBeLimited: true) == .everywhere)
    }
}
