import AppKit
import EkoCore
import SwiftUI

/// The Library window (PLAN-LIBRARY.md §3): an AppKit window hosting SwiftUI, so it can be opened from the menu,
/// a URL or code, and comes to the front reliably in this menu-bar app. While it is open Eko is a regular app
/// (Dock icon, ⌘-Tab, Edit/Find menus); when it closes Eko goes back to the menu bar only.
@MainActor
final class LibraryWindowController: NSObject, NSWindowDelegate {
    static let shared = LibraryWindowController()
    let library = LibraryModel()
    private(set) var window: NSWindow?

    func show(_ section: LibraryModel.Section? = nil) {
        if let section { library.section = section }
        let window = self.window ?? makeWindow()
        self.window = window
        library.start()
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() -> NSWindow {
        guard let recorder = RecorderModel.current, let notes = NotesModel.current else {
            fatalError("Library opened before the app finished launching")
        }
        let root = LibraryRootView()
            .environmentObject(library)
            .environmentObject(recorder)
            .environmentObject(notes)
        let host = NSHostingController(rootView: root)
        host.sceneBridgingOptions = [.toolbars]   // SwiftUI .toolbar drives the window's toolbar; the title stays hidden
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = "Eko"                      // still names the window in the Window menu and Mission Control
        window.titleVisibility = .hidden          // the toolbar shows the "Eko" masthead instead
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width: 940, height: 480)
        window.setContentSize(NSSize(width: 1100, height: 720))
        window.center()
        window.setFrameAutosaveName("EkoLibrary")
        window.backgroundColor = Theme.nsCanvas
        window.titlebarAppearsTransparent = true   // the dark canvas runs under the toolbar instead of a graphite strip
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        library.stop()
        NSApp.setActivationPolicy(.accessory)
    }
}

/// Recordings on the left (narrow), the open call or Settings on the right (wide).
struct LibraryRootView: View {
    @EnvironmentObject private var library: LibraryModel
    @AppStorage("libraryDark") private var dark = false
    var body: some View {
        NavigationSplitView {
            RecordingsSidebar()
                .background(Theme.sidebar.ignoresSafeArea())
                .navigationSplitViewColumnWidth(min: 380, ideal: 400, max: 560)
        } detail: {
            VStack(spacing: 0) {
                RecordingNowBar()   // on every page while a call is being recorded
                switch library.section {
                case .recordings:
                    if let item = library.opened {
                        RecordingDetailView(item: item).id(item.id)
                    } else {
                        NoCallOpenView()
                    }
                case .settings:
                    SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas.ignoresSafeArea())
            .toolbarBackground(Theme.canvas, for: .windowToolbar)
        }
        .environmentObject(library.player)
        .toolbar {
            ToolbarItem(placement: .navigation) {   // the app's name, always, like a masthead
                HStack(spacing: 6) {
                    EkoMark(size: 20)
                    Text("Eko")
                        .font(.custom("Didot-Bold", size: 19))
                        .foregroundStyle(Theme.ink)
                }
                .fixedSize()
            }
            ToolbarItem(placement: .navigation) {
                Button { dark.toggle() } label: {
                    Image(systemName: dark ? "sun.max" : "moon")
                }
                .help(dark ? "Light page" : "Dark page")
            }
        }
        .hidingWindowTitle()   // the "Eko" masthead stands in for it
        .preferredColorScheme(dark ? .dark : .light)   // light cream paper by default, like tdd.cat
        .tint(Theme.accent)
        .foregroundStyle(Theme.ink)   // newsprint ink, not the system's pure black/white
        .fontDesign(.serif)           // serif throughout, like tdd.cat's PT Serif / Lora
    }
}

private extension View {
    /// No title text in the toolbar ("Eko", "Settings"): the masthead is the window's only name.
    @ViewBuilder func hidingWindowTitle() -> some View {
        if #available(macOS 15.0, *) { toolbar(removing: .title) } else { self }
    }
}
