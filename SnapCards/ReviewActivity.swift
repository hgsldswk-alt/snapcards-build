import ActivityKit
import SwiftUI

extension View {
    func reviewActivity(completed: Int, total: Int, enabled: Bool) -> some View {
        modifier(ReviewActivity(completed: completed, total: total, enabled: enabled))
    }
}

struct ReviewActivity: ViewModifier {
    let completed: Int
    let total: Int
    let enabled: Bool
    @AppStorage("showReviewActivity") private var optedIn = false
    @State private var session: Activity<ReviewAttributes>?
    @State private var pending: Task<Void, Never>?

    private var progress: ActivityContent<ReviewAttributes.ContentState> {
        ActivityContent(state: .init(completed: completed), staleDate: Date().addingTimeInterval(3600))
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard enabled, optedIn, completed < total, session == nil,
                      ActivityAuthorizationInfo().areActivitiesEnabled else { return }
                session = try? Activity.request(attributes: ReviewAttributes(total: total),
                                                content: progress, pushType: nil)
            }
            .onChange(of: completed) { _, count in
                guard let session else { return }
                if count == total { finish() }
                else {
                    let update = progress
                    let previous = pending
                    previous?.cancel()
                    pending = Task {
                        await previous?.value
                        guard !Task.isCancelled else { return }
                        await session.update(update)
                    }
                }
            }
            .onDisappear { finish() }
    }

    private func finish() {
        guard let active = session else { return }
        session = nil
        let last = progress
        let previous = pending
        pending = nil
        previous?.cancel()
        Task {
            await previous?.value
            await active.end(last, dismissalPolicy: .immediate)
        }
    }

    static func endInterruptedSessions() {
        let interrupted = Activity<ReviewAttributes>.activities
        Task {
            for previous in interrupted {
                await previous.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
