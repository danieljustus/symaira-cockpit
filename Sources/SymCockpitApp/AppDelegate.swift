@preconcurrency import AppKit
import SwiftUI
import SymCockpitCore
import SymCockpitUI

/// Application delegate for Symaira Cockpit.
///
/// The app is menu-bar-first: it launches as an `LSUIElement` accessory with a
/// status item and no Dock presence, exactly like the standalone Tune app. The
/// difference is the cockpit window behind it — opened from the status item's
/// context menu (or Cmd+0) — with direct access to the tuning controls.
///
/// The status item itself *is* Tune's ``StatusBarController``: same metrics
/// pipeline, same popover, same preferences. The cockpit embeds it rather than
/// running a second one, so the menu-bar readout and the window can
/// never drift apart.
@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController?
    /// The one agent session of the app: `symcockpit agent --stdio` from this
    /// bundle, started at launch and ended (stdin closed) at quit.
    private let session = AgentSession.bundled()
    private var windowController: CockpitWindowController?
    #if DEBUG
    private var designPreviewWindow: NSWindow?
    private var hudDemo: HUDDemoController?
    #endif

    /// `NSApplicationMain` only wires the delegate up from a nib, and this app
    /// has none — set it explicitly before running (same reason as SymCockpitMenuBarApp).
    ///
    /// `--version` prints the bundle's cockpit version and exits before AppKit
    /// starts. The GUI binary has no dispatcher CLI; release tooling uses this
    /// to check that an assembled bundle reports the tagged version without
    /// launching the event loop.
    static func main() {
        let arguments = ProcessInfo.processInfo.arguments.dropFirst()
        if arguments.contains("--version") {
            print("Symaira Cockpit \(CockpitAppVersion.current)")
            return
        }

        // The GPU process list elevates a root-owned `symcockpit`; refuse one that
        // is not this release (#409). The tuning package cannot know the version.
        PrivilegedElevation.setExpectedVersion(CockpitAppVersion.current)

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--hud-demo") {
            let arguments = ProcessInfo.processInfo.arguments
            let appearance: CockpitAppearance = arguments.contains("--dark") ? .dark
                : (arguments.contains("--light") ? .light : .system)
            let demo = HUDDemoController(appearance: appearance)
            hudDemo = demo
            demo.show()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--design-preview") {
            showDesignPreview()
            return
        }
        #endif
        installMainMenu()

        let statusBar = StatusBarController(session: session, updateVersionProvider: { CockpitAppVersion.current })
        statusBar.openCockpitTitle = L("Open Cockpit…")
        statusBar.panelTitle = "SYMAIRA COCKPIT"
        statusBar.statusItemAccessibilityLabel = "Symaira Cockpit"
        statusBar.fallbackIconTitle = "SC"
        statusBar.preferencesWindowTitle = L("Symaira Cockpit Preferences")
        // The notch HUD is a cockpit surface: offered here, and picked in the
        // window's menu-bar card, where the menu bar stays the default
        // (issues #224, #251). The standalone Tune app leaves this alone and is
        // unaffected.
        statusBar.isNotchHUDOffered = true
        // Same shape for the brightness keys: offered here, answered by macOS
        // until the user says otherwise in the display card (issue #250). This
        // bundle is the one with a stable signature, which is what the
        // Accessibility grant the takeover needs is keyed to.
        statusBar.isBrightnessKeyHandlingOffered = true
        self.statusBarController = statusBar

        let window = CockpitWindowController(
            statusBar: statusBar,
            openPreferences: { [weak statusBar] in statusBar?.openPreferences() }
        )
        self.windowController = window

        statusBar.onOpenCockpit = { [weak window] in window?.show() }
        Task { await session.start() }

        // A menu-bar-only app that shows nothing on first launch reads as a
        // failed launch. Open the cockpit once, then stay out of the way.
        let defaults = UserDefaults.standard
        let forced = ProcessInfo.processInfo.environment["SYMCOCKPIT_SHOW_WINDOW"] == "1"
        if forced || !defaults.bool(forKey: Self.hasLaunchedKey) {
            defaults.set(true, forKey: Self.hasLaunchedKey)
            window.show()
        }
    }

    /// Set the first time the app finishes launching; gates the one-time
    /// cockpit window. `SYMCOCKPIT_SHOW_WINDOW=1` forces it open regardless,
    /// which is what the launch smoke check uses.
    private static let hasLaunchedKey = "com.symaira.cockpit.hasLaunched"

    #if DEBUG
    /// Passive review of the production components. No controller, credentials,
    /// polling or persisted preferences are constructed on this launch path.
    @MainActor
    private func showDesignPreview() {
        let arguments = ProcessInfo.processInfo.arguments
        let appearance: CockpitAppearance = arguments.contains("--dark") ? .dark
            : (arguments.contains("--light") ? .light : .system)
        let view = CockpitDesignPreview(showsReadings: !arguments.contains("--no-readings"), appearance: appearance)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Symaira Cockpit · Design Preview"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: arguments.contains("--compact") ? 620 : 1080, height: 760))
        window.contentMinSize = NSSize(width: 620, height: 520)
        window.isReleasedWhenClosed = false
        designPreviewWindow = window
        NSApp.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        #if DEBUG
        hudDemo?.stop()
        hudDemo = nil
        #endif
        windowController = nil
        statusBarController = nil
        // Closes the agent's stdin: it ends cleanly (and with it the keep-awake
        // session and the display overrides it holds).
        session.stop()
    }

    /// Reopening from the Dock (while the window made the app a regular app)
    /// should bring the cockpit back rather than do nothing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // AppKit only calls this on the main thread, but the protocol
        // requirement itself is nonisolated, so the isolation has to be
        // asserted rather than inferred.
        MainActor.assumeIsolated { windowController?.show() }
        return true
    }

    @MainActor
    @objc private func openCockpit() {
        windowController?.show()
    }

    @MainActor
    @objc private func navigate(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let destination = CockpitDestination(rawValue: raw) else { return }
        windowController?.show(destination)
    }

    @MainActor
    @objc private func openPreferences() {
        statusBarController?.openPreferences()
    }

    /// A minimal main menu, so the standard editing shortcuts reach the text
    /// fields in Preferences and the cockpit window has a keyboard route.
    ///
    /// An accessory app may own a main menu; `LSUIElement` governs the Dock
    /// icon independently, and the menu only shows while the app is frontmost —
    /// which is precisely when these shortcuts are wanted.
    @MainActor
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        let cockpitItem = NSMenuItem(
            title: "Cockpit",
            action: #selector(openCockpit),
            keyEquivalent: "0"
        )
        cockpitItem.target = self
        appMenu.addItem(cockpitItem)

        let prefsItem = NSMenuItem(
            title: L("Preferences…"),
            action: #selector(openPreferences),
            keyEquivalent: ","
        )
        prefsItem.target = self
        appMenu.addItem(prefsItem)

        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(
            withTitle: L("Quit Symaira Cockpit"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        let navigateItem = NSMenuItem()
        mainMenu.addItem(navigateItem)
        let navigateMenu = NSMenu(title: L("Navigate"))
        navigateItem.submenu = navigateMenu
        // ⌘1 to ⌘9 for the first nine destinations, like the shared shell's Navigate menu.
        for destination in CockpitDestination.allCases {
            let item = NSMenuItem(
                title: destination.title, action: #selector(navigate(_:)),
                keyEquivalent: destination.shortcutDigit.map(String.init) ?? ""
            )
            item.target = self
            item.representedObject = destination.rawValue
            navigateMenu.addItem(item)
        }

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L("Edit"))
        editMenuItem.submenu = editMenu

        // Undo/redo are informal selectors forwarded by NSResponder to the
        // undo manager; neither is exposed to Swift, hence the string form.
        let undoItem = NSMenuItem(title: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(undoItem)
        let redoItem = NSMenuItem(title: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        NSApp.mainMenu = mainMenu
    }
}
