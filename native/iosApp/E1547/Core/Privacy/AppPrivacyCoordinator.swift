import SwiftUI
import UIKit

/// A native scene window covers presented sheets as well as the root content.
/// The inactive cover is a plain opaque UIView, made visible synchronously in
/// UIKit lifecycle callbacks before the system takes an app-switcher snapshot.
@MainActor final class AppPrivacyCoordinator: NSObject {
    let lock: AppLockController
    let defaults: UserDefaults
    private var scenes: [String: ScenePrivacyWindow] = [:]
    private var attemptedCycle: UUID?
    private var backgrounded = false
    init(lock: AppLockController, defaults: UserDefaults, center: NotificationCenter = .default) {
        self.lock = lock; self.defaults = defaults
        super.init()
        lock.visibilityChanged = { [weak self] in self?.updateAll() }
        center.addObserver(self, selector: #selector(activated), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(deactivated), name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(background), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(disconnected), name: UIScene.didDisconnectNotification, object: nil)
    }
    func register(window: UIWindow) {
        guard let scene = window.windowScene else { return }
        let id = scene.session.persistentIdentifier
        if scenes[id] == nil { scenes[id] = ScenePrivacyWindow(scene: scene, original: window, lock: lock, defaults: defaults) }
        updateAll()
    }
    @objc private func activated(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene, let shield = scenes[scene.session.persistentIdentifier] else { return }
        backgrounded = false; shield.active = true
        lock.becameActive(); updateAll()
    }
    @objc private func deactivated(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        scenes[scene.session.persistentIdentifier]?.active = false; updateAll()
    }
    @objc private func background(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        scenes[scene.session.persistentIdentifier]?.active = false
        if UIApplication.shared.applicationState == .background { enterBackground() }
        updateAll()
    }
    @objc private func appBackground(_ notification: Notification) { enterBackground(); updateAll() }
    @objc private func disconnected(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        scenes.removeValue(forKey: scene.session.persistentIdentifier)?.hide()
        // The process can outlive every scene (downloads, background refresh). A scene that
        // connects later must start locked like a cold start, not inherit the relock grace.
        if scenes.isEmpty { lock.allScenesDisconnected() }
    }
    private func enterBackground() {
        guard !backgrounded else { return }
        backgrounded = true; lock.enteredBackground()
    }
    private func updateAll() {
        for scene in scenes.values { scene.update(locked: !lock.isUnlocked, conceal: lock.hideInSwitcher || lock.enabled) }
        guard scenes.values.contains(where: \.active), !lock.isUnlocked, lock.biometricEnabled, lock.biometricAvailable,
              !lock.authenticating, attemptedCycle != lock.lockCycle else { return }
        attemptedCycle = lock.lockCycle
        Task { await lock.unlockWithDevice() }
    }
}

@MainActor private final class ScenePrivacyWindow {
    let window: UIWindow
    let cover = UIView()
    var active: Bool
    private weak var original: UIWindow?
    init(scene: UIWindowScene, original: UIWindow, lock: AppLockController, defaults: UserDefaults) {
        self.original = original; active = scene.activationState == .foregroundActive
        window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let controller = UIHostingController(rootView: AppLockGateView(lock: lock).defaultAppStorage(defaults))
        controller.view.backgroundColor = .systemBackground
        controller.view.accessibilityViewIsModal = true
        window.rootViewController = controller
        cover.backgroundColor = .systemBackground
        cover.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(cover)
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: controller.view.topAnchor), cover.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
            cover.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor), cover.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
        ])
        let icon = UIImageView(image: UIImage(named: "BrandIcon")); icon.translatesAutoresizingMaskIntoConstraints = false
        icon.layer.cornerRadius = 18; icon.layer.cornerCurve = .continuous; icon.clipsToBounds = true
        cover.addSubview(icon)
        NSLayoutConstraint.activate([icon.centerXAnchor.constraint(equalTo: cover.centerXAnchor), icon.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
                                     icon.widthAnchor.constraint(equalToConstant: 80), icon.heightAnchor.constraint(equalToConstant: 80)])
    }
    func update(locked: Bool, conceal: Bool) {
        let visible = active ? locked : conceal
        guard visible else { hide(); return }
        cover.isHidden = active
        window.isHidden = false
        if active, !window.isKeyWindow { window.makeKeyAndVisible() }
        window.rootViewController?.view.layoutIfNeeded()
    }
    func hide() {
        let wasKey = window.isKeyWindow
        window.isHidden = true
        if wasKey { original?.makeKey() }
    }
}

struct PrivacySceneAttachment: UIViewRepresentable {
    let coordinator: AppPrivacyCoordinator
    func makeUIView(context: Context) -> PrivacySceneProbe {
        let view = PrivacySceneProbe(); view.didAttach = { window in coordinator.register(window: window) }; return view
    }
    func updateUIView(_ uiView: PrivacySceneProbe, context: Context) { if let window = uiView.window { coordinator.register(window: window) } }
}
final class PrivacySceneProbe: UIView {
    var didAttach: ((UIWindow) -> Void)?
    override func didMoveToWindow() { super.didMoveToWindow(); if let window { didAttach?(window) } }
}
