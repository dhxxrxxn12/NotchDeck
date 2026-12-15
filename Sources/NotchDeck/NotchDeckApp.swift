import Foundation

// Entry point lives in main.swift (pure AppKit bootstrap). This file is
// intentionally without an @main SwiftUI App: a SwiftUI Settings scene
// auto-creates a window at launch, which a menu-bar-only app must avoid.
// AppDelegate owns the single on-demand settings window instead.
