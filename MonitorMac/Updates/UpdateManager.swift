import Foundation
import AppKit
import Darwin
import CryptoKit

struct GitHubReleaseInfo: Equatable, Sendable {
    let version: String
    let tagName: String
    let notes: String
    let htmlURL: URL
    let dmgURL: URL?
    let pkgURL: URL?
    var sums: [String: String] = [:] // SHA-256 que o GitHub publica para cada arquivo
}

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(GitHubReleaseInfo)
    case authenticating
    case downloading(Double)
    case installing
    case installerOpened(GitHubReleaseInfo, URL)
    case error(String, GitHubReleaseInfo?, URL?)
}

@MainActor
final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()
    static let repoSlug = "dubetezek-stack/MonitorMac"

    @Published private(set) var status: UpdateStatus = .idle
    @Published private(set) var lastChecked: Date?

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    private var autoCheckTimer: Timer?
    /// Instala sozinho quando o Mac não está ocupado. Desligado, só avisa.
    @Published var automatic = UserDefaults.standard.object(forKey: "MonitorMac.AutoUpdate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "MonitorMac.AutoUpdate"); if automatic, case .available(let r) = status { tryAutomatic(r) } }
    }
    /// Nada em andamento: nem IA, nem tarefas, nem janela em uso.
    var idle: () -> Bool = { false }
    private var waiting: Task<Void, Never>?
    private var gaveUp: String? // versão que falhou: espera a pessoa

    private init() {}

    func startAutoCheck() {
        guard autoCheckTimer == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.checkForUpdates(silent: true)
        }
        autoCheckTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForUpdates(silent: true)
            }
        }
    }

    func dismissError() {
        status = .idle
    }

    func openDownloadedInstaller(_ url: URL) {
        Self.stripQuarantine(at: url.path)
        NSWorkspace.shared.open(url)
    }

    func checkForUpdates(silent: Bool = false) {
        switch status {
        case .authenticating, .downloading, .installing:
            return
        default:
            break
        }

        if !silent {
            status = .checking
        }

        Task { [weak self] in
            guard let self else { return }
            guard let url = URL(string: "https://api.github.com/repos/\(Self.repoSlug)/releases/latest") else {
                if !silent { self.status = .error("URL inválida.", nil, nil) }
                return
            }

            var req = URLRequest(url: url, timeoutInterval: 10.0)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("MonitorMac/\(self.currentVersion)", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    if !silent { self.status = .error("Falha ao consultar GitHub Releases.", nil, nil) }
                    return
                }
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tagName = json["tag_name"] as? String,
                      let htmlURLStr = json["html_url"] as? String,
                      let htmlURL = URL(string: htmlURLStr) else {
                    if !silent { self.status = .error("Resposta inesperada do GitHub.", nil, nil) }
                    return
                }

                let remoteVer = tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                let notes = (json["body"] as? String) ?? ""

                var dmgURL: URL?
                var pkgURL: URL?, sums: [String: String] = [:]
                if let assets = json["assets"] as? [[String: Any]] {
                    for asset in assets {
                        guard let name = asset["name"] as? String,
                              let dlStr = asset["browser_download_url"] as? String,
                              let dlURL = URL(string: dlStr) else { continue }
                        if let d = asset["digest"] as? String, d.hasPrefix("sha256:") { sums[dlURL.lastPathComponent] = String(d.dropFirst(7)).lowercased() }
                        if name.lowercased().hasSuffix(".dmg") {
                            dmgURL = dlURL
                        } else if name.lowercased().hasSuffix(".pkg") {
                            pkgURL = dlURL
                        }
                    }
                }

                self.lastChecked = Date()

                if Self.isNewerVersion(remoteVer, than: self.currentVersion) {
                    let info = GitHubReleaseInfo(
                        version: remoteVer,
                        tagName: tagName,
                        notes: notes,
                        htmlURL: htmlURL,
                        dmgURL: dmgURL,
                        pkgURL: pkgURL,
                        sums: sums
                    )
                    self.status = .available(info)
                    if self.automatic { self.tryAutomatic(info) }
                } else if !silent {
                    self.status = .upToDate
                }
            } catch {
                if !silent {
                    self.status = .error(error.localizedDescription, nil, nil)
                }
            }
        }
    }

    /// Espera o Mac ficar livre e instala. Só com o arquivo conferido pelo SHA-256 do GitHub.
    private func tryAutomatic(_ r: GitHubReleaseInfo) {
        guard gaveUp != r.version, let dmg = r.dmgURL, r.sums[dmg.lastPathComponent] != nil, Self.isBundleSelfUpdatable(Bundle.main.bundleURL) else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.automatic, case .available(let now) = self.status, now == r else { return }
                if self.idle() { self.gaveUp = r.version; self.downloadAndInstall(r, ask: false); return }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private static func verify(_ file: URL, _ sum: String?) throws {
        guard let sum else { return }
        let h = try FileHandle(forReadingFrom: file); defer { try? h.close() }
        var sha = SHA256(); while let d = try h.read(upToCount: 4_194_304), !d.isEmpty { sha.update(data: d) }
        guard sha.finalize().map({ String(format: "%02x", $0) }).joined() == sum else {
            try? FileManager.default.removeItem(at: file)
            throw NSError(domain: "MonitorMacUpdate", code: -6, userInfo: [NSLocalizedDescriptionKey: "O arquivo baixado não confere com o publicado. Nada foi instalado."])
        }
    }

    static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let cParts = candidate.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let curParts = current.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let maxLen = max(cParts.count, curParts.count)
        for i in 0..<maxLen {
            let a = i < cParts.count ? cParts[i] : 0
            let b = i < curParts.count ? curParts[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    func downloadAndInstall(_ release: GitHubReleaseInfo, ask: Bool = true) {
        switch status {
        case .authenticating, .downloading, .installing:
            return
        default:
            break
        }

        let appURL = Bundle.main.bundleURL
        let canSelfUpdate = Self.isBundleSelfUpdatable(appURL)

        Task { [weak self] in
            guard let self else { return }
            let cacheDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/MonitorMacUpdates", isDirectory: true)

            // Path A: Bundle is writable -> authenticate with Touch ID (or macOS password), download DMG & self-update atomically
            if canSelfUpdate, let dmgURL = release.dmgURL {
                if ask {
                    self.status = .authenticating
                    let authResult = await BiometricAuth.authenticate(
                        reason: "Autorize a atualização do MonitorMac para v\(release.version)"
                    )
                    switch authResult {
                    case .success:
                        break
                    case .failure(let err):
                        if BiometricAuth.isUserCancelled(err) {
                            self.status = .available(release)
                        } else {
                            self.status = .error("Autenticação falhou: \(err.localizedDescription)", release, nil)
                        }
                        return
                    }
                }

                let destURL = cacheDir.appendingPathComponent(dmgURL.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                    self.status = .downloading(0)
                    try await self.downloadFile(from: dmgURL, to: destURL)
                    try Self.verify(destURL, release.sums[dmgURL.lastPathComponent])
                    if !ask, !self.idle() { self.gaveUp = nil; self.status = .available(release); self.tryAutomatic(release); return } // começou a usar durante o download

                    self.status = .installing
                    try self.installFromDMG(dmgURL: destURL, targetAppURL: appURL, quiet: !ask)
                } catch {
                    let existing = FileManager.default.fileExists(atPath: destURL.path) ? destURL : nil
                    self.status = .error("Erro na atualização: \(error.localizedDescription)", release, existing)
                }
                return
            }

            // Path B: Bundle is NOT writable (e.g., owned by root:wheel) -> download PKG & open Apple Installer (native Touch ID)
            if let pkgURL = release.pkgURL {
                let destURL = cacheDir.appendingPathComponent(pkgURL.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                    self.status = .downloading(0)
                    try await self.downloadFile(from: pkgURL, to: destURL)
                    try Self.verify(destURL, release.sums[pkgURL.lastPathComponent])
                    Self.stripQuarantine(at: destURL.path)
                    NSWorkspace.shared.open(destURL)
                    self.status = .installerOpened(release, destURL)
                } catch {
                    let existing = FileManager.default.fileExists(atPath: destURL.path) ? destURL : nil
                    self.status = .error("Erro ao baixar instalador: \(error.localizedDescription)", release, existing)
                }
                return
            }

            // Fallback: DMG only when bundle is not writable
            if let dmgURL = release.dmgURL {
                let destURL = cacheDir.appendingPathComponent(dmgURL.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                    self.status = .downloading(0)
                    try await self.downloadFile(from: dmgURL, to: destURL)
                    try Self.verify(destURL, release.sums[dmgURL.lastPathComponent])
                    Self.stripQuarantine(at: destURL.path)
                    NSWorkspace.shared.open(destURL)
                    self.status = .installerOpened(release, destURL)
                } catch {
                    let existing = FileManager.default.fileExists(atPath: destURL.path) ? destURL : nil
                    self.status = .error("Erro ao baixar DMG: \(error.localizedDescription)", release, existing)
                }
                return
            }

            NSWorkspace.shared.open(release.htmlURL)
        }
    }

    func installPkgDirectlyWithAdmin(pkgURL: URL, release: GitHubReleaseInfo) {
        guard FileManager.default.fileExists(atPath: pkgURL.path) else {
            status = .error("Instalador não encontrado em cache.", release, nil)
            return
        }

        status = .installing
        let escapedPkg = Self.shellSingleQuote(pkgURL.path)
        // Run installer detached so MonitorMac.pkg's preinstall can cleanly terminate this process
        // and its postinstall can fix ownership, strip quarantine, and relaunch the new app.
        let innerCmd = "sleep 0.6; /usr/sbin/installer -pkg \(escapedPkg) -target /"
        let escapedInner = Self.shellSingleQuote(innerCmd)
        let shellCmd = "nohup /bin/sh -c \(escapedInner) >/dev/null 2>&1 &"

        let appleScriptEscaped = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScriptSrc = "do shell script \"\(appleScriptEscaped)\" with administrator privileges"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var errorDict: NSDictionary?
            let asObj = NSAppleScript(source: appleScriptSrc)
            let result = asObj?.executeAndReturnError(&errorDict)
            let ok = (result != nil)
            let errMsg = (errorDict?[NSAppleScript.errorMessage] as? String) ?? "Autorização cancelada ou falhou."

            Task { @MainActor [weak self] in
                guard let self else { return }
                if ok {
                    AppDelegate.shared?.quitEverything()
                } else {
                    self.status = .error(errMsg, release, pkgURL)
                }
            }
        }
    }

    private func spawnRelaunchScript(targetPath: String) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("monitormac-relaunch-\(pid).sh").path
        let escapedTarget = Self.shellDoubleQuote(targetPath)
        let escapedScript = Self.shellDoubleQuote(scriptPath)
        let script = """
        #!/bin/sh
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "\(escapedTarget)" || true
        /usr/bin/open "\(escapedTarget)"
        rm -f "\(escapedScript)"
        """
        try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptPath]
        try helper.run()
    }

    private func downloadFile(from url: URL, to destURL: URL) async throws {
        var req = URLRequest(url: url, timeoutInterval: 60.0)
        req.setValue("MonitorMac/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(
                domain: "MonitorMacUpdate",
                code: code,
                userInfo: [NSLocalizedDescriptionKey: "Download inválido (HTTP \(code))."]
            )
        }

        let fm = FileManager.default
        try? fm.removeItem(at: destURL)
        guard fm.createFile(atPath: destURL.path, contents: nil) else {
            throw NSError(
                domain: "MonitorMacUpdate",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Não foi possível criar o arquivo de cache."]
            )
        }

        let handle = try FileHandle(forWritingTo: destURL)
        defer { try? handle.close() }

        let totalExpected = response.expectedContentLength
        var written: Int64 = 0
        var lastReportedProgress: Double = -1
        var buffer = Data()
        buffer.reserveCapacity(32 * 1024)

        for try await byte in asyncBytes {
            buffer.append(byte)
            if buffer.count >= 32 * 1024 {
                try handle.write(contentsOf: buffer)
                written += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                let progress: Double = totalExpected > 0
                    ? min(max(Double(written) / Double(totalExpected), 0), 1)
                    : min(Double(written) / (4.0 * 1024.0 * 1024.0), 0.95)
                if progress - lastReportedProgress >= 0.01 {
                    lastReportedProgress = progress
                    status = .downloading(progress)
                }
            }
        }

        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            written += Int64(buffer.count)
            buffer.removeAll(keepingCapacity: false)
        }

        status = .downloading(1.0)
        Self.stripQuarantine(at: destURL.path)
    }

    private func installFromDMG(dmgURL: URL, targetAppURL: URL, quiet: Bool = false) throws {
        // Attach DMG WITHOUT -quiet so plist output is guaranteed
        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmgURL.path, "-nobrowse", "-plist"]
        let pipe = Pipe()
        let errPipe = Pipe()
        attach.standardOutput = pipe
        attach.standardError = errPipe
        try attach.run()
        attach.waitUntilExit()
        guard attach.terminationStatus == 0 else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let msg = errText.isEmpty ? "Falha ao montar o DMG." : "Falha ao montar o DMG: \(errText)"
            throw NSError(domain: "MonitorMacUpdate", code: -3, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        let plistData = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPoint = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw NSError(domain: "MonitorMacUpdate", code: -4, userInfo: [NSLocalizedDescriptionKey: "Ponto de montagem do DMG não encontrado."])
        }

        let sourceAppPath = (mountPoint as NSString).appendingPathComponent("MonitorMac.app")
        guard FileManager.default.fileExists(atPath: sourceAppPath) else {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", mountPoint, "-quiet"]
            try? detach.run()
            throw NSError(domain: "MonitorMacUpdate", code: -5, userInfo: [NSLocalizedDescriptionKey: "MonitorMac.app não encontrado no DMG."])
        }

        let pid = ProcessInfo.processInfo.processIdentifier
        let targetPath = targetAppURL.path
        let newPath = targetPath + ".new"
        let oldPath = targetPath + ".old"
        let scriptPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("monitormac-update-\(pid).sh").path

        let eSource = Self.shellDoubleQuote(sourceAppPath)
        let eTarget = Self.shellDoubleQuote(targetPath)
        let eNew = Self.shellDoubleQuote(newPath)
        let eOld = Self.shellDoubleQuote(oldPath)
        let eMount = Self.shellDoubleQuote(mountPoint)
        let eScript = Self.shellDoubleQuote(scriptPath)

        let script = """
        #!/bin/sh
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf "\(eNew)" "\(eOld)"
        if /usr/bin/ditto "\(eSource)" "\(eNew)"; then
            /usr/bin/xattr -dr com.apple.quarantine "\(eNew)" 2>/dev/null || true
            if [ -e "\(eTarget)" ]; then
                mv "\(eTarget)" "\(eOld)"
            fi
            if mv "\(eNew)" "\(eTarget)"; then
                rm -rf "\(eOld)"
            else
                if [ -e "\(eOld)" ]; then
                    mv "\(eOld)" "\(eTarget)"
                fi
            fi
        fi
        /usr/bin/hdiutil detach "\(eMount)" -quiet || true
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "\(eTarget)" || true
        /usr/bin/open \(quiet ? "-g " : "")"\(eTarget)"
        rm -f "\(eScript)"
        """
        try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptPath]
        try helper.run()

        // Quit cleanly so the helper script swaps the bundle atomically and relaunches
        AppDelegate.shared?.quitEverything()
    }

    private static func isBundleSelfUpdatable(_ appURL: URL) -> Bool {
        let parent = appURL.deletingLastPathComponent().path
        let infoPlist = appURL.appendingPathComponent("Contents/Info.plist").path
        return access(parent, W_OK) == 0
            && access(appURL.path, W_OK) == 0
            && access(infoPlist, W_OK) == 0
    }

    private static func stripQuarantine(at path: String) {
        _ = removexattr(path, "com.apple.quarantine", 0)
    }

    private static func shellSingleQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func shellDoubleQuote(_ s: String) -> String {
        s
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
    }
}
