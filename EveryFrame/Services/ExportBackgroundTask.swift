import BackgroundTasks
import os
import Synchronization
import UIKit

/// Keeps an export going when the user leaves the app.
///
/// On iOS 26 and later it's a continued processing task: iOS keeps the export running in
/// the background and shows its progress in the system's own indicator, for as long as it
/// takes. Earlier, and if iOS turns the task down, it's the usual short burst of extra
/// time (`BackgroundWork`), after which the export pauses until the app is opened again.
/// Either way, if the export is stopped, the clips already rendered are cached, so the
/// next one carries on from there.
@MainActor
final class ExportBackgroundTask {
    private static let log = Logger(subsystem: "everyframe", category: "export")
    private var endExtraTime: (() -> Void)?
    /// The continued processing task, once iOS has started it.
    private var task: BGTask?
    private var fraction = 0.0
    private var hasGPU = false
    private let onExpire: @MainActor () -> Void
    private var observers: [NSObjectProtocol] = []

    /// `onExpire` runs if iOS ends the task early; the export should stop, keeping what
    /// it has rendered.
    init(title: String, subtitle: String, onExpire: @escaping @MainActor () -> Void) {
        self.onExpire = onExpire
        endExtraTime = BackgroundWork.begin("Export")
        if #available(iOS 26, *) { submit(title: title, subtitle: subtitle) }
        // Without the GPU in the background, frames are drawn on the CPU while away.
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                ExportService.rendersOnCPU.withLock { $0 = !self.hasGPU }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            ExportService.rendersOnCPU.withLock { $0 = false }
        })
    }

    /// 0...1, shown in the system's progress indicator.
    func update(_ fraction: Double) {
        self.fraction = fraction
        updateProgress()
    }

    func end(success: Bool) {
        task?.setTaskCompleted(success: success)
        task = nil
        endExtraTime?()
        endExtraTime = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        ExportService.rendersOnCPU.withLock { $0 = false }
    }

    // MARK: - Private

    @available(iOS 26, *)
    private func submit(title: String, subtitle: String) {
        // A new identifier each time: one can only be registered once per launch. The
        // Info.plist permits `<bundle id>.export.*`.
        let identifier = "\(Bundle.main.bundleIdentifier ?? "everyframe").export.\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.attach(task)
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        // Start now or not at all: the export is already running in the foreground.
        request.strategy = .fail
        if BGTaskScheduler.supportedResources.contains(.gpu) {
            request.requiredResources = .gpu
            if (try? BGTaskScheduler.shared.submit(request)) != nil {
                hasGPU = true
                Self.log.info("Background export submitted, with the GPU")
                return
            }
            // The GPU needs an entitlement this app may not have; ask without it.
            request.requiredResources = []
        }
        do {
            try BGTaskScheduler.shared.submit(request)
            Self.log.info("Background export submitted, drawing on the CPU while away")
        } catch {
            // The short burst of extra time still applies.
            Self.log.error("Background export turned down: \(error.localizedDescription, privacy: .public)")
        }
    }

    @available(iOS 26, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        guard endExtraTime != nil else {
            // The export finished before iOS started the task.
            task.setTaskCompleted(success: true)
            return
        }
        self.task = task
        Self.log.info("Background export started")
        task.progress.totalUnitCount = 1000
        task.expirationHandler = { [weak self] in
            Self.log.info("Background export ended early by iOS")
            Task { @MainActor in self?.onExpire() }
        }
        updateProgress()
    }

    private func updateProgress() {
        guard #available(iOS 26, *), let task = task as? BGContinuedProcessingTask else { return }
        task.progress.completedUnitCount = Int64((fraction * 1000).rounded())
    }
}
