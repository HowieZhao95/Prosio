import AppKit
import AVFoundation
import ProsioCore
import Testing

@MainActor
struct OnboardingTests {
    @Test func microphoneStatusMatchesRecordingAuthorization() {
        #expect(PermissionStatus.microphone(.authorized) == .granted)
        #expect(PermissionStatus.microphone(.notDetermined) == .notDetermined)
        #expect(PermissionStatus.microphone(.denied) == .denied)
        #expect(PermissionStatus.microphone(.restricted) == .denied)
    }

    @Test func quittingForPermissionChangesResumesButExplicitCloseStaysDismissed() {
        let defaults = isolatedDefaults()
        let progress = OnboardingProgress(defaults: defaults)
        progress.select(.capture)
        progress.handleWindowClose(isTerminating: true)
        let afterRestart = OnboardingProgress(defaults: defaults)
        #expect(afterRestart.shouldPresentOnLaunch)
        #expect(afterRestart.page == .capture)
        afterRestart.handleWindowClose(isTerminating: false)
        #expect(!OnboardingProgress(defaults: defaults).shouldPresentOnLaunch)
    }
    @Test func permissionRecheckUsesActualStatusAndDoesNotTreatAnotherGrantAsSuccess() {
        #expect(!OnboardingPermission.microphone.isGranted(statuses: [.microphone: .denied, .accessibility: .granted], screenCapture: true))
        #expect(!OnboardingPermission.screenCapture.isGranted(statuses: [.microphone: .granted], screenCapture: false))
        #expect(OnboardingPermission.accessibility.isGranted(statuses: [.accessibility: .granted], screenCapture: false))
        #expect(OnboardingPermission.screenCapture.isGranted(statuses: [:], screenCapture: true))
        #expect(!OnboardingPermission.inputMonitoring.isGranted(statuses: [.accessibility: .granted], screenCapture: true))
    }
    private func isolatedDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: "prosio-onboarding-tests-\(UUID().uuidString)")!
        return defaults
    }

    @Test func deferredSetupSurvivesRelaunchWithoutClaimingExperience() {
        let defaults = isolatedDefaults()
        let progress = OnboardingProgress(defaults: defaults)
        #expect(progress.shouldPresentOnLaunch)
        progress.select(.capture)
        progress.dismiss()
        let reloaded = OnboardingProgress(defaults: defaults)
        #expect(!reloaded.shouldPresentOnLaunch)
        #expect(reloaded.page == .capture)
        #expect(reloaded.experienced.isEmpty)
        reloaded.reopen()
        #expect(reloaded.page == .voice)
        #expect(!reloaded.shouldPresentOnLaunch)
    }

    @Test func sequentialNavigationAndSidebarUseSameProgress() {
        let defaults = isolatedDefaults()
        let progress = OnboardingProgress(defaults: defaults)
        #expect(progress.previous == nil)
        progress.select(.notes)
        #expect(progress.previous == .capture)
        #expect(progress.next == .tools)
        progress.markExperienced(.notes)
        progress.select(.ready)
        #expect(progress.next == nil)
        let reloaded = OnboardingProgress(defaults: defaults)
        #expect(reloaded.experienced == [.notes])
        #expect(reloaded.page == .ready)
        #expect(reloaded.shouldPresentOnLaunch)
    }

    @Test func missingDictationTargetPreservesPunctuationForManualPaste() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let settings = AppSettings(defaults: isolatedDefaults())
        settings.restoreClipboard = true
        let inserter = TextInserter(settings: settings, focus: FocusContextProvider(), pasteboard: board)
        let result = "开会时间改了吗？\n明天上午十点，别忘了。"
        let closed = TestPracticeTarget(identifier: "closed", selection: nil)
        let practice = PracticeTextRouting.context(for: closed)
        closed.practiceAvailable = false
        inserter.practiceTarget = { closed }
        let contexts: [FocusContext?] = [nil, FocusContext(processID: -1), practice, FocusContext(isSecureInput: true)]
        for context in contexts {
            board.clearContents()
            board.setString("原来的内容", forType: .string)
            let outcome = await inserter.insert(result, into: context)
            #expect(outcome == .copiedToClipboard)
            #expect(board.string(forType: .string) == result)
            #expect(board.types?.contains(.init("org.nspasteboard.TransientType")) == false)
        }
        try await Task.sleep(for: .milliseconds(850))
        #expect(board.string(forType: .string) == result)
    }

    @Test func lostCaretAndChangedSelectionDoNotMatchOriginalDestination() {
        let caret = CFRange(location: 6, length: 0)
        #expect(FocusContextProvider.sameInsertionRange(caret, caret))
        #expect(!FocusContextProvider.sameInsertionRange(caret, nil))
        #expect(!FocusContextProvider.sameInsertionRange(caret, CFRange(location: 3, length: 0)))
        #expect(!FocusContextProvider.sameInsertionRange(CFRange(location: 6, length: 5), caret))
    }

    @Test func ordinaryDictationFollowsCaretOnlyInsideTheSameField() {
        let start = CFRange(location: 1, length: 0)
        let moved = CFRange(location: 5, length: 0)
        let selection = CFRange(location: 1, length: 3)
        #expect(FocusContextProvider.canInsertAtCurrentCaret(start, moved, hadSelection: false))
        #expect(FocusContextProvider.canInsertAtCurrentCaret(nil, moved, hadSelection: false))
        #expect(!FocusContextProvider.canInsertAtCurrentCaret(nil, selection, hadSelection: false))
        #expect(!FocusContextProvider.canInsertAtCurrentCaret(start, moved, hadSelection: true))
        #expect(!FocusContextProvider.canInsertAtCurrentCaret(start, nil, hadSelection: false))
        #expect(!FocusContextProvider.canInsertAtCurrentCaret(start, selection, hadSelection: false))
        #expect(!FocusContextProvider.canInsertAtCurrentCaret(selection, moved, hadSelection: true))
        #expect(FocusContextProvider.canInsertAtCurrentCaret(selection, selection, hadSelection: true))
        #expect(!FocusContextProvider.sameInsertionRange(start, moved))
    }

    @Test func targetRetriesMissingAXDataAndStopsOnARealChange() async {
        typealias Attempt = Result<Int, FocusContextProvider.TargetFailure>
        var attempts: [Attempt] = [.failure(.unavailable), .failure(.rangeUnavailable), .success(1)]
        let recovered = await TextInserter.resolveTarget { attempts.removeFirst() }
        #expect(recovered == .success(1))
        for reason in [FocusContextProvider.TargetFailure.differentField, .secure, .permission, .appChanged,
                       .noOriginal, .readOnly, .selectionChanged] {
            var count = 0
            let blocked: Attempt = await TextInserter.resolveTarget {
                count += 1
                return .failure(reason)
            }
            #expect(blocked == .failure(reason))
            #expect(count == 1)
        }
        var failures = 0
        let unavailable: Attempt = await TextInserter.resolveTarget {
            failures += 1
            return .failure(.unavailable)
        }
        #expect(unavailable == .failure(.unavailable))
        #expect(failures == 3)
    }

    @Test func postingPasteAloneDoesNotProveInsertion() async {
        let start = CFRange(location: 4, length: 0)
        let missing = await TextInserter.pasteMovedCaret(from: start) { nil }
        let unchanged = await TextInserter.pasteMovedCaret(from: start) { start }
        var reads = 0
        let delayed = await TextInserter.pasteMovedCaret(from: start) {
            reads += 1
            return reads == 1 ? start : CFRange(location: 10, length: 0)
        }
        #expect(!missing)
        #expect(!unchanged)
        #expect(delayed)
    }

    @Test func selectedPracticeTextRoutesToOriginalTargetWithoutClipboardChange() async {
        let defaults = isolatedDefaults()
        let inserter = TextInserter(settings: AppSettings(defaults: defaults), focus: FocusContextProvider())
        let target = TestPracticeTarget(identifier: "first", selection: "一段需要改写的文字")
        inserter.practiceTarget = { target }
        let context = PracticeTextRouting.context(for: target)
        #expect(context.selectedText == "一段需要改写的文字")
        let clipboardRevision = NSPasteboard.general.changeCount
        let outcome = await inserter.insert("简短的结果", into: context)
        #expect(outcome == .accessibility)
        #expect(target.inserted == "简短的结果")
        #expect(NSPasteboard.general.changeCount == clipboardRevision)
    }

    @Test func practiceIdentityCannotMatchDifferentOrClosedEditor() {
        let first = TestPracticeTarget(identifier: "first", selection: nil)
        let second = TestPracticeTarget(identifier: "second", selection: nil)
        let context = PracticeTextRouting.context(for: first)
        #expect(!PracticeTextRouting.matches(second, context: context))
        first.practiceAvailable = false
        #expect(!PracticeTextRouting.matches(first, context: context))
        var external = context
        external.processID = -1
        #expect(!PracticeTextRouting.isPractice(external))
    }

    @Test func explicitPracticeDestinationDoesNotRequireForegroundAndRestoresNestedTarget() {
        let focus = FocusContextProvider()
        let outer = TestPracticeTarget(identifier: "outer", selection: "原文")
        let inner = TestPracticeTarget(identifier: "inner", selection: nil)
        focus.withPracticeTarget(outer) {
            #expect(PracticeTextRouting.matches(outer, context: focus.currentContext()))
            focus.withPracticeTarget(inner) {
                #expect(PracticeTextRouting.matches(inner, context: focus.currentContext()))
            }
            #expect(PracticeTextRouting.matches(outer, context: focus.currentContext()))
        }
    }

    @Test func realPracticeEditorReplacesCapturedSelectionAndProtectsNewEdits() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let text = OnboardingPracticeTextView(frame: window.contentView!.bounds)
        window.contentView = text
        text.string = "Hello world"
        text.setSelectedRange(NSRange(location: 6, length: 5))
        let context = PracticeTextRouting.context(for: text)
        #expect(context.selectedText == "world")
        text.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(text.insertPracticeText("Prosio"))
        #expect(text.string == "Hello Prosio")
        text.preparePracticeInsertion()
        text.string = "A newer edit"
        #expect(!text.insertPracticeText("Late result"))
        #expect(text.string == "A newer edit")
    }
}

@MainActor
private final class TestPracticeTarget: PracticeTextTarget {
    let practiceIdentifier: String
    var practiceSelectedText: String?
    var practiceAvailable = true
    var inserted: String?
    init(identifier: String, selection: String?) { practiceIdentifier = identifier; practiceSelectedText = selection }
    func preparePracticeInsertion() {}
    func insertPracticeText(_ text: String) -> Bool { inserted = text; return true }
}
