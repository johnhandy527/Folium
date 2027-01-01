//
//  Pretendo.swift
//  Folium
//
//  Pretendo Network support for the Cytrus (Nintendo 3DS) core.
//
//  Pretendo Network is a community replacement for Nintendo Network. On a real console it is
//  installed with Nimbus, which applies IPS patches to the system modules so that they talk to
//  Pretendo's servers instead of Nintendo's. In an emulator the same effect has to be reproduced
//  by the core, because there is no firmware patching layer.
//
//  Cytrus already exposes every hook that is needed:
//
//  1. `http:C` (HLE) applies "URL replacement rules" to the host of every request it performs.
//     The rules live in `http_hle_replace_rules.txt` and are read when the emulated system boots.
//     Writing Pretendo's rules into that file reroutes account, NASC, discovery and NNCS requests
//     to `*.pretendo.cc`, which is exactly what Pretendo's HTTP IPS patch does on hardware.
//  2. The "Required Online LLE Modules" setting loads the real ACT, BOSS, CECD, FRD and NIM
//     system modules, which are the modules that actually talk to the account server.
//
//  Anything that bypasses `http:C` and resolves hostnames itself (games using `soc` directly) is
//  handled by the optional core patch in `Tools/cytrus-pretendo`, which teaches `soc:U` the same
//  rules. See `PRETENDO.md`.
//

import Cytrus
import Foundation

/// Pretendo Network (https://pretendo.network) support for the Nintendo 3DS core.
@MainActor
enum Pretendo {
    // MARK: - Values

    /// Default Pretendo account server, the replacement for `https://account.nintendo.net/v1/api/`.
    /// NASC (the "Nintendo Authentication Server Client") lives on the same deployment.
    static let defaultAccountServerURL = "https://account.pretendo.cc/v1/api/"

    /// Default Pretendo NASC server, the replacement for `https://nasc.nintendowifi.net/ac/`.
    static let defaultNASCServerURL = "https://nasc.pretendo.cc/ac/"

    /// Domain Pretendo serves everything from.
    static let pretendoDomain = "pretendo.cc"

    /// Name of the file Cytrus reads URL replacement rules from, relative to the core's `sysdata`
    /// directory. Must match `URLReplacer` in Cytrus' `http_c.cpp`.
    static let httpReplacementRulesFileName = "http_hle_replace_rules.txt"

    /// Name of the file the optional `soc:U` patch reads its configuration from.
    static let coreConfigurationFileName = "pretendo-network.ini"

    // MARK: - User Defaults

    enum Key {
        static let enabled = "cytrus.pretendo"
        static let accountServerURL = "cytrus.pretendoAccountServerURL"
        static let nascServerURL = "cytrus.pretendoNASCServerURL"
        static let redirectSockets = "cytrus.pretendoRedirectSockets"
    }

    /// Default values, registered by `SceneDelegate` together with the rest of the settings.
    static var defaultValues: [String : Any] {
        [
            Key.enabled : false,
            Key.accountServerURL : defaultAccountServerURL,
            Key.nascServerURL : defaultNASCServerURL,
            Key.redirectSockets : true
        ]
    }

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Key.enabled)
    }

    static var redirectsSockets: Bool {
        UserDefaults.standard.object(forKey: Key.redirectSockets) == nil
            ? true
            : UserDefaults.standard.bool(forKey: Key.redirectSockets)
    }

    static var accountServerURL: String {
        normalizedURL(forKey: Key.accountServerURL, fallback: defaultAccountServerURL)
    }

    static var nascServerURL: String {
        normalizedURL(forKey: Key.nascServerURL, fallback: defaultNASCServerURL)
    }

    private static func normalizedURL(forKey key: String, fallback: String) -> String {
        guard let value = UserDefaults.standard.string(forKey: key)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return fallback
        }

        // The emulated system always requests the documented endpoints, so a bare host is a valid
        // way of pointing the setting at a self-hosted deployment.
        if value.contains("://") {
            return value
        }

        return "https://\(value)/"
    }

    /// Host of a URL, or `nil` when the string cannot be parsed.
    static func host(of url: String) -> String? {
        URLComponents(string: url)?.host
    }

    // MARK: - Replacement rules

    /// A `http:C` URL replacement rule. `pattern` is a Boost regular expression that is matched
    /// against the request host with `regex_search`, `replacement` is applied with
    /// `regex_replace` and `boost::format_all`, and the first matching rule wins.
    struct ReplacementRule : Sendable, Hashable {
        let pattern: String
        let replacement: String
    }

    /// The hostname rewrites Pretendo's own 3DS patches apply, in priority order.
    ///
    /// The two exact rules mirror the configured account/NASC servers, so self-hosted deployments
    /// work, and the suffix rules mirror Pretendo's HTTP IPS patch, which rewrites every
    /// `nintendo.net`, `nintendowifi.net` and `pokemon-gl.com` host to `pretendo.cc`.
    static var replacementRules: [ReplacementRule] {
        var rules: [ReplacementRule] = []

        if let accountHost = host(of: accountServerURL) {
            rules.append(.init(pattern: "^account\\.nintendo\\.net$", replacement: accountHost))
        }

        if let nascHost = host(of: nascServerURL) {
            rules.append(.init(pattern: "^nasc\\.nintendowifi\\.net$", replacement: nascHost))
        }

        rules.append(.init(pattern: "nintendo\\.net$", replacement: pretendoDomain))
        rules.append(.init(pattern: "nintendowifi\\.net$", replacement: pretendoDomain))
        rules.append(.init(pattern: "pokemon-gl\\.com$", replacement: pretendoDomain))

        return rules
    }

    /// A hostname redirect understood by the optional `soc:U` patch.
    struct SocketRedirect : Sendable, Hashable {
        let from: String
        let to: String
    }

    /// Exact hostnames the optional `soc:U` patch rewrites. Suffix rules are written next to them,
    /// because `soc:U` has no regular expressions: the core patch matches them literally.
    static var socketRedirects: [SocketRedirect] {
        var redirects: [SocketRedirect] = []

        if let accountHost = host(of: accountServerURL) {
            redirects.append(.init(from: "account.nintendo.net", to: accountHost))
        }

        if let nascHost = host(of: nascServerURL) {
            redirects.append(.init(from: "nasc.nintendowifi.net", to: nascHost))
        }

        redirects.append(.init(from: "nncs1.app.nintendowifi.net",
                               to: "nncs1.app.\(pretendoDomain)"))
        redirects.append(.init(from: "nncs2.app.nintendowifi.net",
                               to: "nncs2.app.\(pretendoDomain)"))
        redirects.append(.init(from: "discovery.olv.nintendo.net",
                               to: "discovery.olv.\(pretendoDomain)"))

        return redirects
    }

    // MARK: - Locations

    /// Directories Cytrus may be using for its user data. The core's user directory is
    /// `Documents/Cytrus`, but the `sysdata` folder has been named both ways in different builds,
    /// so both are kept in sync.
    static var coreDirectories: [URL] {
        let root = URL.documentsDirectory.appending(component: "Cytrus")
        let candidates = [
            root.appending(component: "system_data"),
            root.appending(component: "sysdata")
        ]

        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }

        return existing.isEmpty ? [candidates[0]] : existing
    }

    // MARK: - Writing

    /// Writes Pretendo's settings into the files the Cytrus core reads, and enables the settings it
    /// needs. Safe to call at any time; call it again after the emulated system has been reset for
    /// the rules to be picked up by a new boot.
    static func apply(to system: CytrusSystem) async {
        let enabled = isEnabled

        if enabled {
            // The account server is only reachable through the real system modules, which need to
            // be loaded before the emulated system boots.
            await system.setSetting(setting: cytrus.SETTING.REQUIRED_ONLINE_LLE_MODULES, value: true)
            UserDefaults.standard.set(true, forKey: CytrusSettingsItems.requiredOnlineLLEModules.rawValue)
        }

        writeReplacementRules(enabled: enabled)
        writeCoreConfiguration(enabled: enabled)
    }

    /// Merges Pretendo's rules into `http_hle_replace_rules.txt`, keeping any rules that were
    /// registered by the emulated software itself.
    @discardableResult
    static func writeReplacementRules(enabled: Bool) -> [URL] {
        let rules = replacementRules
        let patterns = Set(rules.map(\.pattern))

        return coreDirectories.compactMap { directory in
            let url = directory.appending(component: httpReplacementRulesFileName)

            // Every rule is two lines: pattern, then replacement.
            var existing: [(pattern: String, replacement: String)] = []
            if let contents = try? String(contentsOf: url, encoding: .utf8) {
                let lines = contents.components(separatedBy: .newlines)

                var index = 0
                while index + 1 < lines.count {
                    let pattern = lines[index]
                    let replacement = lines[index + 1]

                    if !pattern.isEmpty {
                        existing.append((pattern, replacement))
                    }

                    index += 2
                }
            }

            let preserved = existing.filter { !patterns.contains($0.pattern) }
            let pretendoRules: [(pattern: String, replacement: String)] = rules.map {
                (pattern: $0.pattern, replacement: $0.replacement)
            }
            let merged = enabled ? pretendoRules + preserved : preserved

            guard !merged.isEmpty else {
                _ = try? FileManager.default.removeItem(at: url)
                return nil
            }

            let contents = merged.map { "\($0.pattern)\n\($0.replacement)\n" }.joined()

            do {
                try FileManager.default.createDirectory(at: directory,
                                                        withIntermediateDirectories: true)
                try contents.write(to: url, atomically: true, encoding: .utf8)
                return url
            } catch {
                print(#file, #function, #line, error, error.localizedDescription)
                return nil
            }
        }
    }

    /// Writes the configuration read by the optional `Tools/cytrus-pretendo` core patch. The file is
    /// ignored by an unpatched core, so it is always written and simply unused until the patch is
    /// applied.
    @discardableResult
    static func writeCoreConfiguration(enabled: Bool) -> [URL] {
        var lines: [String] = [
            "# Written by Folium. Read by the optional Tools/cytrus-pretendo core patch.",
            "enabled=\(enabled ? 1 : 0)",
            "account_server=\(accountServerURL)",
            "nasc_server=\(nascServerURL)"
        ]

        if enabled && redirectsSockets {
            for redirect in socketRedirects {
                lines.append("redirect=\(redirect.from)>\(redirect.to)")
            }

            lines.append("suffix=nintendo.net>\(pretendoDomain)")
            lines.append("suffix=nintendowifi.net>\(pretendoDomain)")
            lines.append("suffix=pokemon-gl.com>\(pretendoDomain)")
        }

        let contents = lines.joined(separator: "\n") + "\n"

        return coreDirectories.compactMap { directory in
            let url = directory.appending(component: coreConfigurationFileName)

            do {
                try FileManager.default.createDirectory(at: directory,
                                                        withIntermediateDirectories: true)
                try contents.write(to: url, atomically: true, encoding: .utf8)
                return url
            } catch {
                print(#file, #function, #line, error, error.localizedDescription)
                return nil
            }
        }
    }

    // MARK: - Descriptions

    /// Short, honest summary of what enabling Pretendo does, shown in the settings screen.
    static var summary: String {
        guard isEnabled else {
            return "Off. Nintendo Network services are unreachable; Pretendo replaces them."
        }

        let account = host(of: accountServerURL) ?? defaultAccountServerURL
        let nasc = host(of: nascServerURL) ?? defaultNASCServerURL

        return "Account: \(account) · NASC: \(nasc)"
    }
}
