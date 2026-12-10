import ActivityKit
import Audio
import AVFoundation
@_exported import FlowCore
import FlowShared
import Foundation
import Networking
import Observation
import os
import UIKit
import UserNotifications

private let flowLog = Logger(subsystem: "com.collabute.mobile", category: "flow")

/// One finished dictation, kept so it can be copied again.
public struct FlowEntry: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let text: String
    public let date: Date
}

/// Flow on iPhone: press the Action Button (or the Control Center control, or
/// Siri) to start, press again to stop. What you said is transcribed, cleaned
/// up like desktop Flow, and copied so you can paste it anywhere.
@MainActor
@Observable
public final class FlowController {
    public enum Phase: Equatable, Sendable {
        case idle
        case starting
        case listening
        case finishing
        case copied(String)
        case failed(String)

        public var isActive: Bool {
            switch self {
            case .starting, .listening, .finishing: return true
            default: return false
            }
        }
    }

    public private(set) var phase: Phase = .idle
    /// What has been heard in the current dictation.
    public private(set) var liveText = ""
    public private(set) var history: [FlowEntry] = []
    public var level: Float { capture?.level ?? 0 }
    /// When the current dictation began, while listening (for the timer).
    public var startedAtForDisplay: Date? { phase == .listening ? startedAt : nil }

    private let api: FlowAPI
    private let tokens: FlowSpareToken
    private var capture: FlowAudioCapture?
    private var stream: FlowTranscriptionStream?
    private var pump: Task<Void, Never>?
    /// Opening the transcription socket; stop() reads its outcome.
    private var opening: Task<Void, Error>?
    private var listener: Task<Void, Never>?
    /// Replacing a stream that ended or failed; stop() waits for it.
    private var reopening: Task<Bool, Never>?
    private var activity: Activity<FlowActivityAttributes>?
    private var startedAt = Date()
    /// Text from streams the provider ended early, before the user stopped.
    private var heardBefore = ""
    private var reopenCount = 0
    private var lastActivityUpdate = Date.distantPast
    private var finishWaiter: (id: UUID, continuation: CheckedContinuation<String?, Never>)?
    private var safetyStop: Task<Void, Never>?
    private var microphone: MicrophoneArbiter.Lease?

    private static let maxReopens = 3
    private static let maxDuration: Duration = .seconds(10 * 60)
    private var lastHeardAt = Date.now
    private var quietStop: Task<Void, Never>?

    /// Runs before the transcription socket opens, alongside the microphone
    /// starting: the app restores and refreshes the login here, so a press of
    /// the Action Button reaches the microphone at once (iOS only lets a
    /// background app start recording right away).
    public var beforeConnect: (@MainActor () async -> Void)?

    /// Stop and copy by itself once the speaker goes quiet.
    private func startQuietStop() {
        guard quietStop == nil else { return }
        lastHeardAt = .now
        quietStop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.phase == .listening else { return }
                let quiet = Date.now.timeIntervalSince(self.lastHeardAt)
                if FlowAutoStop.shouldStop(quietFor: quiet, heard: self.liveText) {
                    FlowDiagnostics.note("auto-stop after \(String(format: "%.1f", quiet))s quiet")
                    // Not cancelled by stop(): its final wait must run.
                    self.quietStop = nil
                    await self.stop()
                    return
                }
            }
        }
    }
    private static let historyKey = "flow.history"
    private static let historyLimit = 50

    public init(api: FlowAPI) {
        self.api = api
        self.tokens = FlowSpareToken(mint: { [api] in try await api.voiceToken() })
        // Left the app while listening: there's no orb to tap any more, so
        // finish when the speaker goes quiet, like the Action Button.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.phase == .listening else { return }
                FlowDiagnostics.note("left the app while listening; auto-stop on")
                self.startQuietStop()
            }
        }
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let saved = try? JSONDecoder().decode([FlowEntry].self, from: data) {
            history = saved
        }
    }

    // MARK: - Public controls

    /// - Parameter autoStop: stop and copy by itself once the speaker goes
    ///   quiet. The Action Button and Control Center use it: iOS never tells
    ///   an app the button was released.
    public func toggle(autoStop: Bool = false) async {
        if phase.isActive {
            await stop()
        } else {
            await start(autoStop: autoStop)
        }
    }

    /// True when the last start found the microphone blocked because the app
    /// was in the background. The Action Button then brings the app forward.
    public private(set) var blockedInBackground = false

    public func start(autoStop: Bool = false) async {
        guard !phase.isActive else { return }
        blockedInBackground = false
        pendingCopy = nil
        phase = .starting
        let consent = await VoiceConsent.shared.request()
        guard phase == .starting else { return }
        guard consent == .granted else {
            // In the background the intent opens Collabute and asks there.
            blockedInBackground = consent == .needsForeground
            phase = .idle
            resolveWaiters(nil)
            return
        }
        FlowDiagnostics.note("start: app state \(UIApplication.shared.applicationState.rawValue), mic \(AVAudioApplication.shared.recordPermission.rawValue)")
        liveText = ""
        heardBefore = ""
        streamAudio = Data()
        reopenCount = 0
        startedAt = .now
        // An audio-recording intent must show a Live Activity as recording starts.
        startActivity()

        let allowed = await microphoneAllowed()
        // Stopped (or failed) while iOS was asking: don't open the mic now.
        guard phase == .starting else { return }
        guard allowed else {
            await fail(FlowError.microphoneDenied.localizedDescription)
            return
        }

        do {
            microphone = try MicrophoneArbiter.shared.acquire(.flow) { [weak self] in
                self?.yieldMicrophone()
            }
        } catch {
            await fail(error.localizedDescription)
            return
        }

        let capture = FlowAudioCapture()
        capture.onLost = { [weak self] in
            Task { @MainActor in
                guard let self, self.phase == .listening else { return }
                await self.stop()
            }
        }
        do {
            try capture.start()
        } catch {
            releaseMicrophone()
            FlowDiagnostics.note("capture start failed: \((error as NSError).domain) \((error as NSError).code)")
            if UIApplication.shared.applicationState != .active {
                // iOS keeps the mic from a background app; the intent opens
                // Collabute and tries again there.
                blockedInBackground = true
                endActivity(.failed, text: "", after: 0)
                phase = .idle
                resolveWaiters(nil)
                return
            }
            await fail(FlowError.microphoneUnavailable.localizedDescription)
            return
        }
        self.capture = capture
        phase = .listening
        FlowSounds.begin()
        updateActivity(.listening, text: "")
        startMeter()

        // The microphone is already buffering. The pump waits for the socket,
        // so a quick second press still sends what was said, and stop() never
        // leaves a socket opening behind it.
        let opening = Task<Void, Error> { @MainActor [weak self] in
            await self?.beforeConnect?()
            try await self?.openStream()
        }
        self.opening = opening
        pump = Task { [weak self] in
            guard (try? await opening.value) != nil else { return }
            for await chunk in capture.chunks {
                guard let self else { return }
                self.keepForReplay(chunk)
                await self.stream?.send(chunk)
            }
        }
        do {
            try await opening.value
        } catch {
            FlowDiagnostics.note("open stream failed: \(Self.describe(error))")
            // Stop was already pressed; it reports this.
            guard phase == .listening else { return }
            stopCapture()
            await fail(Self.message(for: error))
            return
        }
        guard phase == .listening else { return }
        if autoStop { startQuietStop() }
        safetyStop = Task { [weak self] in
            try? await Task.sleep(for: Self.maxDuration)
            guard let self, self.phase == .listening else { return }
            await self.stop()
        }
    }

    public func stop() async {
        guard phase == .listening || phase == .starting else {
            // The island's Stop on a run iOS killed: nothing is running, so
            // just close the leftover island.
            if !phase.isActive, activity == nil, pendingCopy == nil { Self.endStaleActivities(except: nil) }
            return
        }
        phase = .finishing
        meter?.cancel()
        meter = nil
        let finishing = UIApplication.shared.beginBackgroundTask(withName: "flow.finish")
        defer { if finishing != .invalid { UIApplication.shared.endBackgroundTask(finishing) } }
        FlowSounds.end()
        safetyStop?.cancel()
        quietStop?.cancel()
        quietStop = nil
        updateActivity(.finishing, text: liveText)

        stopCapture()
        await pump?.value
        pump = nil
        // A reconnect in flight finishes first: its new stream gets the
        // replayed audio, so the last words aren't lost.
        _ = await reopening?.value

        if let sent = await stream?.stats {
            FlowDiagnostics.note("stop: sent \(sent.bytes) bytes, \(sent.parts) parts")
            flowLog.info("flow stop: sent \(sent.bytes, privacy: .public) bytes, \(sent.parts, privacy: .public) parts back")
            let summary = await stream?.summary ?? ""
            flowLog.info("flow parts: \(summary, privacy: .public)")
        }
        var heard = joined(heardBefore, await stream?.text ?? "")
        if let stream {
            await stream.finishAudio()
            if let finalText = await waitForFinish(timeout: .seconds(8)) {
                heard = joined(heardBefore, finalText)
            }
            await stream.close()
        }
        stream = nil
        listener?.cancel()
        listener = nil

        let opened = await opening?.result
        opening = nil
        if case .failure(let error) = opened {
            await fail(Self.message(for: error))
            return
        }

        let spoken = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else {
            await fail("Didn't catch anything. Try again.")
            return
        }

        var text = spoken
        do {
            text = try await api.clean(spoken)
        } catch {
            // The raw transcript is still useful: copy it.
            flowLog.warning("flow clean failed, copying raw transcript")
        }

        remember(text)
        liveText = text
        phase = .copied(text)
        let shortcutCopies = copyHandledByShortcut
        copyHandledByShortcut = false
        resolveWaiters(text)
        if copyNow(text) || shortcutCopies {
            // From "Dictate with Flow", the Shortcut's Copy to Clipboard
            // step copies it (Shortcuts may write the clipboard; we may not).
            FlowSounds.copied()
            endActivity(.copied, text: text, after: 6)
        } else {
            // iOS ignores clipboard writes from a background app. Keep the
            // text and leave the island up with a Copy button.
            pendingCopy = text
            FlowDiagnostics.note("clipboard blocked in the background; waiting for Copy")
            holdActivityForCopy(text)
        }
    }

    /// Text that couldn't be copied yet (the app was in the background).
    public private(set) var pendingCopy: String?

    /// Set by the "Dictate with Flow" Shortcuts action: the Shortcut copies
    /// the text it returns, so the island can say Copied.
    public var copyHandledByShortcut = false

    private var doneWaiters: [CheckedContinuation<String?, Never>] = []

    /// The finished text of the current dictation (nil if it failed). Returns
    /// at once when nothing is running.
    public func waitUntilDone() async -> String? {
        guard phase.isActive else {
            if case .copied(let text) = phase { return text }
            return nil
        }
        return await withCheckedContinuation { doneWaiters.append($0) }
    }

    private func resolveWaiters(_ text: String?) {
        let waiters = doneWaiters
        doneWaiters = []
        waiters.forEach { $0.resume(returning: text) }
    }

    /// Writes the clipboard; true if iOS took it.
    @discardableResult
    private func copyNow(_ text: String) -> Bool {
        let before = UIPasteboard.general.changeCount
        UIPasteboard.general.string = text
        let took = UIPasteboard.general.changeCount != before
        FlowDiagnostics.note("copy \(text.count) chars: \(took ? "ok" : "blocked"), app state \(UIApplication.shared.applicationState.rawValue)")
        return took
    }

    /// The island's Copy button, or the app coming to the front.
    @discardableResult
    public func copyPending() -> Bool {
        guard let text = pendingCopy else { return false }
        guard copyNow(text) else { return false }
        pendingCopy = nil
        FlowSounds.copied()
        endActivity(.copied, text: text, after: 2)
        return true
    }

    /// Receives a finished dictation from the paired Apple Watch, saves it to
    /// Flow history, and copies it to the iPhone / Universal Clipboard. Returns
    /// `true` if iOS accepted the clipboard write immediately, or `false` if it
    /// was queued for foreground copy (with a local notification).
    @discardableResult
    public func receiveFromWatch(text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        remember(trimmed)
        if !phase.isActive {
            liveText = trimmed
            phase = .copied(trimmed)
        }
        if copyNow(trimmed) {
            pendingCopy = nil
            FlowSounds.copied()
            return true
        }
        pendingCopy = trimmed
        postWatchCopyNotification(trimmed)
        return false
    }

    private func postWatchCopyNotification(_ text: String) {
        let content = UNMutableNotificationContent()
        content.title = "Dictation from Apple Watch"
        let preview = text.count <= 120 ? text : String(text.prefix(117)) + "…"
        content.body = "Tap to copy: \(preview)"
        content.sound = .default
        content.userInfo = ["target": "none"]
        let request = UNNotificationRequest(
            identifier: "flow.watch.copy",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func holdActivityForCopy(_ text: String) {
        meter?.cancel()
        meter = nil
        guard let activity else { return }
        let state = FlowActivityAttributes.ContentState(phase: .copied, text: String(text.prefix(160)), startedAt: startedAt, needsCopy: true)
        let handle = ActivityHandle(activity)
        Task { await handle.activity.update(.init(state: state, staleDate: nil)) }
    }

    /// Mint a spare token so the next dictation starts at once. Call when the
    /// app becomes active while signed in.
    public func warmUp() {
        Task { await tokens.warm() }
    }

    /// Sign-out: drops the spare token (minted for the old account) and the
    /// recent dictations, which are that account's words.
    public func reset() {
        Task { await tokens.clear() }
        pendingCopy = nil
        clearHistory()
        if case .copied = phase { phase = .idle; liveText = "" }
    }

    public func copy(_ entry: FlowEntry) {
        copyNow(entry.text)
    }

    public func delete(_ entry: FlowEntry) {
        history.removeAll { $0.id == entry.id }
        saveHistory()
    }

    public func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: Self.historyKey)
    }

    // MARK: - Streaming

    /// Audio since the current stream's words were last secured: everything
    /// sent to the current stream, plus what was captured while reconnecting.
    /// A new stream gets it first, so a stream that fails before it heard
    /// anything loses no words (≤ 60 s).
    private var streamAudio = Data()
    private static let maxReplayBytes = FlowTranscriptionStream.sampleRate * 2 * 60

    private func keepForReplay(_ chunk: Data) {
        guard streamAudio.count + chunk.count <= Self.maxReplayBytes else { return }
        streamAudio.append(chunk)
    }

    private func openStream() async throws {
        let began = ContinuousClock.now
        let token = try await tokens.take()
        let gotToken = ContinuousClock.now
        guard let url = token.webSocketURL else { throw URLError(.badURL) }
        let stream = FlowTranscriptionStream(url: url, token: token.token)
        try await stream.open()
        // Send what's waiting, then whatever arrived meanwhile, then hand the
        // stream to the pump (no suspension between the last check and that).
        var sent = 0
        while sent < streamAudio.count {
            let pending = streamAudio.subdata(in: sent..<streamAudio.count)
            await stream.send(pending)
            sent += pending.count
        }
        if sent > 0 { FlowDiagnostics.note("replayed \(sent) bytes into the new stream") }
        FlowDiagnostics.note("stream open: token \((gotToken - began).ms)ms, socket \((ContinuousClock.now - gotToken).ms)ms")
        flowLog.info("flow stream open: token \((gotToken - began).ms, privacy: .public)ms, socket \((ContinuousClock.now - gotToken).ms, privacy: .public)ms")
        self.stream = stream
        listener = Task { [weak self] in
            for await event in stream.events {
                guard let self else { return }
                await self.handle(event)
            }
        }
    }

    private func handle(_ event: FlowTranscriptionStream.Event) async {
        switch event {
        case .heard(let text):
            let next = joined(heardBefore, text)
            if next != liveText { lastHeardAt = .now }
            liveText = next
        case .finished(let text):
            if phase == .finishing {
                finishWaiter?.continuation.resume(returning: text)
                finishWaiter = nil
            } else if phase == .listening {
                FlowDiagnostics.note("stream ended early, reopen \(reopenCount + 1)")
                // The provider ended the stream before the user stopped: keep
                // what was heard and carry on in a new stream, as desktop does.
                heardBefore = joined(heardBefore, text)
                streamAudio = Data()
                guard await !reopenStream(keepingTextOfOld: false), phase == .listening else { return }
                await stop()
            }
        case .failed(let message):
            if phase == .finishing {
                finishWaiter?.continuation.resume(returning: nil)
                finishWaiter = nil
            } else if phase == .listening {
                // A provider hiccup shouldn't end the dictation: keep what was
                // heard and carry on in a new stream with a fresh token.
                if reopenCount < Self.maxReopens {
                    FlowDiagnostics.note("stream failed (\(message.prefix(80))), reconnecting \(reopenCount + 1)")
                } else {
                    FlowDiagnostics.note("stream failed (\(message.prefix(80))), reconnect limit reached")
                }
                guard await !reopenStream(keepingTextOfOld: true), phase == .listening else { return }
                if heardBefore.isEmpty {
                    stopCapture()
                    await fail(message)
                } else {
                    await stop()
                }
            }
        }
    }

    /// Swaps in a new stream with a fresh token; true if one opened. The work
    /// is registered before its first suspension so stop() can wait for it: a
    /// press meanwhile still gets the words, and no socket opens after the
    /// dictation has ended.
    private func reopenStream(keepingTextOfOld keepText: Bool) async -> Bool {
        let old = stream
        stream = nil
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            if keepText {
                // It heard something: keep its words, and only the audio from
                // here on goes to the next stream. Nothing heard: replay it all.
                let oldText = await old?.text ?? ""
                if !oldText.isEmpty { self.streamAudio = Data() }
                self.heardBefore = self.joined(self.heardBefore, oldText)
            }
            await old?.close()
            guard self.reopenCount < Self.maxReopens else { return false }
            // If stop() already started and there is no buffered audio left to
            // replay, don't open an unused WebSocket just to close it.
            if self.phase != .listening && self.streamAudio.isEmpty { return false }
            self.reopenCount += 1
            do {
                try await self.openStream()
                return true
            } catch {
                FlowDiagnostics.note("reconnect failed: \(Self.describe(error))")
                return false
            }
        }
        reopening = task
        let opened = await task.value
        if reopening == task { reopening = nil }
        return opened
    }

    private func waitForFinish(timeout: Duration) async -> String? {
        let id = UUID()
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            finishWaiter = (id, continuation)
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                // Only this wait's own timeout: a later dictation's wait isn't ours.
                guard let self, let waiter = self.finishWaiter, waiter.id == id else { return }
                self.finishWaiter = nil
                waiter.continuation.resume(returning: nil)
            }
        }
    }

    // MARK: - Microphone

    /// A meeting recording or Obvee took the microphone: stop listening now
    /// and finish with what was heard.
    private func yieldMicrophone() {
        microphone = nil
        guard phase.isActive else { return }
        FlowDiagnostics.note("microphone taken by another feature; finishing")
        capture?.stop()
        capture = nil
        Task { await stop() }
    }

    private func stopCapture() {
        capture?.stop()
        capture = nil
        releaseMicrophone()
    }

    private func releaseMicrophone() {
        MicrophoneArbiter.shared.release(microphone)
        microphone = nil
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    // MARK: - Helpers

    private func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default:
            // From the Action Button the app may be in the background and can't
            // ask; the request then returns false and the user is told why.
            return await AVAudioApplication.requestRecordPermission()
        }
    }

    private func fail(_ message: String) async {
        FlowDiagnostics.note("failed: \(message)")
        stopCapture()
        safetyStop?.cancel()
        pump?.cancel()
        pump = nil
        await stream?.close()
        stream = nil
        listener?.cancel()
        listener = nil
        phase = .failed(message)
        copyHandledByShortcut = false
        resolveWaiters(nil)
        FlowSounds.failed()
        endActivity(.failed, text: message, after: 6)
    }

    private func remember(_ text: String) {
        history.insert(FlowEntry(id: UUID(), text: text, date: .now), at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        saveHistory()
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    private func joined(_ a: String, _ b: String) -> String {
        [a, b].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func message(for error: Error) -> String {
        if let api = error as? APIError {
            if case .unauthorized = api { return FlowError.notSignedIn.localizedDescription }
            return api.userMessage
        }
        return (error as? LocalizedError)?.errorDescription ?? "Flow couldn't start. Try again."
    }

    // MARK: - Live Activity

    private func startActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            FlowDiagnostics.note("live activity: turned off in Settings")
            return
        }
        // One island at a time: close any Flow activity a suspended run left.
        Self.endStaleActivities(except: nil)
        levels = []
        let state = FlowActivityAttributes.ContentState(phase: .listening, text: "", startedAt: startedAt, levels: [])
        do {
            activity = try Activity.request(
                attributes: FlowActivityAttributes(),
                content: .init(state: state, staleDate: Self.liveStaleDate()),
                pushType: nil
            )
            FlowDiagnostics.note("live activity started")
        } catch {
            FlowDiagnostics.note("live activity failed: \(error)")
        }
    }

    /// Ends Flow (not Obvee) activities other than `keep`. Called at start and
    /// on launch, for islands a suspended app never got to close.
    public static func endStaleActivities(except keep: String?) {
        for stale in Activity<FlowActivityAttributes>.activities where !stale.attributes.isObvee && stale.id != keep {
            let handle = ActivityHandle(stale)
            Task { await handle.activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// The last few voice levels for the island's bars.
    private var levels: [Double] = []
    private var meter: Task<Void, Never>?
    private static let levelCount = 5

    /// While listening, the island follows the voice: a level sample and the
    /// latest words twice a second.
    private func startMeter() {
        meter?.cancel()
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(450))
                guard let self, self.phase == .listening else { return }
                let sample = Double(min(1, max(0, self.level * 1.4)))
                self.levels.append((sample * 10).rounded() / 10)
                if self.levels.count > Self.levelCount { self.levels.removeFirst(self.levels.count - Self.levelCount) }
                self.updateActivity(.listening, text: self.liveText)
            }
        }
    }

    private func updateActivity(_ phase: FlowActivityAttributes.ContentState.Phase, text: String) {
        guard let activity else { return }
        lastActivityUpdate = .now
        let state = FlowActivityAttributes.ContentState(
            phase: phase,
            text: String(text.suffix(160)),
            startedAt: startedAt,
            levels: phase == .listening ? levels : nil
        )
        let handle = ActivityHandle(activity)
        Task { await handle.activity.update(.init(state: state, staleDate: Self.liveStaleDate())) }
    }

    /// While listening or finishing the island is refreshed every half
    /// second; if the app dies it goes stale and says Flow stopped.
    private static func liveStaleDate() -> Date { .now.addingTimeInterval(20) }

    private func endActivity(_ phase: FlowActivityAttributes.ContentState.Phase, text: String, after seconds: TimeInterval) {
        meter?.cancel()
        meter = nil
        guard let activity else { return }
        self.activity = nil
        let state = FlowActivityAttributes.ContentState(phase: phase, text: String(text.prefix(160)), startedAt: startedAt)
        let handle = ActivityHandle(activity)
        // From the Action Button the app is in the background and iOS suspends
        // it once the microphone is off; keep it awake until the island has
        // shown the result and closed, or it hangs on "listening".
        let background = UIApplication.shared.beginBackgroundTask(withName: "flow.island")
        Task {
            // An ended activity leaves the Dynamic Island at once, so show the
            // result as an update first and end it after a moment.
            if seconds > 0 {
                await handle.activity.update(.init(state: state, staleDate: nil))
                try? await Task.sleep(for: .seconds(min(seconds, 2.5)))
            }
            await handle.activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .immediate)
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }
}

/// `Activity` is thread-safe (ActivityKit updates it from any thread) but isn't
/// marked `Sendable`; this carries it into the update task.
private struct ActivityHandle: @unchecked Sendable {
    let activity: Activity<FlowActivityAttributes>
    init(_ activity: Activity<FlowActivityAttributes>) { self.activity = activity }
}

private extension Duration {
    var ms: Int { Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000) }
}
