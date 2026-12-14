import XCTest
@testable import SAVE

@MainActor
final class AccountSessionGateTests: XCTestCase {
    private let firstRef = "save_account_" + String(repeating: "A", count: 43)
    private let secondRef = "save_account_" + String(repeating: "B", count: 43)

    func testRestoredReadyUpgradeRequiresInteractiveConfirmation() async {
        let store = InMemoryAccountReferenceStore()
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(response: response(.ready, ref: firstRef)),
            referenceStore: store
        )

        await gate.verify(sessionGeneration: 7, sessionOrigin: .restored, reviewerDemo: false)

        XCTAssertEqual(gate.state, .recoveryNeeded(.unconfirmedRestoredAccount))
        XCTAssertNil(store.value)
    }

    func testInteractiveReadyAccountIsConfirmedServerSideBeforeItIsRemembered() async {
        let store = InMemoryAccountReferenceStore()
        let provider = StubAccountStatusProvider(
            response: response(.ready, ref: firstRef, stamps: 70, reviewItems: 188),
            confirmationResponse: response(.ready, ref: firstRef, stamps: 70, reviewItems: 188)
        )
        let gate = AccountSessionGate(statusProvider: provider, referenceStore: store)

        await gate.verify(sessionGeneration: 8, sessionOrigin: .interactive, reviewerDemo: false)
        XCTAssertEqual(
            gate.state,
            .accountNeedsConfirmation(.existingAccount(stamps: 70, reviewItems: 188))
        )
        XCTAssertNil(store.value)

        await gate.confirmPendingAccount(sessionGeneration: 8)
        XCTAssertEqual(gate.state, .verified(sessionGeneration: 8))
        XCTAssertEqual(store.value, firstRef)
        XCTAssertEqual(provider.confirmedRefs, [firstRef])
    }

    func testSameConfirmedAccountOpensWithoutRewritingReference() async {
        let store = InMemoryAccountReferenceStore(value: firstRef)
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(response: response(.ready, ref: firstRef)),
            referenceStore: store
        )

        await gate.verify(sessionGeneration: 2, sessionOrigin: .restored, reviewerDemo: false)

        XCTAssertEqual(gate.state, .verified(sessionGeneration: 2))
        XCTAssertEqual(store.saveCount, 0)
    }

    func testBackendVerifiedPreviousReferenceMigratesWithoutOpeningAnotherAccount() async {
        let store = InMemoryAccountReferenceStore(value: firstRef)
        let provider = StubAccountStatusProvider(
            response: response(.ready, ref: secondRef, accountRefMatch: .previous)
        )
        let gate = AccountSessionGate(statusProvider: provider, referenceStore: store)

        await gate.verify(sessionGeneration: 17, sessionOrigin: .restored, reviewerDemo: false)

        XCTAssertEqual(gate.state, .verified(sessionGeneration: 17))
        XCTAssertEqual(store.value, secondRef)
        XCTAssertEqual(store.saveCount, 1)
        XCTAssertEqual(provider.presentedRefs, [firstRef])
    }

    func testDifferentAccountNeverOverwritesConfirmedReference() async {
        let store = InMemoryAccountReferenceStore(value: firstRef)
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(
                response: response(.ready, ref: secondRef, accountRefMatch: .none)
            ),
            referenceStore: store
        )

        await gate.verify(sessionGeneration: 3, sessionOrigin: .interactive, reviewerDemo: false)

        XCTAssertEqual(gate.state, .recoveryNeeded(.differentAccount))
        XCTAssertEqual(store.value, firstRef)
        XCTAssertEqual(store.saveCount, 0)
    }

    func testFreshInteractiveAccountCreatesProfileBeforeOpeningContent() async {
        let store = InMemoryAccountReferenceStore()
        let provider = StubAccountStatusProvider(
            response: response(.new, ref: firstRef),
            confirmationResponse: response(.empty, ref: firstRef)
        )
        let gate = AccountSessionGate(statusProvider: provider, referenceStore: store)

        await gate.verify(sessionGeneration: 4, sessionOrigin: .interactive, reviewerDemo: false)
        XCTAssertEqual(gate.state, .accountNeedsConfirmation(.newAccount))
        XCTAssertNil(store.value)

        await gate.confirmPendingAccount(sessionGeneration: 4)
        XCTAssertEqual(gate.state, .verified(sessionGeneration: 4))
        XCTAssertEqual(store.value, firstRef)
        XCTAssertEqual(provider.confirmedRefs, [firstRef])
    }

    func testInteractiveEmptyAccountHasAnExplicitExitFromRecoveryLoop() async {
        let store = InMemoryAccountReferenceStore()
        let provider = StubAccountStatusProvider(
            response: response(.empty, ref: firstRef),
            confirmationResponse: response(.empty, ref: firstRef)
        )
        let gate = AccountSessionGate(statusProvider: provider, referenceStore: store)

        await gate.verify(sessionGeneration: 5, sessionOrigin: .interactive, reviewerDemo: false)
        XCTAssertEqual(gate.state, .accountNeedsConfirmation(.emptyAccount))

        await gate.confirmPendingAccount(sessionGeneration: 5)
        XCTAssertEqual(gate.state, .verified(sessionGeneration: 5))
        XCTAssertEqual(store.value, firstRef)
    }

    func testRestoredNewOrEmptyAccountRequiresRecovery() async {
        for statusState in [AccountStatusState.new, .empty] {
            let gate = AccountSessionGate(
                statusProvider: StubAccountStatusProvider(response: response(statusState, ref: firstRef)),
                referenceStore: InMemoryAccountReferenceStore()
            )

            await gate.verify(sessionGeneration: 6, sessionOrigin: .restored, reviewerDemo: false)
            XCTAssertEqual(gate.state, .recoveryNeeded(.emptyRestoredAccount))
        }
    }

    func testStaleConfirmationCannotApproveAnotherSessionGeneration() async {
        let store = InMemoryAccountReferenceStore()
        let provider = StubAccountStatusProvider(
            response: response(.new, ref: firstRef),
            confirmationResponse: response(.empty, ref: firstRef)
        )
        let gate = AccountSessionGate(statusProvider: provider, referenceStore: store)

        await gate.verify(sessionGeneration: 10, sessionOrigin: .interactive, reviewerDemo: false)
        await gate.confirmPendingAccount(sessionGeneration: 11)

        XCTAssertEqual(gate.state, .accountNeedsConfirmation(.newAccount))
        XCTAssertTrue(provider.confirmedRefs.isEmpty)
        XCTAssertNil(store.value)
    }

    func testFailedServerConfirmationNeverWritesKeychain() async {
        let store = InMemoryAccountReferenceStore()
        let provider = StubAccountStatusProvider(
            response: response(.new, ref: firstRef),
            confirmationError: URLError(.cannotConnectToHost)
        )
        let gate = AccountSessionGate(statusProvider: provider, referenceStore: store)

        await gate.verify(sessionGeneration: 12, sessionOrigin: .interactive, reviewerDemo: false)
        await gate.confirmPendingAccount(sessionGeneration: 12)

        XCTAssertEqual(gate.state, .unavailable)
        XCTAssertNil(store.value)
    }

    func testAuthFailureAndNetworkFailureNeverBecomeVerifiedEmptyData() async {
        let authGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: SupabaseError.notAuthenticated),
            referenceStore: InMemoryAccountReferenceStore()
        )
        await authGate.verify(sessionGeneration: 13, sessionOrigin: .restored, reviewerDemo: false)
        XCTAssertEqual(authGate.state, .reauthenticationRequired)

        let networkGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: URLError(.notConnectedToInternet)),
            referenceStore: InMemoryAccountReferenceStore()
        )
        await networkGate.verify(sessionGeneration: 13, sessionOrigin: .restored, reviewerDemo: false)
        XCTAssertEqual(networkGate.state, .unavailable)
    }

    func testConflictingBindingsAndReviewerDemoStayContained() async {
        for reason in ["split_profile_binding", "conflicting_profile_binding"] {
            let expected: AccountRecoveryReason = reason == "split_profile_binding"
                ? .splitProfileBinding
                : .conflictingProfileBinding
            let gate = AccountSessionGate(
                statusProvider: StubAccountStatusProvider(
                    response: response(.recoveryRequired, ref: nil, recoveryReason: reason)
                ),
                referenceStore: InMemoryAccountReferenceStore()
            )
            await gate.verify(sessionGeneration: 14, sessionOrigin: .restored, reviewerDemo: false)
            XCTAssertEqual(gate.state, .recoveryNeeded(expected))
        }

        let demoGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: SupabaseError.notAuthenticated),
            referenceStore: InMemoryAccountReferenceStore()
        )
        await demoGate.verify(sessionGeneration: 15, sessionOrigin: .interactive, reviewerDemo: true)
        XCTAssertEqual(demoGate.state, .verified(sessionGeneration: 15))
    }

    func testRebindClearsStoredReferenceAndLandsInExplicitConfirmation() async {
        // The rebuild scenario: device holds a ref minted with a secret that no
        // longer exists anywhere, so the match can never be "previous".
        let store = InMemoryAccountReferenceStore(value: firstRef)
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(
                response: response(.ready, ref: secondRef, stamps: 70, reviewItems: 12, accountRefMatch: .none)
            ),
            referenceStore: store
        )
        await gate.verify(sessionGeneration: 3, sessionOrigin: .interactive, reviewerDemo: false)
        XCTAssertEqual(gate.state, .recoveryNeeded(.differentAccount))

        await gate.resetDeviceBinding(sessionGeneration: 3, sessionOrigin: .interactive, reviewerDemo: false)

        // The device forgot its binding and re-entered the normal first-time
        // path: contents shown, nothing stored until the user confirms.
        XCTAssertNil(store.value)
        XCTAssertEqual(
            gate.state,
            .accountNeedsConfirmation(.existingAccount(stamps: 70, reviewItems: 12))
        )
    }

    func testRebindFromRestoredSessionStillLandsInExplicitConfirmation() async {
        // Production trap on build 109: Privy session restores on launch
        // (origin == .restored), stale Keychain ref → differentAccount, user
        // taps re-link, but re-verify kept .restored and landed in
        // unconfirmedRestoredAccount with no confirm button — wipe was the
        // only escape. Re-link consent must force .interactive verify.
        let store = InMemoryAccountReferenceStore(value: firstRef)
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(
                response: response(.ready, ref: secondRef, stamps: 70, reviewItems: 12, accountRefMatch: .none)
            ),
            referenceStore: store
        )
        await gate.verify(sessionGeneration: 9, sessionOrigin: .restored, reviewerDemo: false)
        XCTAssertEqual(gate.state, .recoveryNeeded(.differentAccount))

        await gate.resetDeviceBinding(sessionGeneration: 9, sessionOrigin: .restored, reviewerDemo: false)

        XCTAssertNil(store.value)
        XCTAssertEqual(
            gate.state,
            .accountNeedsConfirmation(.existingAccount(stamps: 70, reviewItems: 12))
        )
        XCTAssertNotEqual(gate.state, .recoveryNeeded(.unconfirmedRestoredAccount))
    }

    func testPrepareAccountSwitchClearsStaleDifferentAccountReference() async {
        let store = InMemoryAccountReferenceStore(value: firstRef)
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(
                response: response(.ready, ref: secondRef, accountRefMatch: .none)
            ),
            referenceStore: store
        )
        await gate.verify(sessionGeneration: 11, sessionOrigin: .restored, reviewerDemo: false)
        XCTAssertEqual(gate.state, .recoveryNeeded(.differentAccount))

        gate.prepareAccountSwitch()

        XCTAssertNil(store.value)
        XCTAssertEqual(store.clearCount, 1)
        XCTAssertEqual(gate.state, .idle)
    }

    func testRebindIsANoOpOutsideTheDifferentAccountRecoveryState() async {
        let store = InMemoryAccountReferenceStore(value: firstRef)
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(response: response(.ready, ref: firstRef)),
            referenceStore: store
        )
        await gate.verify(sessionGeneration: 4, sessionOrigin: .restored, reviewerDemo: false)
        XCTAssertEqual(gate.state, .verified(sessionGeneration: 4))

        await gate.resetDeviceBinding(sessionGeneration: 4, sessionOrigin: .restored, reviewerDemo: false)

        // A verified session must not be able to wipe its own binding.
        XCTAssertEqual(store.value, firstRef)
        XCTAssertEqual(store.clearCount, 0)
        XCTAssertEqual(gate.state, .verified(sessionGeneration: 4))
    }

    func testRebindKeychainFailureSurfacesUnavailableInsteadOfRetryLoop() async {
        let store = InMemoryAccountReferenceStore(value: firstRef)
        store.clearError = AccountReferenceStoreError.keychain(-25300)
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(
                response: response(.ready, ref: secondRef, accountRefMatch: .none)
            ),
            referenceStore: store
        )
        await gate.verify(sessionGeneration: 5, sessionOrigin: .interactive, reviewerDemo: false)
        XCTAssertEqual(gate.state, .recoveryNeeded(.differentAccount))

        await gate.resetDeviceBinding(sessionGeneration: 5, sessionOrigin: .interactive, reviewerDemo: false)

        XCTAssertEqual(gate.state, .unavailable)
        XCTAssertEqual(store.value, firstRef)
    }

    func testPublishedStateNeverContainsOpaqueReference() async {
        let gate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(response: response(.new, ref: firstRef)),
            referenceStore: InMemoryAccountReferenceStore()
        )

        await gate.verify(sessionGeneration: 16, sessionOrigin: .interactive, reviewerDemo: false)

        XCTAssertFalse(String(describing: gate.state).contains(firstRef))
    }

    private func response(
        _ state: AccountStatusState,
        ref: String?,
        stamps: Int = 0,
        reviewItems: Int = 0,
        recoveryReason: String? = nil,
        accountRefMatch: AccountReferenceMatch? = nil
    ) -> AccountStatusResponse {
        AccountStatusResponse(
            version: "v0",
            state: state,
            accountRef: ref,
            profile: AccountStatusProfile(exists: state != .new, customized: state == .ready),
            counts: state == .recoveryRequired
                ? nil
                : AccountStatusCounts(stamps: stamps, reviewItems: reviewItems),
            recoveryReason: state == .recoveryRequired
                ? (recoveryReason ?? "split_profile_binding")
                : nil,
            accountRefMatch: accountRefMatch
        )
    }

    func testRestoredConfirmedAccountEntersOfflineVaultOnNetworkOrTimeoutErrors() async {
        let offlineErrors: [Error] = [
            URLError(.notConnectedToInternet),
            URLError(.timedOut),
            SupabaseError.networkError(URLError(.cannotConnectToHost)),
            SupabaseError.apiError(504, "Gateway timeout"),
        ]
        for (index, offlineError) in offlineErrors.enumerated() {
            let store = InMemoryAccountReferenceStore(value: firstRef)
            let ownerStore = InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:shanghai-traveler")
            let gate = AccountSessionGate(
                statusProvider: StubAccountStatusProvider(error: offlineError),
                referenceStore: store,
                verifiedOwnerStore: ownerStore
            )
            let generation = 30 + index
            await gate.verify(
                sessionGeneration: generation,
                sessionOrigin: .restored,
                reviewerDemo: false,
                currentUserId: "did:privy:shanghai-traveler"
            )
            XCTAssertEqual(gate.state, .verified(sessionGeneration: generation))
            XCTAssertEqual(store.saveCount, 0)
            XCTAssertEqual(store.value, firstRef)
        }
    }

    func testExplicitAuthRejectionInteractiveOrDifferentOwnerNeverEntersOfflineVault() async {
        for authError in [
            SupabaseError.notAuthenticated,
            SupabaseError.apiError(401, "Token revoked"),
            SupabaseError.apiError(403, "Account deleted"),
        ] {
            let gate = AccountSessionGate(
                statusProvider: StubAccountStatusProvider(error: authError),
                referenceStore: InMemoryAccountReferenceStore(value: firstRef),
                verifiedOwnerStore: InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:user-a")
            )
            await gate.verify(
                sessionGeneration: 40,
                sessionOrigin: .restored,
                reviewerDemo: false,
                currentUserId: "did:privy:user-a"
            )
            XCTAssertEqual(gate.state, .reauthenticationRequired)
        }

        let interactiveOfflineGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: URLError(.notConnectedToInternet)),
            referenceStore: InMemoryAccountReferenceStore(value: firstRef),
            verifiedOwnerStore: InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:user-a")
        )
        await interactiveOfflineGate.verify(
            sessionGeneration: 41,
            sessionOrigin: .interactive,
            reviewerDemo: false,
            currentUserId: "did:privy:user-a"
        )
        XCTAssertEqual(interactiveOfflineGate.state, .unavailable)

        let differentUserOfflineGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: URLError(.notConnectedToInternet)),
            referenceStore: InMemoryAccountReferenceStore(value: firstRef),
            verifiedOwnerStore: InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:user-a")
        )
        await differentUserOfflineGate.verify(
            sessionGeneration: 42,
            sessionOrigin: .restored,
            reviewerDemo: false,
            currentUserId: "did:privy:user-b"
        )
        XCTAssertEqual(differentUserOfflineGate.state, .unavailable)
    }

    func testExplicitAuthRejectionRevokesOfflineEligibilityOnSubsequentOfflineRetry() async {
        let store = InMemoryAccountReferenceStore(value: firstRef)
        let ownerStore = InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:user-a")
        let revokedGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: SupabaseError.apiError(401, "Token revoked")),
            referenceStore: store,
            verifiedOwnerStore: ownerStore
        )
        await revokedGate.verify(
            sessionGeneration: 50,
            sessionOrigin: .restored,
            reviewerDemo: false,
            currentUserId: "did:privy:user-a"
        )
        XCTAssertEqual(revokedGate.state, .reauthenticationRequired)
        XCTAssertTrue(ownerStore.isOfflineEligibilityRevoked())

        // Retrying while offline after an explicit 401/403 must NOT enter the offline vault.
        let offlineRetryGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: URLError(.notConnectedToInternet)),
            referenceStore: store,
            verifiedOwnerStore: ownerStore
        )
        await offlineRetryGate.verify(
            sessionGeneration: 50,
            sessionOrigin: .restored,
            reviewerDemo: false,
            currentUserId: "did:privy:user-a"
        )
        XCTAssertEqual(offlineRetryGate.state, .unavailable)

        // Online verification restores offline eligibility.
        let onlineRecoveryGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(
                response: response(.ready, ref: firstRef, stamps: 3, accountRefMatch: .current)
            ),
            referenceStore: store,
            verifiedOwnerStore: ownerStore
        )
        await onlineRecoveryGate.verify(
            sessionGeneration: 51,
            sessionOrigin: .restored,
            reviewerDemo: false,
            currentUserId: "did:privy:user-a"
        )
        XCTAssertEqual(onlineRecoveryGate.state, .verified(sessionGeneration: 51))
        XCTAssertFalse(ownerStore.isOfflineEligibilityRevoked())
    }

    func testRestoredOfflineFailsClosedWhenConfirmedOwnerMissingOrUserIdOmitted() async {
        // INV-02: Missing confirmedOwner on a restored offline launch must NEVER fall through to `.verified`.
        let unconfirmedGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: URLError(.notConnectedToInternet)),
            referenceStore: InMemoryAccountReferenceStore(value: firstRef),
            verifiedOwnerStore: InMemoryAccountVerifiedOwnerStore(confirmed: nil, unverifiedInteractive: nil)
        )
        await unconfirmedGate.verify(
            sessionGeneration: 60,
            sessionOrigin: .restored,
            reviewerDemo: false,
            currentUserId: "did:privy:unconfirmed-user"
        )
        XCTAssertEqual(unconfirmedGate.state, .unavailable)

        // INV-02: Different unverifiedInteractiveOwner with nil confirmedOwner must still fail closed.
        let mismatchedUnverifiedGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(error: URLError(.notConnectedToInternet)),
            referenceStore: InMemoryAccountReferenceStore(value: firstRef),
            verifiedOwnerStore: InMemoryAccountVerifiedOwnerStore(
                confirmed: nil,
                unverifiedInteractive: "did:privy:user-a"
            )
        )
        await mismatchedUnverifiedGate.verify(
            sessionGeneration: 61,
            sessionOrigin: .restored,
            reviewerDemo: false,
            currentUserId: "did:privy:user-b"
        )
        XCTAssertEqual(mismatchedUnverifiedGate.state, .unavailable)

        // INV-02: Omitted / blank currentUserId must fail closed even when a confirmedOwner exists.
        for omittedUserId in [nil, "", "   "] as [String?] {
            let omittedGate = AccountSessionGate(
                statusProvider: StubAccountStatusProvider(error: URLError(.notConnectedToInternet)),
                referenceStore: InMemoryAccountReferenceStore(value: firstRef),
                verifiedOwnerStore: InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:user-a")
            )
            await omittedGate.verify(
                sessionGeneration: 62,
                sessionOrigin: .restored,
                reviewerDemo: false,
                currentUserId: omittedUserId
            )
            XCTAssertEqual(omittedGate.state, .unavailable, "Omitted/blank userId must not enter offline vault")
        }
    }

    func testSwitchingToNewOrEmptyTestAccountGuardsThenRelinksExplicitlyWithoutSilentOverwrite() async {
        for (statusState, expectedKind, confirmationState) in [
            (AccountStatusState.new, AccountConfirmationKind.newAccount, AccountStatusState.empty),
            (AccountStatusState.empty, AccountConfirmationKind.emptyAccount, AccountStatusState.empty),
        ] {
            let store = InMemoryAccountReferenceStore(value: firstRef)
            let ownerStore = InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:account-a")
            let provider = StubAccountStatusProvider(
                response: response(statusState, ref: secondRef, accountRefMatch: .none),
                confirmationResponse: response(confirmationState, ref: secondRef, accountRefMatch: .current)
            )
            let gate = AccountSessionGate(
                statusProvider: provider,
                referenceStore: store,
                verifiedOwnerStore: ownerStore
            )

            // 1. After regular sign-out from Account A, signing into Account B must halt in .differentAccount.
            await gate.verify(
                sessionGeneration: 70,
                sessionOrigin: .interactive,
                reviewerDemo: false,
                currentUserId: "did:privy:account-b"
            )
            XCTAssertEqual(gate.state, .recoveryNeeded(.differentAccount))
            XCTAssertEqual(store.value, firstRef, "Original account anchor must remain untouched before explicit re-link")
            XCTAssertEqual(store.saveCount, 0)

            // 2. Explicit re-link forgets old device link and asks the user to confirm Account B.
            await gate.resetDeviceBinding(
                sessionGeneration: 70,
                sessionOrigin: .interactive,
                reviewerDemo: false,
                currentUserId: "did:privy:account-b"
            )
            XCTAssertNil(store.value)
            XCTAssertNil(ownerStore.confirmedOwner())
            XCTAssertEqual(gate.state, .accountNeedsConfirmation(expectedKind))

            // 3. Explicit confirmation persists Account B's anchor and opens the session.
            await gate.confirmPendingAccount(sessionGeneration: 70)
            XCTAssertEqual(gate.state, .verified(sessionGeneration: 70))
            XCTAssertEqual(store.value, secondRef)
            XCTAssertEqual(ownerStore.confirmedOwner(), "did:privy:account-b")
            XCTAssertEqual(provider.confirmedRefs, [secondRef])
        }
    }

    func testSignInLayoutPolicyKeepsInlineEmailEntryInPlaceWithoutPoppingOut() throws {
        // Focusing the email field must keep the brand hero stage, Apple/Google buttons,
        // and email toggle row intact (no pop-out into a separate "Continue with Email" screen).
        for focused: SignInFocusField? in [nil, .email, .code] {
            XCTAssertFalse(
                SignInLayoutPolicy.collapsesHeroStage(showEmailCode: false, focusedField: focused),
                "Email entry step must never collapse hero stage when focusedField=\(String(describing: focused))"
            )
            XCTAssertTrue(
                SignInLayoutPolicy.showsProviderButtons(showEmailCode: false, focusedField: focused),
                "Apple/Google buttons must remain visible during inline email entry"
            )
            XCTAssertTrue(
                SignInLayoutPolicy.showsEmailToggle(showEmailCode: false, focusedField: focused),
                "Email toggle header must remain visible during inline email entry"
            )
        }

        // Expanding/collapsing email controls row visibility cleanly regardless of stale focus.
        XCTAssertTrue(SignInLayoutPolicy.showsEmailInputRow(showEmailCode: false, isEmailExpanded: true, focusedField: nil))
        XCTAssertTrue(SignInLayoutPolicy.showsEmailInputRow(showEmailCode: false, isEmailExpanded: true, focusedField: .email))
        XCTAssertFalse(SignInLayoutPolicy.showsEmailInputRow(showEmailCode: false, isEmailExpanded: false, focusedField: nil))
        XCTAssertFalse(SignInLayoutPolicy.showsEmailInputRow(showEmailCode: false, isEmailExpanded: false, focusedField: .email))

        // Only the OTP verification step collapses the hero stage and hides provider buttons.
        for focused: SignInFocusField? in [nil, .email, .code] {
            XCTAssertTrue(SignInLayoutPolicy.collapsesHeroStage(showEmailCode: true, focusedField: focused))
            XCTAssertFalse(SignInLayoutPolicy.showsProviderButtons(showEmailCode: true, focusedField: focused))
            XCTAssertFalse(SignInLayoutPolicy.showsEmailToggle(showEmailCode: true, focusedField: focused))
            XCTAssertFalse(SignInLayoutPolicy.showsEmailInputRow(showEmailCode: true, isEmailExpanded: true, focusedField: focused))
        }

        // Scroll targets map cleanly for both inline fields.
        XCTAssertEqual(SignInFocusField.email.scrollActionID, "signin.sendCode")
        XCTAssertEqual(SignInFocusField.code.scrollActionID, "signin.verify")

        // Regression guard: Image 4 pop-out title ("使用電子信箱登入") must not exist in SaveApp.swift.
        let saveAppURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SAV-E/App/SaveApp.swift")
        let saveAppSource = try String(contentsOf: saveAppURL, encoding: .utf8)
        XCTAssertFalse(
            saveAppSource.contains("使用電子信箱登入"),
            "SignInView must not pop out into the separate '使用電子信箱登入' screen on email focus"
        )
        XCTAssertTrue(saveAppSource.contains("SignInLayoutPolicy.collapsesHeroStage"))
    }

    func testRegularSignOutPreservesAnchorWhileSwitchAccountUnlinksAndSwitchesCleanlyIncludingRoundTripBack() async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        let previousSuspension = auth.signOutSuspension
        let previousSDKProvider = auth.signOutSDKUserIDProvider
        let previousDefaults = SavePlaceLimitHandoff.testDefaults
        let suite = "switch-account-happy-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        SavePlaceLimitHandoff.testDefaults = defaults
        defer {
            auth.authState = previousAuth
            auth.signOutSuspension = previousSuspension
            auth.signOutSDKUserIDProvider = previousSDKProvider
            SavePlaceLimitHandoff.testDefaults = previousDefaults
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        let vaultURL = directory.appendingPathComponent("vault.json")
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let ownerARecord = SaveMemoryRecord(state: .sourceOnly, title: "Account A saved spot", ownerSubject: "did:privy:account-a")
        try vault.append(ownerARecord)

        let refStore = InMemoryAccountReferenceStore(value: firstRef)
        let ownerStore = InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:account-a")
        auth.signOutSDKUserIDProvider = { auth.currentUserId }
        auth.signOutSuspension = {}

        func makeProfileVM() -> ProfileViewModel {
            ProfileViewModel(
                supabaseService: SupabaseService(apiBaseURL: nil),
                avatarStore: ProfileAvatarStore(baseDirectory: directory.appendingPathComponent("avatars")),
                saveLocalVaultService: vault,
                pendingPlaceImportService: PendingPlaceImportService(overrideContainerURL: directory),
                accountReferenceStore: refStore,
                verifiedOwnerStore: ownerStore,
                currentUserIDProvider: { auth.currentUserId },
                reviewerDemoProvider: { false }
            )
        }

        // 1. Regular Sign Out MUST preserve the device anchor so accidental wrong-account login still hits .differentAccount.
        auth.authState = .authenticated(userId: "did:privy:account-a")
        let regularVM = makeProfileVM()
        await regularVM.signOut()
        XCTAssertNil(auth.currentUserId)
        XCTAssertEqual(refStore.value, firstRef, "Regular signOut must keep Keychain anchor intact")
        XCTAssertEqual(ownerStore.confirmedOwner(), "did:privy:account-a")
        XCTAssertEqual(refStore.clearCount, 0)

        let accidentalGate = AccountSessionGate(
            statusProvider: StubAccountStatusProvider(
                response: response(.new, ref: secondRef, accountRefMatch: .none)
            ),
            referenceStore: refStore,
            verifiedOwnerStore: ownerStore
        )
        await accidentalGate.verify(
            sessionGeneration: 80,
            sessionOrigin: .interactive,
            reviewerDemo: false,
            currentUserId: "did:privy:account-b"
        )
        XCTAssertEqual(accidentalGate.state, .recoveryNeeded(.differentAccount))

        // 2. Dedicated Switch Account clears the device anchor, signs out cleanly, preserves local vault records,
        //    and lets Account B proceed directly into clean confirmation without the .differentAccount alarm wall.
        auth.authState = .authenticated(userId: "did:privy:account-a")
        let switchVM = makeProfileVM()
        let switchedToB = await switchVM.switchAccount()
        XCTAssertTrue(switchedToB)
        XCTAssertNil(auth.currentUserId)
        XCTAssertNil(refStore.value)
        XCTAssertNil(ownerStore.confirmedOwner())
        XCTAssertNil(switchVM.errorMessage)
        XCTAssertEqual(try vault.recentRecords(limit: 25).map(\.id), [ownerARecord.id], "Switch Account must never delete owner-scoped local vault records")

        let bProvider = StubAccountStatusProvider(
            response: response(.new, ref: secondRef, accountRefMatch: .none),
            confirmationResponse: response(.empty, ref: secondRef, accountRefMatch: .current)
        )
        let gateB = AccountSessionGate(
            statusProvider: bProvider,
            referenceStore: refStore,
            verifiedOwnerStore: ownerStore
        )
        await gateB.verify(
            sessionGeneration: 81,
            sessionOrigin: .interactive,
            reviewerDemo: false,
            currentUserId: "did:privy:account-b"
        )
        XCTAssertEqual(gateB.state, .accountNeedsConfirmation(.newAccount))
        await gateB.confirmPendingAccount(sessionGeneration: 81)
        XCTAssertEqual(gateB.state, .verified(sessionGeneration: 81))
        XCTAssertEqual(refStore.value, secondRef)
        XCTAssertEqual(ownerStore.confirmedOwner(), "did:privy:account-b")

        // 3. Switching BACK to original Account A cleanly unlinks B, lands in existing-account confirmation,
        //    and re-attaches Account A with its local vault data untouched.
        auth.authState = .authenticated(userId: "did:privy:account-b")
        let switchBackVM = makeProfileVM()
        let switchedBack = await switchBackVM.switchAccount()
        XCTAssertTrue(switchedBack)
        XCTAssertNil(auth.currentUserId)
        XCTAssertNil(refStore.value)
        XCTAssertNil(ownerStore.confirmedOwner())

        let aProvider = StubAccountStatusProvider(
            response: response(.ready, ref: firstRef, stamps: 12, reviewItems: 3, accountRefMatch: .none),
            confirmationResponse: response(.ready, ref: firstRef, stamps: 12, reviewItems: 3, accountRefMatch: .current)
        )
        let gateA = AccountSessionGate(
            statusProvider: aProvider,
            referenceStore: refStore,
            verifiedOwnerStore: ownerStore
        )
        await gateA.verify(
            sessionGeneration: 82,
            sessionOrigin: .interactive,
            reviewerDemo: false,
            currentUserId: "did:privy:account-a"
        )
        XCTAssertEqual(gateA.state, .accountNeedsConfirmation(.existingAccount(stamps: 12, reviewItems: 3)))
        await gateA.confirmPendingAccount(sessionGeneration: 82)
        XCTAssertEqual(gateA.state, .verified(sessionGeneration: 82))
        XCTAssertEqual(refStore.value, firstRef)
        XCTAssertEqual(ownerStore.confirmedOwner(), "did:privy:account-a")
        XCTAssertEqual(try vault.recentRecords(limit: 25).map(\.id), [ownerARecord.id])
    }

    func testSwitchAccountFailureRollbackReviewerDemoIsolationAndProfileUIContract() async throws {
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        let previousSuspension = auth.signOutSuspension
        let previousSDKProvider = auth.signOutSDKUserIDProvider
        let previousDefaults = SavePlaceLimitHandoff.testDefaults
        let suite = "switch-account-safety-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        SavePlaceLimitHandoff.testDefaults = defaults
        defer {
            auth.authState = previousAuth
            auth.signOutSuspension = previousSuspension
            auth.signOutSDKUserIDProvider = previousSDKProvider
            SavePlaceLimitHandoff.testDefaults = previousDefaults
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        // 1. Keychain clear failure aborts before sign-out and leaves session + anchor intact.
        auth.authState = .authenticated(userId: "did:privy:account-a")
        auth.signOutSDKUserIDProvider = { "did:privy:account-a" }
        auth.signOutSuspension = { XCTFail("signOut must not run when Keychain unlink fails") }
        let failingStore = InMemoryAccountReferenceStore(value: firstRef)
        failingStore.clearError = AccountReferenceStoreError.keychain(-25300)
        let ownerStore = InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:account-a")
        let failVM = ProfileViewModel(
            supabaseService: SupabaseService(apiBaseURL: nil),
            avatarStore: ProfileAvatarStore(baseDirectory: directory.appendingPathComponent("avatars")),
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: directory.appendingPathComponent("v1.json")),
            pendingPlaceImportService: PendingPlaceImportService(overrideContainerURL: directory),
            accountReferenceStore: failingStore,
            verifiedOwnerStore: ownerStore,
            currentUserIDProvider: { auth.currentUserId },
            reviewerDemoProvider: { false }
        )
        let clearFailed = await failVM.switchAccount()
        XCTAssertFalse(clearFailed)
        XCTAssertEqual(auth.currentUserId, "did:privy:account-a")
        XCTAssertEqual(failingStore.value, firstRef)
        XCTAssertEqual(ownerStore.confirmedOwner(), "did:privy:account-a")
        XCTAssertNotNil(failVM.errorMessage)

        // 2. If signOut aborts (SDK owner mismatch), switchAccount restores the cleared device binding.
        auth.signOutSDKUserIDProvider = { "did:privy:other-sdk-user" }
        auth.signOutSuspension = {}
        let rollbackStore = InMemoryAccountReferenceStore(value: firstRef)
        let rollbackOwnerStore = InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:account-a")
        let rollbackVM = ProfileViewModel(
            supabaseService: SupabaseService(apiBaseURL: nil),
            avatarStore: ProfileAvatarStore(baseDirectory: directory.appendingPathComponent("avatars")),
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: directory.appendingPathComponent("v2.json")),
            pendingPlaceImportService: PendingPlaceImportService(overrideContainerURL: directory),
            accountReferenceStore: rollbackStore,
            verifiedOwnerStore: rollbackOwnerStore,
            currentUserIDProvider: { auth.currentUserId },
            reviewerDemoProvider: { false }
        )
        let signOutAborted = await rollbackVM.switchAccount()
        XCTAssertFalse(signOutAborted)
        XCTAssertEqual(auth.currentUserId, "did:privy:account-a")
        XCTAssertEqual(rollbackStore.value, firstRef, "Aborted sign-out must restore Keychain binding")
        XCTAssertEqual(rollbackOwnerStore.confirmedOwner(), "did:privy:account-a")
        XCTAssertNotNil(rollbackVM.errorMessage)

        // 3. Reviewer demo switchAccount never clears a real user's Keychain anchor.
        auth.authState = .authenticated(userId: ReviewDemo.userId)
        auth.signOutSDKUserIDProvider = { ReviewDemo.userId }
        auth.signOutSuspension = {}
        let protectedStore = InMemoryAccountReferenceStore(value: firstRef)
        let protectedOwnerStore = InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:account-a")
        let demoVM = ProfileViewModel(
            supabaseService: SupabaseService(apiBaseURL: nil),
            avatarStore: ProfileAvatarStore(baseDirectory: directory.appendingPathComponent("avatars")),
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: directory.appendingPathComponent("v3.json")),
            pendingPlaceImportService: PendingPlaceImportService(overrideContainerURL: directory),
            accountReferenceStore: protectedStore,
            verifiedOwnerStore: protectedOwnerStore,
            currentUserIDProvider: { auth.currentUserId },
            reviewerDemoProvider: { true }
        )
        let demoSwitched = await demoVM.switchAccount()
        XCTAssertTrue(demoSwitched)
        XCTAssertEqual(protectedStore.value, firstRef)
        XCTAssertEqual(protectedStore.clearCount, 0)
        XCTAssertEqual(protectedOwnerStore.confirmedOwner(), "did:privy:account-a")

        // 4. ProfileView exposes dedicated Switch Account row + confirmation dialog with Cancel path
        //    across zh-Hant, zh-Hans, and en while keeping regular Sign Out intact.
        let profileURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SAV-E/Views/Profile/ProfileView.swift")
        let profileSource = try String(contentsOf: profileURL, encoding: .utf8)
        XCTAssertTrue(profileSource.contains("accessibilityIdentifier: \"profile.switchAccount\""))
        XCTAssertTrue(profileSource.contains(".accessibilityIdentifier(\"profile.switchAccount.confirm\")"))
        XCTAssertTrue(profileSource.contains("accessibilityIdentifier: \"profile.signOut\""))
        XCTAssertTrue(profileSource.contains("traditionalChinese: \"切換帳號\""))
        XCTAssertTrue(profileSource.contains("simplifiedChinese: \"切换账号\""))
        XCTAssertTrue(profileSource.contains("english: \"Switch Account\""))
        XCTAssertTrue(profileSource.contains("isPresented: $showSwitchAccountConfirmation"))
        XCTAssertTrue(profileSource.contains("await viewModel.switchAccount()"))
        XCTAssertTrue(profileSource.contains("accessibilityIdentifier: \"profile.deleteAccount\""))
        XCTAssertTrue(profileSource.contains(".accessibilityIdentifier(\"profile.aiConsent\")"))
    }

    /// Apple 5.1.1(v): Delete Account must remain visible and functional in Reviewer Demo mode,
    /// clearing ONLY isolated demo data + signing out without calling `DELETE /v0/account` or
    /// touching a real user's Keychain anchor or production local vault.
    @MainActor
    func testReviewerDemoDeleteAccountClearsOnlyIsolatedDemoStateWithoutTouchingRealAccount() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("reviewer-demo-delete-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let realAnchor = firstRef
        let protectedRefStore = InMemoryAccountReferenceStore(value: realAnchor)
        let protectedOwnerStore = InMemoryAccountVerifiedOwnerStore(confirmed: "did:privy:real-owner")
        let productionVault = SaveLocalVaultService(overrideVaultURL: directory.appendingPathComponent("prod-vault.json"))
        let savedPlace = Place(
            id: UUID(),
            name: "Protected Real Place",
            address: "Taipei",
            latitude: 25.04,
            longitude: 121.54,
            category: .cafe,
            status: .wantToGo,
            sourcePlatform: .other,
            createdAt: Date()
        )
        _ = try productionVault.saveConfirmedPlace(savedPlace, ownerSubject: "did:privy:real-owner")

        final class ForbiddenBackendDeletionSpy: AccountDeletionProviding {
            var deleteCallCount = 0
            func deleteAccount() async throws { deleteCallCount += 1 }
            func deleteAccount(startedBy userId: String, generation: Int) async throws { deleteCallCount += 1 }
        }
        let backendDeletionSpy = ForbiddenBackendDeletionSpy()
        var clearedIsolatedDemoCount = 0
        var signedOutDemoCount = 0

        let demoVM = ProfileViewModel(
            supabaseService: SupabaseService(apiBaseURL: nil),
            accountDeletionService: backendDeletionSpy,
            avatarStore: ProfileAvatarStore(baseDirectory: directory.appendingPathComponent("avatars")),
            saveLocalVaultService: productionVault,
            pendingPlaceImportService: PendingPlaceImportService(overrideContainerURL: directory),
            accountReferenceStore: protectedRefStore,
            verifiedOwnerStore: protectedOwnerStore,
            currentUserIDProvider: { ReviewDemo.userId },
            reviewerDemoProvider: { true },
            clearReviewerDemoData: { clearedIsolatedDemoCount += 1 },
            signOutReviewerDemo: { signedOutDemoCount += 1 },
            reviewerDemoHasProProvider: { true }
        )

        // Reviewer Demo profile reflects local Sandbox Pro status.
        await demoVM.loadProfile()
        XCTAssertTrue(demoVM.profile.isPremium)

        // Delete Account clears ONLY isolated demo state + signs out demo.
        let deleted = await demoVM.deleteAccount()
        XCTAssertTrue(deleted)
        XCTAssertEqual(clearedIsolatedDemoCount, 1)
        XCTAssertEqual(signedOutDemoCount, 1)
        XCTAssertEqual(backendDeletionSpy.deleteCallCount, 0, "Reviewer Demo must never send DELETE /v0/account")
        XCTAssertEqual(protectedRefStore.clearCount, 0, "Reviewer Demo delete must never clear real user Keychain")
        XCTAssertEqual(protectedRefStore.value, realAnchor)
        XCTAssertEqual(protectedOwnerStore.confirmedOwner(), "did:privy:real-owner")
        XCTAssertEqual(
            try productionVault.confirmedPlaces(limit: 100, belongingTo: "did:privy:real-owner").map(\.id),
            [savedPlace.id],
            "Reviewer Demo delete must never erase real user local vault records"
        )
    }
}

private final class StubAccountStatusProvider: AccountStatusProviding {
    private let response: AccountStatusResponse?
    private let confirmationResponse: AccountStatusResponse?
    private let error: Error?
    private let confirmationError: Error?
    private(set) var confirmedRefs: [String] = []
    private(set) var presentedRefs: [String?] = []

    init(
        response: AccountStatusResponse,
        confirmationResponse: AccountStatusResponse? = nil,
        confirmationError: Error? = nil
    ) {
        self.response = response
        self.confirmationResponse = confirmationResponse
        self.error = nil
        self.confirmationError = confirmationError
    }

    init(error: Error) {
        self.response = nil
        self.confirmationResponse = nil
        self.error = error
        self.confirmationError = error
    }

    func fetchAccountStatus(storedAccountRef: String?) async throws -> AccountStatusResponse {
        presentedRefs.append(storedAccountRef)
        if let error { throw error }
        return try XCTUnwrap(response)
    }

    func confirmAccount(expectedAccountRef: String) async throws -> AccountStatusResponse {
        confirmedRefs.append(expectedAccountRef)
        if let confirmationError { throw confirmationError }
        return try XCTUnwrap(confirmationResponse ?? response)
    }
}

final class InMemoryAccountReferenceStore: AccountReferenceStoring {
    var value: String?
    var clearError: Error?
    private(set) var saveCount = 0
    private(set) var clearCount = 0

    init(value: String? = nil) {
        self.value = value
    }

    func load() throws -> String? {
        value
    }

    func save(_ accountRef: String) throws {
        value = accountRef
        saveCount += 1
    }

    func clear() throws {
        if let clearError { throw clearError }
        value = nil
        clearCount += 1
    }
}

private final class InMemoryAccountVerifiedOwnerStore: AccountVerifiedOwnerStoring {
    var confirmed: String?
    var unverifiedInteractive: String?
    var offlineRevoked = false

    init(confirmed: String? = nil, unverifiedInteractive: String? = nil, offlineRevoked: Bool = false) {
        self.confirmed = confirmed
        self.unverifiedInteractive = unverifiedInteractive
        self.offlineRevoked = offlineRevoked
    }

    func confirmedOwner() -> String? { confirmed }

    func saveConfirmedOwner(_ userId: String) {
        confirmed = userId
        unverifiedInteractive = nil
        offlineRevoked = false
    }

    func unverifiedInteractiveOwner() -> String? { unverifiedInteractive }

    func markUnverifiedInteractiveOwner(_ userId: String?) {
        unverifiedInteractive = userId
    }

    func isOfflineEligibilityRevoked() -> Bool { offlineRevoked }

    func revokeOfflineEligibility() {
        confirmed = nil
        offlineRevoked = true
    }

    func restoreOfflineEligibility() {
        offlineRevoked = false
    }

    func clear() {
        confirmed = nil
        unverifiedInteractive = nil
        offlineRevoked = false
    }
}
