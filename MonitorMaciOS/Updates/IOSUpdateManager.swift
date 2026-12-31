import Foundation

struct IOSReleaseInfo: Equatable, Sendable {
    let version: String
    let tagName: String
    let releaseNotes: String
    let htmlURL: URL
    let ipaDownloadURL: URL
    let ipaFileName: String
}

enum IOSUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(IOSReleaseInfo)
    case downloading(Double)
    case readyToShare(IOSReleaseInfo, URL)
    case error(String)
}

@MainActor
final class IOSUpdateManager: ObservableObject {
    static let shared = IOSUpdateManager()
    static let repoSlug = "dubetezek-stack/MonitorMac"

    @Published private(set) var status: IOSUpdateStatus = .idle

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.1"
    }

    private var lastAutoCheck = Date.distantPast
    private var downloadTask: Task<Void, Never>?

    private init() {}

    func startAutoCheck() {
        // Ao abrir e, com o app aberto há dias, quando ele volta para a tela
        guard Date().timeIntervalSince(lastAutoCheck) > 6 * 3600 else { return }
        lastAutoCheck = Date()
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await checkForUpdatesAsync(silent: true)
        }
    }

    func checkForUpdates(silent: Bool = false) {
        Task {
            await checkForUpdatesAsync(silent: silent)
        }
    }

    func dismissBanner() {
        status = .idle
    }

    private func checkForUpdatesAsync(silent: Bool) async {
        if case .downloading = status { return }
        if !silent { status = .checking }

        guard let url = URL(string: "https://api.github.com/repos/\(Self.repoSlug)/releases/latest") else {
            if !silent { status = .error("URL de atualização inválida.") }
            return
        }

        var req = URLRequest(url: url, timeoutInterval: 10.0)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("iPhoneMonitor/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                if !silent { status = .error("Não foi possível consultar o GitHub.") }
                return
            }

            let gh = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
            let remoteVersion = gh.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            guard let htmlURL = URL(string: gh.html_url) else {
                if !silent { status = .error("Link de release inválido.") }
                return
            }

            // Strictly select ONLY the .ipa package for iOS (ignore .dmg / .pkg)
            guard let ipaAsset = gh.assets.first(where: { $0.name.lowercased().hasSuffix(".ipa") }),
                  let ipaURL = URL(string: ipaAsset.browser_download_url) else {
                if !silent {
                    if Self.isVersionNewer(remoteVersion, than: currentVersion) {
                        status = .error("Versão v\(remoteVersion) encontrada sem pacote .ipa no GitHub.")
                    } else {
                        status = .upToDate
                    }
                }
                return
            }

            if Self.isVersionNewer(remoteVersion, than: currentVersion) {
                status = .available(IOSReleaseInfo(
                    version: remoteVersion,
                    tagName: gh.tag_name,
                    releaseNotes: gh.body ?? "",
                    htmlURL: htmlURL,
                    ipaDownloadURL: ipaURL,
                    ipaFileName: ipaAsset.name
                ))
            } else {
                status = .upToDate
            }
        } catch {
            if !silent {
                status = .error("Erro ao verificar updates: \(error.localizedDescription)")
            }
        }
    }

    func downloadIPA(_ release: IOSReleaseInfo) {
        downloadTask?.cancel()
        status = .downloading(0)

        downloadTask = Task {
            do {
                var req = URLRequest(url: release.ipaDownloadURL, timeoutInterval: 120.0)
                req.setValue("iPhoneMonitor/\(currentVersion)", forHTTPHeaderField: "User-Agent")

                let (bytes, response) = try await URLSession.shared.bytes(for: req)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    status = .error("Falha ao baixar o arquivo .ipa.")
                    return
                }

                let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
                let dir = caches.appendingPathComponent("iPhoneMonitorUpdates", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let destURL = dir.appendingPathComponent(release.ipaFileName)
                if FileManager.default.fileExists(atPath: destURL.path) {
                    try? FileManager.default.removeItem(at: destURL)
                }

                let expected = http.expectedContentLength
                var buffer = Data()
                if expected > 0 && expected < 200_000_000 {
                    buffer.reserveCapacity(Int(expected))
                }

                var received: Int64 = 0
                var lastReported: Double = 0
                for try await byte in bytes {
                    buffer.append(byte)
                    received += 1
                    if expected > 0 && (received % 65536 == 0 || received == expected) {
                        let pct = min(max(Double(received) / Double(expected), 0), 1)
                        if pct - lastReported >= 0.02 || pct >= 1.0 {
                            lastReported = pct
                            status = .downloading(pct)
                        }
                    }
                }

                try buffer.write(to: destURL, options: .atomic)
                status = .readyToShare(release, destURL)
            } catch is CancellationError {
                status = .idle
            } catch {
                status = .error("Erro no download do .ipa: \(error.localizedDescription)")
            }
        }
    }

    static func isVersionNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    private struct GitHubReleaseDTO: Decodable {
        let tag_name: String
        let html_url: String
        let body: String?
        let assets: [GitHubAssetDTO]
    }

    private struct GitHubAssetDTO: Decodable {
        let name: String
        let browser_download_url: String
    }
}
