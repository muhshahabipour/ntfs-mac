import Foundation
import NTFSCore
import Observation

/// Shared by the menu bar and About window. This never installs or restarts anything.
@MainActor @Observable
final class UpdateModel {
    enum State: Equatable {
        case idle, checking, upToDate, available(ReleaseUpdate), failed
    }

    static let automaticKey = "automaticUpdateChecks"
    private static let notifiedVersionKey = "lastNotifiedUpdateVersion"
    private(set) var state: State = .idle
    @ObservationIgnored private var periodicTask: Task<Void, Never>?

    var available: ReleaseUpdate? {
        if case .available(let update) = state { update } else { nil }
    }
    var isChecking: Bool { state == .checking }

    func start() {
        guard periodicTask == nil else { return }
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                if UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true {
                    await self?.check()
                }
                do { try await Task.sleep(for: .seconds(6 * 60 * 60)) } catch { break }
            }
        }
    }

    func check() async {
        guard !isChecking else { return }
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            state = .failed
            return
        }
        state = .checking
        do {
            if let update = try await ReleaseUpdateChecker.check(currentVersion: version) {
                state = .available(update)
                if Notifier.shared.isEnabled && UserDefaults.standard.string(forKey: Self.notifiedVersionKey) != update.version {
                    Notifier.shared.post(id: "ntfs-update-\(update.version)", title: S.updateAvailable(update.version), body: S.updateNotificationBody)
                    UserDefaults.standard.set(update.version, forKey: Self.notifiedVersionKey)
                }
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed
        }
    }
}
