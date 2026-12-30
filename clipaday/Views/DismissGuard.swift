import SwiftUI
import UIKit

extension View {
    /// While `isActive`, swiping this sheet down doesn't close it: it calls `onAttempt`
    /// instead, so the page can ask in a centred alert, as its own Close button does.
    /// Apply it inside the sheet's content.
    func confirmsDismissal(when isActive: Bool, onAttempt: @escaping () -> Void) -> some View {
        interactiveDismissDisabled(isActive)
            .background(DismissGuard(onAttempt: onAttempt).frame(width: 0, height: 0))
    }
}

/// Hears a blocked swipe-down, which SwiftUI doesn't report. It stands in as the sheet's
/// presentation delegate and passes everything on to SwiftUI's own, so the sheet still
/// opens, closes and stays in step with its binding as before.
private struct DismissGuard: UIViewControllerRepresentable {
    let onAttempt: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onAttempt = onAttempt
        controller.install()
    }

    final class Controller: UIViewController, UIAdaptivePresentationControllerDelegate {
        var onAttempt: () -> Void = {}
        private weak var original: UIAdaptivePresentationControllerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        /// Wraps the delegate of the sheet this sits in. Run again on updates, in case
        /// SwiftUI set its own delegate afresh.
        func install() {
            var root: UIViewController = self
            while let parent = root.parent { root = parent }
            guard let presentation = root.presentationController, presentation.delegate !== self else { return }
            original = presentation.delegate
            presentation.delegate = self
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            original?.presentationControllerDidAttemptToDismiss?(presentationController)
            onAttempt()
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            original?.presentationControllerShouldDismiss?(presentationController) ?? true
        }

        func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
            original?.presentationControllerWillDismiss?(presentationController)
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            original?.presentationControllerDidDismiss?(presentationController)
        }

        func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
            original?.adaptivePresentationStyle?(for: controller, traitCollection: traitCollection) ?? .none
        }

        func presentationController(_ controller: UIPresentationController, viewControllerForAdaptivePresentationStyle style: UIModalPresentationStyle) -> UIViewController? {
            original?.presentationController?(controller, viewControllerForAdaptivePresentationStyle: style)
        }

        func presentationController(_ presentationController: UIPresentationController, willPresentWithAdaptiveStyle style: UIModalPresentationStyle, transitionCoordinator: (any UIViewControllerTransitionCoordinator)?) {
            original?.presentationController?(presentationController, willPresentWithAdaptiveStyle: style, transitionCoordinator: transitionCoordinator)
        }
    }
}
