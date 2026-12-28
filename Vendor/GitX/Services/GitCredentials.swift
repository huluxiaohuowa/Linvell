import AppKit
import CryptoKit
import Security

/// Override HTTPS only for this Git process. A nested fill keeps the user's
/// existing helpers first. Never send a one-time password to their store hooks.
struct GitCredentials {
    static let helper = #"""
    !f() {
        unset GIT_CONFIG_PARAMETERS
        if test "$1" = get; then
            git -c 'credential.helper=!"$GITX_CREDENTIAL_APP" --gitx-credential' credential fill || echo quit=true
        else
            "$GITX_CREDENTIAL_APP" --gitx-credential "$1"
        fi
    }; f
    """#

    static func configure(_ process: Process, args: [String]) throws -> URL? {
        guard let command = args.first, ["clone", "fetch", "pull", "push"].contains(command),
              let app = Bundle.main.executablePath else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        process.environment?["GITX_CREDENTIAL_APP"] = app
        process.environment?["GITX_CREDENTIAL_DIR"] = directory.path
        process.environment?["GITX_LANGUAGE"] = L10n.current.rawValue
        process.arguments = ["-c", "credential.https://.helper=", "-c", "credential.https://.helper=\(helper)"] + args
        return directory
    }

    static func message(_ stderr: String) -> String {
        if stderr.contains("GITX_CREDENTIAL_APP") {
            return L10n.t("未完成 Git 身份验证，请重试。", "Git sign-in was not completed. Please try again.")
        }
        if stderr.contains("Authentication failed for 'https://") {
            return L10n.t("Git 身份验证失败，请检查用户名、密码或个人访问令牌后重试。",
                          "Git authentication failed. Check your username and password or personal access token and try again.")
        }
        return stderr
    }

    let host: String
    let path: String
    let username: String
    let password: String

    init?(_ input: String) {
        var fields = [String: String]()
        for line in input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.isEmpty { break }
            guard let index = line.firstIndex(of: "=") else { return nil }
            fields[String(line[..<index])] = String(line[line.index(after: index)...])
        }
        guard fields["protocol"] == "https", let host = fields["host"],
              host.range(of: #"\A[A-Za-z0-9.\[\]:_-]+\z"#, options: .regularExpression) != nil else { return nil }
        self.host = host
        path = fields["path"] ?? ""
        username = fields["username"] ?? ""
        password = fields["password"] ?? ""
    }

    var service: String { "Linvell Git https://\(host)/\(path)" }

    // Git starts a separate helper for get and store/erase. The only data on
    // disk between callbacks is the save choice, isolated by command and account.
    func marker(in directory: URL, account: String) -> URL {
        let key = SHA256.hash(data: Data("\(service)\0\(account)".utf8))
        return directory.appendingPathComponent(key.map { String(format: "%02x", $0) }.joined())
    }

    @MainActor
    static func run(_ operation: String) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["GITX_CREDENTIAL_DIR"], ["get", "store", "erase"].contains(operation) else { return }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let request = GitCredentials(String(decoding: input, as: UTF8.self)) else { return }
        let directory = URL(fileURLWithPath: dir)
        if operation == "get" {
            if let lang = env["GITX_LANGUAGE"].flatMap(AppLanguage.init(rawValue:)) { L10n.current = lang }
            guard let answer = request.saved() ?? request.prompt(),
                  FileManager.default.createFile(atPath: request.marker(in: directory, account: answer.user).path,
                                                 contents: Data(answer.choice.utf8)) else {
                print("quit=true")
                return
            }
            print("username=\(answer.user)\npassword=\(answer.secret)")
            return
        }
        let marker = request.marker(in: directory, account: request.username)
        if FileManager.default.fileExists(atPath: marker.path) {
            guard let choice = try? String(contentsOf: marker, encoding: .utf8) else { return }
            if operation == "store" && choice == "save" { request.save() }
            if operation == "erase" && choice == "cached" { request.erase() }
        } else if FileManager.default.fileExists(atPath: directory.path) {
            // The credential came from an existing Git helper. Let Git notify it.
            let git = Process()
            git.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            git.arguments = ["git", "credential", operation == "store" ? "approve" : "reject"]
            let pipe = Pipe()
            git.standardInput = pipe
            do {
                try git.run()
                try pipe.fileHandleForWriting.write(contentsOf: input)
                try pipe.fileHandleForWriting.close()
                git.waitUntilExit()
            } catch { return }
        }
    }

    private typealias Answer = (user: String, secret: String, choice: String)

    private var query: [String: Any] {
        var values: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if !username.isEmpty { values[kSecAttrAccount as String] = username }
        return values
    }

    private func saved() -> Answer? {
        var search = query
        search[kSecReturnAttributes as String] = true
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let item = result as? [String: Any], let user = item[kSecAttrAccount as String] as? String,
              let data = item[kSecValueData as String] as? Data, let secret = String(data: data, encoding: .utf8)
        else { return nil }
        return (user, secret, "cached")
    }

    private func save() {
        guard !username.isEmpty, !password.isEmpty else { return }
        let data = [kSecValueData as String: Data(password.utf8)]
        let item = query.merging(data) { _, new in new }
        if SecItemAdd(item as CFDictionary, nil) == errSecDuplicateItem {
            SecItemUpdate(query as CFDictionary, data as CFDictionary)
        }
    }

    private func erase() {
        guard !username.isEmpty, saved()?.secret == password else { return }
        SecItemDelete(query as CFDictionary)
    }

    @MainActor
    private func prompt() -> Answer? {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        // This helper runs before SwiftUI installs the app's Edit menu.
        let menu = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        menu.addItem(appItem)
        let edit = NSMenu(title: L10n.t("编辑", "Edit"))
        edit.addItem(withTitle: L10n.t("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L10n.t("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L10n.t("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L10n.t("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)
        application.mainMenu = menu
        application.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.t("Git 身份验证", "Git authentication")
        alert.informativeText = "https://\(host)"
        let user = NSTextField(string: username)
        user.placeholderString = L10n.t("用户名", "Username")
        let secret = NSSecureTextField()
        secret.placeholderString = L10n.t("密码或个人访问令牌", "Password or personal access token")
        let remember = NSButton(checkboxWithTitle: L10n.t("保存到钥匙串", "Save in Keychain"), target: nil, action: nil)
        let stack = NSStackView(views: [user, secret, remember])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        for field in [user, secret] { field.widthAnchor.constraint(equalToConstant: 320).isActive = true }
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        alert.addButton(withTitle: L10n.t("登录", "Sign in"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        alert.window.initialFirstResponder = username.isEmpty ? user : secret
        user.nextKeyView = secret
        while alert.runModal() == .alertFirstButtonReturn {
            let account = user.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let token = secret.stringValue
            if !account.isEmpty, !token.isEmpty, !(account + token).contains(where: { $0.isNewline || $0 == "\0" }) {
                return (account, token, remember.state == .on ? "save" : "once")
            }
            alert.informativeText = "https://\(host)\n" + L10n.t("请输入用户名和密码或令牌。", "Enter a username and password or token.")
        }
        return nil
    }
}
