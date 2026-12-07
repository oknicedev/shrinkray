import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static weak var shared: AppDelegate?

    private let dropController = DropController()
    private let statusItem = StatusItemController()
    private var hud: HUDController?
    private var settings: SettingsWindowController?
    private var onboardingWindow: NSWindow?
    private var defaultsObserver: Any?

    var isDemo = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        if !isDemo, terminateIfDuplicate() { return }

        if !isDemo, LoginItem.isEnabled { LoginItem.setEnabled(true) }   // executable was ShrinkRay before the rename
        DropReceiver.cleanIncoming()
        hud = HUDController()
        dropController.start()
        syncStatusItem()
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                                  object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncStatusItem() }
        }

        if !isDemo { Updater.shared.start() }
        if isDemo {
            runDemo()
            return
        }
        if !Prefs.defaults.bool(forKey: Prefs.Key.onboarded) {
            showOnboarding()
        } else if !Prefs.defaults.bool(forKey: Prefs.Key.autoInstallDone) {
            Prefs.defaults.set(true, forKey: Prefs.Key.autoInstallDone)
            Task { await ToolManager.shared.installAutomatic() }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        JobCenter.shared.submit(urls)
    }

    /// Opening the app again (Finder, Spotlight) while it runs: show Settings. This is
    /// also the way back if the menu bar icon was turned off.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    private func terminateIfDuplicate() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard let other = others.first else { return false }
        other.activate()
        NSApp.terminate(nil)
        return true
    }

    private func syncStatusItem() {
        Prefs.showMenuBarIcon ? statusItem.install() : statusItem.remove()
    }

    // MARK: Windows

    func openSettings(tab: SettingsTab? = nil) {
        ToolManager.shared.refresh()
        Updater.shared.checkIfStale()
        if settings == nil { settings = SettingsWindowController() }
        if let tab { settings?.select(tab) }
        present(settings!.window!)
    }

    func showOnboarding() {
        onboardingWindow?.close()
        let view = OnboardingView { [weak self] login in self?.finishOnboarding(startAtLogin: login) }
        onboardingWindow = makeWindow(title: "Welcome to ShrinkTank", root: view, size: CGSize(width: 600, height: 540))
        present(onboardingWindow!)
    }

    private func finishOnboarding(startAtLogin: Bool) {
        Prefs.defaults.set(true, forKey: Prefs.Key.onboarded)
        Prefs.defaults.set(true, forKey: Prefs.Key.autoInstallDone)
        LoginItem.setEnabled(startAtLogin)
        onboardingWindow?.close()
        onboardingWindow = nil
        // Show where the magic happens.
        dropController.demonstrate([])
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in self?.dropController.disarm(animated: true) }
    }

    private func makeWindow<V: View>(title: String, root: V, size: CGSize) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: root)
        w.center()
        w.delegate = self
        return w
    }

    private func present(_ w: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    // MARK: Demo

    /// `--demo [card|multi|hud]`: preview surfaces without dragging anything.
    private func runDemo() {
        let args = CommandLine.arguments
        let fake = ["/tmp/Screen Recording.mov", "/tmp/hero.png", "/tmp/deck.pptx", "/tmp/photo.jpg"].map(URL.init(fileURLWithPath:))
        if args.contains("multi") {
            dropController.demonstrate(fake)
        } else if args.contains("settings") {
            openSettings(tab: args.contains("tools") ? .tools : args.contains("advanced") ? .advanced : .basics)
        } else if args.contains("onboarding") {
            showOnboarding()
        } else if args.contains("popover") {
            statusItem.install()
        } else {
            dropController.demonstrate([fake[0]])
        }
    }
}
