import SwiftUI

struct RepositoryExternalAppActions: View {
    let store: AppStore
    @Environment(\.appLanguage) private var lang
    let path: String

    var body: some View {
        ForEach(store.installedRepositoryApps) { installed in
            Button {
                store.openDirectory(path, in: installed.app)
            } label: {
                Label(installed.app.title(in: lang, applicationURL: installed.url), systemImage: installed.app.icon)
            }
        }
    }

    static func glassEntries(path: String, store: AppStore, lang: AppLanguage) -> [GlassMenuEntry] {
        store.installedRepositoryApps.map { installed in
            .action(GlassMenuAction(
                title: installed.app.title(in: lang, applicationURL: installed.url),
                icon: installed.app.icon,
                tint: Color(hex: 0x64748B),
                action: { store.openDirectory(path, in: installed.app) }
            ))
        }
    }
}
