import SwiftUI
import WatchSync

@main
struct CollabuteWatchApp: App {
    @State private var session: WatchSessionManager
    @State private var flow: WatchFlowController
    @State private var recorder: WatchMeetingRecorder
    @State private var selectedPage: WatchRootView.Page = .flow

    @Environment(\.scenePhase) private var scenePhase

    init() {
        let session = WatchSessionManager()
        let flow = WatchFlowController(sessionManager: session)
        let recorder = WatchMeetingRecorder(sessionManager: session)
        _session = State(initialValue: session)
        _flow = State(initialValue: flow)
        _recorder = State(initialValue: recorder)

        WatchIntentBridge.startFlow = { [flow] in
            await flow.toggle(autoStop: true)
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
                selectedPage: $selectedPage
            )
            .onOpenURL { url in
                handleDeepLink(url)
            }
            .onChange(of: session.isSignedIn) { _, signedIn in
                if signedIn {
                    flow.warmUp()
                    recorder.resumePendingEnds()
                } else {
                    flow.resetForSignOut()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    flow.warmUp()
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
                    flow.warmUp()
                    recorder.resumePendingEnds()
                    await session.refreshMeetings()
                }
            }
        }
    }

    /// Handles launches from Watch Face Complications & Smart Stack widgets:
    /// - `collabute-watch://flow/start`
    /// - `collabute-watch://meeting/start`
    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "collabute-watch" else { return }
        switch url.host?.lowercased() {
        case "flow":
            selectedPage = .flow
            if !flow.phase.isActive {
                Task { await flow.start(autoStop: true) }
            }
        case "meeting":
            selectedPage = .meetings
            if !recorder.state.isActive {
                Task { await recorder.start(event: nil) }
            }
        default:
            break
        }
    }
}
