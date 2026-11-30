import AppKit
import Foundation

struct AffinityState: Equatable {
    var frontmostPID: pid_t?
    var frontmostName: String?
    var runningAffinityCount: Int
    var isAffinityRunning: Bool { runningAffinityCount > 0 }
}

final class AffinityMonitor {
    private var targetBundleIds: Set<String>
    private var observers: [NSObjectProtocol] = []
    private(set) var state = AffinityState(frontmostPID: nil, frontmostName: nil, runningAffinityCount: 0)

    var onStateChanged: ((AffinityState) -> Void)?
    var onSystemWake: (() -> Void)?

    init(targetBundleIds: [String]) {
        self.targetBundleIds = Set(targetBundleIds.map { $0.lowercased() })
        startObserving()
        refreshState(notify: false)
    }

    deinit {
        let nc = NSWorkspace.shared.notificationCenter
        for obs in observers { nc.removeObserver(obs) }
    }

    var runningAffinityPID: pid_t? {
        if let pid = state.frontmostPID { return pid }
        return NSWorkspace.shared.runningApplications.first { app in
            guard let bid = app.bundleIdentifier?.lowercased() else { return false }
            return matchesTarget(bid)
        }?.processIdentifier
    }

    func updateTargetBundleIds(_ ids: [String]) {
        self.targetBundleIds = Set(ids.map { $0.lowercased() })
        refreshState(notify: true)
    }

    func refreshState(notify: Bool = true) {
        let ws = NSWorkspace.shared
        let front = ws.frontmostApplication
        let frontBundle = front?.bundleIdentifier?.lowercased() ?? ""
        let isFrontAffinity = matchesTarget(frontBundle)

        let runningCount = ws.runningApplications.filter { app in
            guard let bid = app.bundleIdentifier?.lowercased() else { return false }
            return matchesTarget(bid)
        }.count

        let newState = AffinityState(
            frontmostPID: isFrontAffinity ? front?.processIdentifier : nil,
            frontmostName: isFrontAffinity ? (front?.localizedName ?? "Affinity") : nil,
            runningAffinityCount: runningCount
        )

        if newState != state {
            state = newState
            if notify { onStateChanged?(newState) }
        }
    }

    private func matchesTarget(_ bundleId: String) -> Bool {
        guard !bundleId.isEmpty else { return false }
        if targetBundleIds.contains(bundleId) { return true }
        return bundleId.hasPrefix("com.canva.affinity") || bundleId.hasPrefix("com.seriflabs.affinity")
    }

    private func startObserving() {
        let nc = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        for name in names {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshState(notify: true)
            }
            observers.append(obs)
        }

        let wakeObs = nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshState(notify: false)
            self?.onSystemWake?()
        }
        observers.append(wakeObs)
    }
}
