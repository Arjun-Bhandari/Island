import SwiftUI
import AppKit
import DynamicNotchKit

@main
struct IslandApp {
    static func main() {
        ResourceBundleFixup.ensureKeyboardShortcutsBundleIsDiscoverable()

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // no dock icon, menu-bar-style agent
        app.run()
    }
}

/// SwiftPM's generated `Bundle.module` accessor for the KeyboardShortcuts
/// dependency only ever checks two paths: `Bundle.main.bundleURL` (the
/// `.app`'s own root, sibling to `Contents`) and a path hardcoded at compile
/// time to wherever `.build` happened to sit on the machine that built the
/// release (a GitHub Actions runner's ephemeral directory — never present on
/// a real machine). Neither candidate can ever exist in a signed, notarized
/// build: `codesign` unconditionally refuses anything outside `Contents/` at
/// an app's top level (verified directly — plain, `--deep`, and even a
/// symlink are all rejected with "unsealed contents present in the bundle
/// root"), so we can't ship the bundle where the accessor looks for it.
/// Any code that touches `KeyboardShortcuts` (a `Recorder`, `.onKeyUp`, …)
/// crashes instantly with a fatalError otherwise — this hit onboarding's
/// Settings-aware step and the Add Script form's shortcut recorder.
/// Self-healing fix: copy the resource bundle — which we DO ship, signed,
/// inside `Contents/Resources` — to the app root on first launch, before
/// anything can touch the dependency. This is a plain filesystem write by
/// the already-launched, Gatekeeper-approved process; it isn't re-validated
/// against the code signature the way the signing step itself is.
enum ResourceBundleFixup {
    static let keyboardShortcutsBundleName = "KeyboardShortcuts_KeyboardShortcuts.bundle"

    static func ensureKeyboardShortcutsBundleIsDiscoverable() {
        guard let bundleURL = Bundle.main.bundleURL as URL?,
              let resourceURL = Bundle.main.resourceURL else { return }
        copyBundleIfNeeded(name: keyboardShortcutsBundleName, appRoot: bundleURL, resourcesDir: resourceURL)
    }

    /// Pure enough to unit test without a real .app bundle: given where the
    /// signed resource lives and where the broken accessor looks for it,
    /// copy one to the other exactly once.
    static func copyBundleIfNeeded(name: String, appRoot: URL, resourcesDir: URL, fileManager: FileManager = .default) {
        let destination = appRoot.appendingPathComponent(name)
        guard !fileManager.fileExists(atPath: destination.path) else { return }

        let source = resourcesDir.appendingPathComponent(name)
        guard fileManager.fileExists(atPath: source.path) else { return }

        try? fileManager.copyItem(at: source, to: destination)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NotchController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = NotchController()
        controller.show()
        self.controller = controller

        let onboarding = OnboardingWindowController.shared
        onboarding.openNotch = { [weak controller] tab in controller?.open(on: tab) }
        if OnboardingWindowController.shouldShowOnLaunch {
            onboarding.show()
        }
    }
}
