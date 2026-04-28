import SwiftUI

@main
struct SorajiApp: App {
    @State private var store = SpaceStore()

    var body: some Scene {
        WindowGroup {
            ContentView(store: store)
                .frame(minWidth: 700, minHeight: 500)
        }
        .defaultSize(width: 1000, height: 700)
        .commands {
            CommandGroup(after: .textEditing) {
                Section {
                    Button("Play / Pause") {
                        NotificationCenter.default.post(name: .playerToggle, object: nil)
                    }

                    Button("Skip Back 5s") {
                        NotificationCenter.default.post(name: .playerSkipBack, object: nil)
                    }
                    .keyboardShortcut(.leftArrow, modifiers: [])

                    Button("Skip Forward 5s") {
                        NotificationCenter.default.post(name: .playerSkipForward, object: nil)
                    }
                    .keyboardShortcut(.rightArrow, modifiers: [])

                    Button("Toggle Translation") {
                        NotificationCenter.default.post(name: .playerToggleZH, object: nil)
                    }
                    .keyboardShortcut("t", modifiers: [])
                }
            }
        }
    }
}

extension Notification.Name {
    static let playerToggle = Notification.Name("playerToggle")
    static let playerSkipBack = Notification.Name("playerSkipBack")
    static let playerSkipForward = Notification.Name("playerSkipForward")
    static let playerToggleZH = Notification.Name("playerToggleZH")
}

enum Theme {
    // Muted steel blue — no purple, no neon
    static let accent = Color(red: 0.25, green: 0.40, blue: 0.50)
    // Chinese translation text
    static let chinese = Color(red: 0.40, green: 0.55, blue: 0.60)
    // Active segment background
    static let activeBg = Color.primary.opacity(0.05)
    // Subtitle sizing
    static let bodySize: CGFloat = 20
    static let rubyScale: CGFloat = 0.5
}
