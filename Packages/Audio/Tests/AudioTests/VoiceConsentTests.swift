import Foundation
import Testing
@testable import Audio

struct VoiceConsentStoreTests {
    private func store() -> (VoiceConsentStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: "VoiceConsentStoreTests.\(UUID().uuidString)")!
        return (VoiceConsentStore(defaults: defaults), defaults)
    }

    @Test func askedUntilGrantedThenRemembered() {
        let (consent, _) = store()
        #expect(!consent.isGranted(account: "a"))
        consent.grant(account: "a")
        #expect(consent.isGranted(account: "a"))
    }

    @Test func eachAccountAnswersForItself() {
        let (consent, _) = store()
        consent.grant(account: "a")
        #expect(!consent.isGranted(account: "b"))
    }

    @Test func signOutClearsOnlyThatAccount() {
        let (consent, _) = store()
        consent.grant(account: "a")
        consent.grant(account: "b")
        consent.clear(account: "a")
        #expect(!consent.isGranted(account: "a"))
        #expect(consent.isGranted(account: "b"))
    }

    @MainActor
    @Test func signedOutForgetsTheAnswerAndTheNextSignInIsAskedAgain() {
        let (store, _) = store()
        store.grant(account: "a")
        let consent = VoiceConsent(store: store)
        consent.signedIn(accountId: "a")
        #expect(consent.isGranted)
        consent.signedOut()
        #expect(!consent.isGranted)
        consent.signedIn(accountId: "a")
        #expect(!consent.isGranted)
    }

    @MainActor
    @Test func aRelaunchKnowsTheAnswerBeforeTheLoginIsRestored() {
        let (store, _) = store()
        store.grant(account: "a")
        VoiceConsent(store: store).signedIn(accountId: "a")
        #expect(VoiceConsent(store: store).isGranted)
    }

    @MainActor
    @Test func aRelaunchAfterSignOutAsksAgain() {
        let (store, _) = store()
        store.grant(account: "a")
        let consent = VoiceConsent(store: store)
        consent.signedIn(accountId: "a")
        consent.signedOut()
        #expect(!VoiceConsent(store: store).isGranted)
    }
}
