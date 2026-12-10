import AgentIslandKit
import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options = LaunchOptions.parse()
    private(set) var model: AppModel?
    private var island: IslandController?
    private var statusItem: StatusItemController?
    private let windows = WindowManager()
    private let hotKey = HotKeyService()
    private let notifications = NotificationService()
    private let mainState = MainWindowState()
    private var testRunner: TestModeRunner?
    /// The demo session, while it runs. It has its own model, island and menu bar icon.
    private var demo: (runner: TestModeRunner, model: AppModel)?
    /// The model the island and windows show: the demo's while it runs.
    private var activeModel: AppModel? { demo?.model ?? model }

    func applicationDidFinishLaunching(_ notification: Notification) {
        switch options.mode {
        case .unitTestHost:
            // Hosting unit tests: no windows, no monitoring.
            return
        case .screenshots(let folder):
            NSApp.setActivationPolicy(.accessory)
            Task { @MainActor in
                let files = await ScreenshotRenderer.renderAll(to: folder)
                for file in files { print("SCREENSHOT: \(file.path)") }
                exit(files.isEmpty ? 1 : 0)
            }
        case .captures(let folder):
            NSApp.setActivationPolicy(.accessory)
            Task { @MainActor in
                let files = await ScreenshotRenderer.renderCaptures(to: folder)
                for file in files { print("CAPTURE: \(file.path)") }
                exit(files.isEmpty ? 1 : 0)
            }
        case .testMode:
            startTestMode()
        case .normal:
            startNormally()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openMainWindow() }
        return true
    }

    // MARK: - Startup

    private func startNormally() {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = MainMenu.build(target: self)
        let settings = AppSettings()
        notifications.activate()
        // App Store version: re-open the folders the person allowed before reading them.
        let folderAccess = FolderAccess()
        folderAccess.restore()
        let model = AppModel(settings: settings, configuration: AppModel.Configuration(paths: .standard), notifier: notifications, folderAccess: folderAccess)
        self.model = model
        notifications.onOpenSession = { [weak self] id in self?.openSession(id) }
        notifications.onMute = { [weak self] in self?.model?.muteForOneHour() }
        model.onAccessibilityGuideNeeded = { [weak self] in self?.showAccessibilityGuide() }
        windows.onClose = { [weak self] kind in
            if kind == .demo { self?.endDemo() }
        }
        setUpInterface(model: model)
        model.start()

        if settings.hotKeyEnabled { hotKey.register() }
        if !settings.hasCompletedOnboarding {
            showOnboarding()
        }
    }

    private func startTestMode() {
        let runner = TestModeRunner(reportURL: options.reportURL)
        testRunner = runner
        let model = AppModel(settings: TestModeRunner.testSettings(), configuration: runner.configuration(), notifier: runner.recorder)
        self.model = model
        // An automated run (--exit-when-done) never takes focus from the app
        // you are using; it only puts its progress window on screen.
        NSApp.setActivationPolicy(options.exitWhenDone ? .accessory : .regular)
        NSApp.mainMenu = MainMenu.build(target: self)
        setUpInterface(model: model)
        island?.expandPinned()
        windows.keepsDockIcon = true
        windows.activatesApp = !options.exitWhenDone
        windows.show(.testMode, title: "Agent Island Pro — Test Mode", size: CGSize(width: 460, height: 420), resizable: false) {
            TestModeView(runner: runner)
        }
        model.start()
        Task { @MainActor in
            await runner.run(model: model, exitWhenDone: options.exitWhenDone)
        }
    }

    private func setUpInterface(model: AppModel) {
        let island = IslandController(model: model)
        island.onOpenMainWindow = { [weak self] in self?.openMainWindow() }
        island.onOpenSettings = { [weak self] in self?.openSettings() }
        self.island = island
        if model.settings.showIsland { island.show() }

        let statusItem = StatusItemController(model: model)
        statusItem.onOpenMainWindow = { [weak self] in self?.openMainWindow() }
        statusItem.onOpenSettings = { [weak self] in self?.openSettings() }
        statusItem.onToggleIsland = { [weak self] in self?.island?.toggleVisibility() }
        statusItem.isIslandVisible = { [weak self] in self?.island?.isVisible ?? false }
        statusItem.onRunDemo = { [weak self] in self?.runDemo() }
        self.statusItem = statusItem

        hotKey.onPress = { [weak self] in self?.island?.toggleVisibility() }
    }

    private func tearDownInterface() {
        island?.tearDown()
        island = nil
        statusItem?.tearDown()
        statusItem = nil
    }

    // MARK: - Demo session

    /// Plays a made-up agent session in a temporary folder so anyone can see
    /// the island work without an agent installed. Real sessions keep being
    /// read in the background and come back when the demo ends.
    @objc func runDemo() {
        guard options.mode == .normal, model != nil else { return }
        if let demo {
            showDemoWindow(demo.runner)
            return
        }
        windows.close(.main)
        let runner = TestModeRunner(reportURL: nil, isDemo: true)
        let demoModel = AppModel(
            settings: TestModeRunner.testSettings(),
            configuration: runner.configuration(),
            notifier: ForwardingNotificationSink(recorder: runner.recorder, forward: notifications)
        )
        demo = (runner, demoModel)
        tearDownInterface()
        setUpInterface(model: demoModel)
        island?.show()
        island?.expandPinned()
        showDemoWindow(runner)
        demoModel.start()
        Task { @MainActor in
            await runner.run(model: demoModel, exitWhenDone: false)
        }
    }

    private func showDemoWindow(_ runner: TestModeRunner) {
        windows.show(.demo, title: "Agent Island Demo", size: TestModeView.size(isDemo: true), resizable: false) {
            TestModeView(runner: runner, onDone: { [weak self] in self?.endDemo() })
        }
    }

    /// Ends the demo and brings back the island for real sessions.
    func endDemo() {
        guard let demo else { return }
        self.demo = nil
        demo.runner.cancel()
        demo.model.stop()
        demo.runner.removeFiles()
        windows.close(.demo)
        windows.close(.main)
        tearDownInterface()
        if let model { setUpInterface(model: model) }
    }

    // MARK: - Windows

    @objc func openMainWindow() {
        guard let model = activeModel else { return }
        let state = mainState
        windows.show(.main, title: "Agent Island Pro", size: CGSize(width: 1180, height: 740)) {
            MainView(model: model, state: state)
        }
    }

    @objc func openSettings() {
        guard let model else { return }
        windows.show(.settings, title: "Agent Island Pro Settings", size: CGSize(width: 720, height: 520), resizable: false) {
            SettingsView(model: model, actions: settingsActions())
        }
    }

    @objc func showOnboarding() {
        guard let model else { return }
        windows.show(.onboarding, title: "Welcome to Agent Island", size: CGSize(width: 600, height: 480), resizable: false) {
            OnboardingView(
                model: model,
                requestNotifications: { [weak self] completion in self?.notifications.requestAuthorization(completion: completion) },
                onFinish: { [weak self] in
                    self?.model?.settings.hasCompletedOnboarding = true
                    self?.windows.close(.onboarding)
                    self?.island?.expand()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self?.island?.collapse() }
                },
                onRunDemo: { [weak self] in self?.runDemo() }
            )
        }
    }

    private func showAccessibilityGuide() {
        windows.show(.accessibility, title: "Jump to Sessions", size: CGSize(width: 520, height: 360), resizable: false) {
            AccessibilityGuideView { [weak self] in self?.windows.close(.accessibility) }
        }
    }

    @objc func toggleIsland() {
        island?.toggleVisibility()
    }

    @objc func muteForOneHour() {
        model?.muteForOneHour()
    }

    private func openSession(_ id: String) {
        guard let model = activeModel, let session = model.session(id: id) else {
            openMainWindow()
            return
        }
        if session.status.isActive {
            model.jump(to: session)
        } else {
            mainState.show(sessionID: id)
            openMainWindow()
        }
    }

    private func settingsActions() -> SettingsActions {
        SettingsActions(
            setIslandVisible: { [weak self] visible in
                guard let self, let model = self.model else { return }
                model.settings.showIsland = visible
                if visible { self.island?.show() } else { self.island?.hide() }
            },
            setHotKeyEnabled: { [weak self] enabled in
                guard let self, let model = self.model else { return }
                model.settings.hotKeyEnabled = enabled
                if enabled { self.hotKey.register() } else { self.hotKey.unregister() }
            },
            requestNotifications: { [weak self] completion in self?.notifications.requestAuthorization(completion: completion) },
            notificationStatus: { [weak self] completion in self?.notifications.authorizationStatus(completion: completion) },
            showOnboarding: { [weak self] in self?.showOnboarding() },
            runDemo: { [weak self] in self?.runDemo() }
        )
    }
}
