import SwiftUI

// @main marks the entry point: the program starts here.
@main
struct AeolianApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system

    var body: some Scene {
        // The icon's harp with only two strings: more of them would blur at this size.
        MenuBarExtra("Aeolian", image: "MenuBarIcon") {
            MenuBarView(mixer: appDelegate.mixer)
                .environment(\.locale, language.locale)
        }
        // .window shows a real window instead of a plain menu, so it can hold sliders.
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(mixer: appDelegate.mixer, volumeKeys: appDelegate.mixer.volumeKeys)
                .environment(\.locale, language.locale)
        }
    }
}
