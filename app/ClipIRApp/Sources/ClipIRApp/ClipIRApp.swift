import SwiftUI
import Sparkle

@main
struct ClipIRApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(delegate.sharedAppState)
                .environmentObject(delegate)
                .onAppear {
                    if !delegate.hasTriggeredOnboarding
                        && (!delegate.sharedAppState.accessibilityGranted
                            || !delegate.sharedAppState.screenRecordingGranted)
                    {
                        delegate.hasTriggeredOnboarding = true
                        delegate.showOnboarding()
                    }
                }
        } label: {
            Image(systemName: delegate.sharedAppState.menuBarIcon)
        }
        .menuBarExtraStyle(.window)

        // The full ClipIR window — a sidebar shell hosting every destination.
        Window("ClipIR", id: "clipir-main") {
            MainWindowView()
                .environmentObject(delegate.sharedAppState)
        }
        .defaultSize(width: 1000, height: 700)
        .windowResizability(.contentMinSize)

        // These Window scenes are opened via openWindow(id:) from MenuBarView
        Window("Workflows", id: "workflows") {
            WorkflowInboxView()
        }
        .defaultSize(width: 900, height: 620)
        .windowResizability(.contentMinSize)

        Window("Daily Digest", id: "daily-digest") {
            DailyDigestView()
        }
        .defaultSize(width: 640, height: 680)
        .windowResizability(.contentMinSize)

        Window("Review Queue", id: "micro-review") {
            MicroReviewView().environmentObject(delegate.sharedAppState)
        }
        .defaultSize(width: 640, height: 680)
        .windowResizability(.contentMinSize)

        Window("FAQ", id: "faq") {
            FAQView()
        }
        .defaultSize(width: 560, height: 700)
        .windowResizability(.contentMinSize)
    }
}

/// App delegate — handles first-launch onboarding window directly via NSWindow.
///
/// Owns the single shared `AppState` so both onboarding (opened from
/// applicationDidFinishLaunching) and the menu bar use the same instance.
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    @Published var pendingOnboarding = false
    var hasTriggeredOnboarding = false
    private var onboardingWindow: NSWindow?

    /// Single shared AppState used by onboarding, menu bar, and all windows.
    @MainActor let sharedAppState = AppState()

    /// Sparkle auto-updater — starts on launch per SUEnableAutomaticChecks in Info.plist.
    /// Only start it when launched as a real .app bundle: unbundled dev runs
    /// (swift run / Xcode) have no CFBundleIdentifier, and Sparkle fatal-errors
    /// ("cannot target a bundle without a valid bundle identifier") if started there.
    let updaterController = SPUStandardUpdaterController(
        startingUpdater: Bundle.main.bundleIdentifier != nil,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    /// Screenshot capture server — serves pixels to the daemon via Unix socket.
    private let captureServer = ScreenCaptureServer()
    /// Observation server — serves AX/window/display metadata to the daemon.
    private let observationServer = ObservationServer()
    private var runtimeBridgesStarted = false

    private var onboardingNeeded: Bool {
        !UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        BrandFont.registerBundledFonts()
        applyAppIcon()

        // Always start capture + observation servers so the daemon can
        // request screenshots at any point — during onboarding or after.
        startRuntimeBridges()

        if onboardingNeeded {
            hasTriggeredOnboarding = true

            // Show in dock during onboarding
            NSApp.setActivationPolicy(.regular)

            // Clean up stale helper state on a background thread
            // so it doesn't block the onboarding window.
            DispatchQueue.global(qos: .utility).async {
                ServiceController.stopAll()
                ServiceController.prepareForAppOwnedPermissionRequest()
                ServiceController.removeNativeMessagingHostManifest()
            }

            // Show onboarding immediately
            DispatchQueue.main.async { [weak self] in
                self?.showOnboarding()
            }
        } else {
            // Keep the bundle a normal app principal for TCC purposes, but
            // present it as a menu bar app once onboarding is already done.
            ServiceController.installNativeMessagingHostManifest()
            hideFromDock()

            // Onboarding done — start services if user hasn't paused.
            // Off the main thread: startAll launches the daemon + runs `ps`/sleep
            // and would otherwise freeze the menu bar on launch.
            let userPaused = UserDefaults.standard.bool(forKey: "observingPaused")
            if !userPaused {
                DispatchQueue.global(qos: .userInitiated).async {
                    ServiceController.startAll()
                }
            }
        }
    }

    @MainActor
    func showOnboarding() {
        // Don't create duplicates
        if onboardingWindow != nil { return }

        let onboardingView = OnboardingView(onComplete: { [weak self] in
            UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
            // Default to paused — user chooses "Observe Me" or "Record" explicitly
            UserDefaults.standard.set(true, forKey: "observingPaused")
            self?.sharedAppState.userStopped = true
            self?.onboardingWindow?.close()
            self?.onboardingWindow = nil
            self?.hideFromDock()
            // Install NM manifest on background (no services started yet)
            DispatchQueue.global(qos: .utility).async {
                ServiceController.installNativeMessagingHostManifest()
            }
        })
        .environmentObject(sharedAppState)
        .frame(width: 660, height: 820)

        let hostingController = NSHostingController(rootView: onboardingView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "ClipIR Setup"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 660, height: 820))
        window.minSize = NSSize(width: 620, height: 720)
        window.center()
        window.isReleasedWhenClosed = false

        self.onboardingWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func hideFromDock() {
        NSApp.setActivationPolicy(.accessory)
    }

    /// The ClipIR Dock/app icon (cached). Square .icns preferred, logo PNG fallback.
    private lazy var brandIcon: NSImage? = {
        let urls = [
            Bundle.clipirResources.url(forResource: "AppIcon", withExtension: "icns"),
            Bundle.clipirResources.url(forResource: "mascot", withExtension: "png"),
        ].compactMap { $0 }
        for url in urls {
            if let img = NSImage(contentsOf: url) { return img }
        }
        return Bundle.clipirResources.image(forResource: "mascot")
    }()

    /// Set the Dock icon and force the tile to redraw. macOS shows the generic
    /// executable icon for unbundled runs and after the activation policy flips
    /// to .regular, so we set it at launch and re-apply whenever we activate.
    func applyAppIcon() {
        guard let icon = brandIcon else { return }
        NSApp.applicationIconImage = icon
        NSApp.dockTile.display()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        applyAppIcon()
    }

    /// Trigger a Sparkle update check (from Settings → General).
    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopRuntimeBridges()
    }

    private func startRuntimeBridges() {
        guard !runtimeBridgesStarted else { return }
        captureServer.start()
        observationServer.start()
        runtimeBridgesStarted = true
    }

    private func stopRuntimeBridges() {
        ServiceController.stopAll()
        captureServer.stop()
        observationServer.stop()
        runtimeBridgesStarted = false
    }
}
