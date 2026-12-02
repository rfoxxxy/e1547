import SwiftUI
import UIKit

/// Start the legacy drawer collapsed and give short lists enough scroll range
/// to keep it collapsed. Otherwise UIKit bounces back and reveals search again.
struct LegacySearchDrawer: UIViewControllerRepresentable {
    @Binding var initialized: Bool
    func makeUIViewController(context: Context) -> Controller { Controller(initialized: $initialized) }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.initialized = $initialized
        controller.configureIfReady()
    }
    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.finishInitialAppearance()
    }
    final class Controller: UIViewController {
        var initialized: Binding<Bool>
        private var applied = false
        private var hasAppearanceGeometry = false
        private var initialAppearanceFinished = false
        private weak var scroller: UIScrollView?
        private weak var searchController: UISearchController?
        private weak var initialSearchBar: UISearchBar?
        private var initialSearchHidden = false
        private var contentObservation: NSKeyValueObservation?
        private var boundsObservation: NSKeyValueObservation?
        private var collapsedOffset: CGFloat = 0
        private var baseBottom: CGFloat = 0
        private var extraBottom: CGFloat = 0
        init(initialized: Binding<Bool>) { self.initialized = initialized; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { nil }
        override func loadView() {
            let probe = WindowProbe()
            probe.isUserInteractionEnabled = false
            probe.changed = { [weak self] in self?.configureIfReady() }
            view = probe
        }
        override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); configureIfReady() }
        override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); configureIfReady() }
        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            hasAppearanceGeometry = true
            configureIfReady()
        }
        override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); configureIfReady() }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            configureIfReady()
            finishInitialAppearance()
        }
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            finishInitialAppearance()
        }
        func configureIfReady() {
            var appearanceOwner = parent
            while let controller = appearanceOwner {
                if let search = controller.navigationItem.searchController {
                    // UIKit snapshots the incoming search bar before laying out
                    // the destination's scroll view. Its provisional expanded
                    // field must not be visible during the first push.
                    if !initialAppearanceFinished, !initialized.wrappedValue,
                       initialSearchBar == nil, !search.isActive {
                        initialSearchBar = search.searchBar
                        initialSearchHidden = search.searchBar.searchTextField.isHidden
                        search.searchBar.searchTextField.isHidden = true
                    }
                    break
                }
                appearanceOwner = controller.parent
            }
            // A window alone is not enough during a push: the scroll view still
            // has zero adjusted insets until UIKit delivers appearance geometry.
            guard hasAppearanceGeometry, viewIfLoaded?.window != nil else { return }
            if scroller != nil { updateAllowance(); return }
            var owner = parent
            while let controller = owner {
                if let search = controller.navigationItem.searchController, !search.isActive,
                   let list = list(in: controller.view), list.bounds.height > 0 {
                    scroller = list; searchController = search
                    baseBottom = list.contentInset.bottom
                    collapsedOffset = search.searchBar.bounds.height - list.adjustedContentInset.top
                    contentObservation = list.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                        Task { @MainActor [weak self] in self?.updateAllowance() }
                    }
                    boundsObservation = list.observe(\.bounds, options: [.old, .new]) { [weak self] _, change in
                        guard change.oldValue?.size != change.newValue?.size else { return }
                        Task { @MainActor [weak self] in self?.resized() }
                    }
                    updateAllowance()
                    if !applied, !initialized.wrappedValue, !list.isDragging, !list.isDecelerating {
                        applied = true
                        if list.contentOffset.y < collapsedOffset {
                            list.setContentOffset(CGPoint(x: list.contentOffset.x, y: collapsedOffset), animated: false)
                        }
                        DispatchQueue.main.async { [weak self] in self?.initialized.wrappedValue = true }
                    }
                    return
                }
                owner = controller.parent
            }
        }
        func finishInitialAppearance() {
            initialAppearanceFinished = true
            initialSearchBar?.searchTextField.isHidden = initialSearchHidden
            initialSearchBar = nil
        }
        private func resized() {
            guard let list = scroller, let search = searchController else { return }
            collapsedOffset = search.searchBar.bounds.height - list.adjustedContentInset.top
            updateAllowance()
        }
        private func updateAllowance() {
            guard let list = scroller else { return }
            if abs(list.contentInset.bottom - baseBottom - extraBottom) > 0.5 {
                baseBottom = list.contentInset.bottom
            }
            let systemBottom = list.adjustedContentInset.bottom - list.contentInset.bottom
            let required = max(baseBottom, list.bounds.height + collapsedOffset - list.contentSize.height - systemBottom)
            extraBottom = required - baseBottom
            guard abs(list.contentInset.bottom - required) > 0.5 else { return }
            var insets = list.contentInset; insets.bottom = required
            list.contentInset = insets
        }
        private final class WindowProbe: UIView {
            var changed: (() -> Void)?
            override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { changed?() } }
            override func layoutSubviews() { super.layoutSubviews(); changed?() }
        }
        private func list(in root: UIView) -> UIScrollView? {
            // The destination is transparent while UIKit prepares its push.
            // Its own scroll view still needs configuring before it is drawn.
            guard !root.isHidden else { return nil }
            if let table = root as? UITableView { return table }
            if let collection = root as? UICollectionView { return collection }
            for child in root.subviews { if let result = list(in: child) { return result } }
            return nil
        }
    }
}
