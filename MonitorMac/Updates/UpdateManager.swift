import Foundation
import AppKit

struct GitHubReleaseInfo: Equatable, Sendable {
    let version: String
    let tagName: String
    let notes: String
    let htmlURL: URL
    let dmgURL: URL?
    let pkgURL: URL?
}

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(GitHubReleaseInfo)
    case downloading(Double)
    case installing
    case error(String)
}

@MainActor
final class UpdateManager: NSObject, ObservableObject {
    static let shared = UpdateManager()
    static let repoSlug = "dubetezek-stack/MonitorMac"

    @Published private(set) var status: UpdateStatus = .idle
    @Published private(set) var lastChecked: Date?

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    private var autoCheckTimer: Timer?
    private var downloadTask: URLSessionDownloadTask?
    private var progressContinuation: ((Double) -> Void)?

    private override init() {
        super.init()
    }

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

    func checkForUpdates(silent: Bool = false) {
        if case .downloading = status { return }
        if case .installing = status { return }

        if !silent {
            status = .checking
        }

        Task { [weak self] in
            guard let self else { return }
            guard let url = URL(string: "https://api.github.com/repos/\(Self.repoSlug)/releases/latest") else {
                if !silent { self.status = .error("URL inválida.") }
                return
            }

            var req = URLRequest(url: url, timeoutInterval: 10.0)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("MonitorMac/\(self.currentVersion)", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    if !silent { self.status = .error("Falha ao consultar GitHub Releases.") }
                    return
                }
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tagName = json["tag_name"] as? String,
                      let htmlURLStr = json["html_url"] as? String,
                      let htmlURL = URL(string: htmlURLStr) else {
                    if !silent { self.status = .error("Resposta inesperada do GitHub.") }
                    return
                }

                let remoteVer = tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                let notes = (json["body"] as? String) ?? ""

                var dmgURL: URL?
                var pkgURL: URL?
                if let assets = json["assets"] as? [[String: Any]] {
                    for asset in assets {
                        guard let name = asset["name"] as? String,
                              let dlStr = asset["browser_download_url"] as? String,
                              let dlURL = URL(string: dlStr) else { continue }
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
                        pkgURL: pkgURL
                    )
                    self.status = .available(info)
                } else if !silent {
                    self.status = .upToDate
                }
            } catch {
                if !silent {
                    self.status = .error(error.localizedDescription)
                }
            }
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

    func downloadAndInstall(_ release: GitHubReleaseInfo) {
        let appURL = Bundle.main.bundleURL
        let parentDir = appURL.deletingLastPathComponent()
        let isWritable = FileManager.default.isWritableFile(atPath: parentDir.path)

        let chosenURL: URL?
        let isDMG: Bool
        if isWritable, let dmg = release.dmgURL {
            chosenURL = dmg
            isDMG = true
        } else if let pkg = release.pkgURL {
            chosenURL = pkg
            isDMG = false
        } else if let dmg = release.dmgURL {
            chosenURL = dmg
            isDMG = true
        } else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        guard let downloadURL = chosenURL else { return }
        status = .downloading(0)

        Task { [weak self] in
            guard let self else { return }
            do {
                let cacheDir = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Caches/MonitorMacUpdates", isDirectory: true)
                try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

                let destURL = cacheDir.appendingPathComponent(downloadURL.lastPathComponent)
                try? FileManager.default.removeItem(at: destURL)

                let tempURL = try await self.downloadFile(from: downloadURL)
                try FileManager.default.moveItem(at: tempURL, to: destURL)

                if isDMG && isWritable {
                    self.status = .installing
                    try self.installFromDMG(dmgURL: destURL, targetAppURL: appURL)
                } else {
                    self.status = .idle
                    NSWorkspace.shared.open(destURL)
                }
            } catch {
                self.status = .error("Erro na atualização: \(error.localizedDescription)")
            }
        }
    }

    private func downloadFile(from url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let config = URLSessionConfiguration.default
            let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
            var didResume = false

            self.progressContinuation = { [weak self] progress in
                self?.status = .downloading(progress)
            }

            let task = session.downloadTask(with: url) { tempURL, response, error in
                guard !didResume else { return }
                didResume = true
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), let tempURL else {
                    continuation.resume(throwing: NSError(domain: "MonitorMacUpdate", code: -1, userInfo: [NSLocalizedDescriptionKey: "Download inválido."]))
                    return
                }
                // Copy out of URLSession's ephemeral location before closure returns
                let safeCopy = FileManager.default.temporaryDirectory.appendingPathComponent("monitormac-dl-\(UUID().uuidString)")
                do {
                    try FileManager.default.copyItem(at: tempURL, to: safeCopy)
                    continuation.resume(returning: safeCopy)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            self.downloadTask = task
            task.resume()
        }
    }

    private func installFromDMG(dmgURL: URL, targetAppURL: URL) throws {
        // Attach DMG silently
        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmgURL.path, "-nobrowse", "-quiet", "-plist"]
        let pipe = Pipe()
        attach.standardOutput = pipe
        try attach.run()
        attach.waitUntilExit()
        guard attach.terminationStatus == 0 else {
            throw NSError(domain: "MonitorMacUpdate", code: -2, userInfo: [NSLocalizedDescriptionKey: "Falha ao montar o DMG."])
        }

        let plistData = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPoint = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw NSError(domain: "MonitorMacUpdate", code: -3, userInfo: [NSLocalizedDescriptionKey: "Ponto de montagem do DMG não encontrado."])
        }

        let sourceAppPath = (mountPoint as NSString).appendingPathComponent("MonitorMac.app")
        guard FileManager.default.fileExists(atPath: sourceAppPath) else {
            throw NSError(domain: "MonitorMacUpdate", code: -4, userInfo: [NSLocalizedDescriptionKey: "MonitorMac.app não encontrado no DMG."])
        }

        let pid = ProcessInfo.processInfo.processIdentifier
        let targetPath = targetAppURL.path
        let scriptPath = FileManager.default.temporaryDirectory.appendingPathComponent("monitormac-update-\(pid).sh").path
        let script = """
        #!/bin/sh
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf "\(targetPath)"
        /usr/bin/ditto "\(sourceAppPath)" "\(targetPath)"
        /usr/bin/hdiutil detach "\(mountPoint)" -quiet || true
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "\(targetPath)" || true
        /usr/bin/open -n "\(targetPath)"
        rm -f "\(scriptPath)"
        """
        try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptPath]
        try helper.run()

        // Quit cleanly so the helper script replaces the app bundle and relaunches it
        AppDelegate.shared?.quitEverything()
    }
}

extension UpdateManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        Task { @MainActor [weak self] in
            self?.progressContinuation?(progress)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {}
}
