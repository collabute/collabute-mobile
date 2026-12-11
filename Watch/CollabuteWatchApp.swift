import SwiftUI
import WatchSync

@main
struct CollabuteWatchApp: App {
    @State private var session: WatchSessionManager
    @State private var flow: WatchFlowController
    @State private var recorder: WatchMeetingRecorder
    @State private var obvee: WatchObveeController

    @Environment(\.scenePhase) private var scenePhase

    init() {
        let session = WatchSessionManager()
        let flow = WatchFlowController(sessionManager: session)
        let recorder = WatchMeetingRecorder(sessionManager: session)
        let obvee = WatchObveeController(sessionManager: session)
        _session = State(initialValue: session)
        _flow = State(initialValue: flow)
        _recorder = State(initialValue: recorder)
        _obvee = State(initialValue: obvee)

        #if DEBUG
        if let state = ProcessInfo.processInfo.environment["CB_DEV_WATCH_FLOW_STATE"] {
            flow.applyDebugState(state)
        }
        if let state = ProcessInfo.processInfo.environment["CB_DEV_WATCH_REC_STATE"] {
            recorder.applyDebugState(state)
        }
        if let state = ProcessInfo.processInfo.environment["CB_DEV_WATCH_OBVEE_STATE"] {
            obvee.applyDebugState(state)
        }
        #endif

        WatchIntentBridge.startFlow = { [flow] in
            await flow.toggle(autoStop: true)
        }
        WatchIntentBridge.startObvee = { [obvee] in
            if !obvee.phase.inCall {
                await obvee.startCall()
            }
        }
        WatchIntentBridge.startMeeting = { [recorder] in
            if !recorder.state.isActive {
                await recorder.start(event: nil)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView(
                session: session,
                flow: flow,
                recorder: recorder,
                obvee: obvee
            )
            .onOpenURL { url in
                handleDeepLink(url)
            }
            .onChange(of: session.isSignedIn) { _, signedIn in
                if signedIn {
                    recorder.resumePendingEnds()
                    Task { await session.refreshMeetings() }
                } else {
                    flow.resetForSignOut()
                    obvee.endCall()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if session.isSignedIn {
                        recorder.resumePendingEnds()
                        Task { await session.refreshMeetings() }
                    } else if session.isPhoneReachable {
                        Task { await session.requestContextRefresh() }
                    }
                }
            }
            .task {
                if session.isSignedIn {
                    recorder.resumePendingEnds()
                    await session.refreshMeetings()
                }
            }
        }
    }

    /// Handles launches from Watch Face Complications & Smart Stack widgets:
    /// - `collabute-watch://flow/start`
    /// - `collabute-watch://meeting/start`
    /// - `collabute-watch://obvee/start`
    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "collabute-watch" else { return }
        switch url.host?.lowercased() {
        case "flow":
            if !flow.phase.isActive {
                Task { await flow.start(autoStop: true) }
            }
        case "obvee":
            if !obvee.phase.inCall {
                Task { await obvee.startCall() }
            }
        case "meeting":
            if !recorder.state.isActive {
                Task { await recorder.start(event: nil) }
            }
        default:
            break
        }
    }
}
