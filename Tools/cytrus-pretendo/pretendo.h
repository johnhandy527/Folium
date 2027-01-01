// Copyright 2026 Folium contributors
// Licensed under GPLv3 or any later version
// Refer to the LICENSE.txt file included.

// Pretendo Network hostname redirection.
//
// Pretendo Network (https://pretendo.network) replaces the Nintendo Network services that Nintendo
// shut down. On a real console Nimbus applies IPS patches to the system modules so that they send
// their requests to `*.pretendo.cc` instead of `*.nintendo.net` / `*.nintendowifi.net`.
//
// Emulators have no firmware patching layer, so the equivalent has to live in the core. This header
// is the pure logic half: it parses the configuration file Folium writes and rewrites hostnames. It
// deliberately has no emulator dependencies so it can be unit tested on its own
// (see `self_test.cpp`).

#pragma once

#include <cctype>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace Cytrus::Pretendo {

/// A single hostname rewrite. Exact rules match the whole hostname, suffix rules match the hostname
/// or any subdomain of it, in the style of Pretendo's HTTP IPS patch.
struct Rule {
    std::string pattern;
    std::string replacement;
    bool suffix = false;
};

struct Configuration {
    bool enabled = false;

    /// Addresses reported by the app, kept for logging and for deriving default rules.
    std::string account_server;
    std::string nasc_server;

    /// Rules from `redirect=` and `suffix=` lines, in file order. The first match wins.
    std::vector<Rule> rules;

    [[nodiscard]] bool Empty() const {
        return !enabled || rules.empty();
    }

    /// Returns the hostname to resolve for `hostname`, or `hostname` itself when no rule matches.
    [[nodiscard]] std::string Redirect(std::string_view hostname) const {
        if (!enabled || hostname.empty()) {
            return std::string{hostname};
        }

        const std::string lowered = Lowercase(hostname);

        for (const Rule& rule : rules) {
            if (rule.suffix) {
                // `nintendo.net` matches `nintendo.net` and `account.nintendo.net`
                if (lowered == rule.pattern ||
                    (lowered.size() > rule.pattern.size() + 1 &&
                     lowered.compare(lowered.size() - rule.pattern.size(), rule.pattern.size(),
                                     rule.pattern) == 0 &&
                     lowered[lowered.size() - rule.pattern.size() - 1] == '.')) {
                    const std::string prefix =
                        std::string{hostname}.substr(0, hostname.size() - rule.pattern.size());
                    return prefix + rule.replacement;
                }
            } else if (lowered == rule.pattern) {
                return rule.replacement;
            }
        }

        return std::string{hostname};
    }

    static std::string Lowercase(std::string_view value) {
        std::string result{value};
        for (char& character : result) {
            character = static_cast<char>(std::tolower(static_cast<unsigned char>(character)));
        }
        return result;
    }
};

/// Extracts the host of a URL such as `https://account.pretendo.cc/v1/api/`.
///
/// A bare `host[:port][/path]` value is accepted too, so a self-hosted deployment can be configured
/// without a scheme. Returns an empty string when no host is found.
inline std::string HostOf(std::string_view url) {
    const std::size_t scheme = url.find("://");
    std::string_view rest = scheme == std::string_view::npos ? url : url.substr(scheme + 3);

    const std::size_t end = rest.find_first_of("/:?#");
    if (end != std::string_view::npos) {
        rest = rest.substr(0, end);
    }

    return std::string{rest};
}

namespace Detail {

inline std::string_view Trim(std::string_view value) {
    while (!value.empty() && std::isspace(static_cast<unsigned char>(value.front())) != 0) {
        value.remove_prefix(1);
    }
    while (!value.empty() && std::isspace(static_cast<unsigned char>(value.back())) != 0) {
        value.remove_suffix(1);
    }
    return value;
}

inline bool ParseBoolean(std::string_view value, bool default_value) {
    const std::string lowered = Configuration::Lowercase(value);

    if (lowered == "1" || lowered == "true" || lowered == "yes" || lowered == "on") {
        return true;
    }
    if (lowered == "0" || lowered == "false" || lowered == "no" || lowered == "off") {
        return false;
    }

    return default_value;
}

/// Splits `from>to`, returning false when the value is malformed.
inline bool ParseRule(std::string_view value, bool suffix, Rule& out) {
    const std::size_t separator = value.find('>');
    if (separator == std::string_view::npos) {
        return false;
    }

    std::string_view from = Trim(value.substr(0, separator));
    std::string_view to = Trim(value.substr(separator + 1));

    // A leading dot is accepted for convenience, the matching code does not need it
    while (!from.empty() && from.front() == '.') {
        from.remove_prefix(1);
    }
    while (!to.empty() && to.front() == '.') {
        to.remove_prefix(1);
    }

    if (from.empty() || to.empty()) {
        return false;
    }

    out = Rule{
        .pattern = Configuration::Lowercase(from),
        .replacement = std::string{to},
        .suffix = suffix,
    };

    return true;
}

} // namespace Detail

/// Parses the `key=value` configuration Folium writes to `pretendo-network.ini`.
///
/// Supported keys:
///   enabled=0|1                master switch
///   account_server=<url>       Pretendo account (NASC compatible) server, informational
///   nasc_server=<url>          Pretendo NASC server, informational
///   redirect=<from>><to>       rewrite an exact hostname
///   suffix=<from>><to>         rewrite a hostname and all of its subdomains
///
/// Unknown keys and malformed values are ignored so that the app can add settings without having to
/// keep the core in lockstep.
inline Configuration ParseConfiguration(std::string_view contents) {
    Configuration configuration;

    while (!contents.empty()) {
        const std::size_t newline = contents.find('\n');
        std::string_view line = contents.substr(0, newline);
        contents = newline == std::string_view::npos ? std::string_view{}
                                                     : contents.substr(newline + 1);

        line = Detail::Trim(line);
        if (line.empty() || line.front() == '#' || line.front() == ';' || line.front() == '[') {
            continue;
        }

        const std::size_t separator = line.find('=');
        if (separator == std::string_view::npos) {
            continue;
        }

        const std::string key = Configuration::Lowercase(Detail::Trim(line.substr(0, separator)));
        const std::string_view value = Detail::Trim(line.substr(separator + 1));

        if (key == "enabled") {
            configuration.enabled = Detail::ParseBoolean(value, configuration.enabled);
        } else if (key == "account_server") {
            configuration.account_server = std::string{value};
        } else if (key == "nasc_server") {
            configuration.nasc_server = std::string{value};
        } else if (key == "redirect" || key == "suffix") {
            Rule rule;
            if (Detail::ParseRule(value, key == "suffix", rule)) {
                configuration.rules.push_back(std::move(rule));
            }
        }
    }

    // Derive what we can when the app only configured the servers
    if (configuration.enabled) {
        const auto add_exact = [&configuration](std::string_view from, std::string_view url) {
            const std::string to = HostOf(url);
            if (to.empty()) {
                return;
            }

            for (const Rule& rule : configuration.rules) {
                if (!rule.suffix && rule.pattern == std::string{from}) {
                    return;
                }
            }

            configuration.rules.push_back(Rule{
                .pattern = std::string{from},
                .replacement = to,
                .suffix = false,
            });
        };

        add_exact("account.nintendo.net", configuration.account_server);
        add_exact("nasc.nintendowifi.net", configuration.nasc_server);
    }

    return configuration;
}

} // namespace Cytrus::Pretendo
