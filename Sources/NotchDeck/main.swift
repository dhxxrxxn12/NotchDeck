import AppKit

// Pure AppKit bootstrap: accessory (menu-bar-only) app with no main window.
// AppDelegate sets the accessory activation policy, installs the status
// item, and shows the notch panel on launch.
MainActor.assumeIsolated {
    let appDelegate = AppDelegate()
    NSApplication.shared.delegate = appDelegate
    NSApplication.shared.run()
}
