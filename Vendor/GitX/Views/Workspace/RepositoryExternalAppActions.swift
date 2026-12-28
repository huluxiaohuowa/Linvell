import SwiftUI

struct RepositoryExternalAppActions: View {
    let store: AppStore
    @Environment(\.appLanguage) private var lang
    let path: String

    var body: some View {
        if store.sshRoute != nil {
            Button(lang.t("打开 SSH 终端","Open SSH Terminal"),systemImage:"terminal") { store.openDirectory(path,in:.terminal) }
        }
        ForEach(store.sshRoute == nil ? store.installedRepositoryApps : []) { installed in
            Button {
                store.openDirectory(path, in: installed.app)
            } label: {
                Label(installed.app.title(in: lang, applicationURL: installed.url), systemImage: installed.app.icon)
            }
        }
    }

    static func glassEntries(path: String, store: AppStore, lang: AppLanguage) -> [GlassMenuEntry] {
        if store.sshRoute != nil {
            return [.action(GlassMenuAction(title:lang.t("打开 SSH 终端","Open SSH Terminal"),icon:"terminal",tint:GitXTheme.editor.accent,
                                           action:{ store.openDirectory(path,in:.terminal) }))]
        }
        return store.installedRepositoryApps.map { installed in
            .action(GlassMenuAction(
                title: installed.app.title(in: lang, applicationURL: installed.url),
                icon: installed.app.icon,
                tint: Color(hex: 0x64748B),
                action: { store.openDirectory(path, in: installed.app) }
            ))
        }
    }
}
