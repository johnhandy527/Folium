// Copyright 2026 Folium contributors
// Licensed under GPLv3 or any later version
// Refer to the LICENSE.txt file included.

// Emulator side of the Pretendo Network hostname redirection.
//
// Reads the configuration Folium writes to `<sysdata>/pretendo-network.ini` (also accepted directly
// in the user directory) and rewrites hostnames before they reach the host resolver. This is the
// `soc:U` counterpart of what Pretendo's IPS patches do inside the real SOC, HTTP, ACT, FRD and SSL
// system modules.
//
// Header only on purpose: the Cytrus build system does not need any new translation units, so the
// patch is limited to dropping two headers in and adding three lines to `soc_u.cpp`.

#pragma once

#include <chrono>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

#include "common/file_util.h"
#include "common/logging/log.h"
#include "cytrus/pretendo.h"

namespace Cytrus::Pretendo {

/// Candidate configuration paths, in priority order.
inline std::vector<std::string> ConfigurationCandidates() {
    const std::string sysdata =
        FileUtil::GetUserPath(FileUtil::UserPath::SysDataDir) + "/pretendo-network.ini";
    const std::string userdir =
        FileUtil::GetUserPath(FileUtil::UserPath::UserDir) + "/pretendo-network.ini";

    return {sysdata, userdir};
}

/// Reads the first configuration file that exists, returning an empty configuration otherwise.
inline Configuration LoadConfiguration() {
    for (const std::string& path : ConfigurationCandidates()) {
        std::ifstream file{path};
        if (!file.is_open()) {
            continue;
        }

        std::stringstream buffer;
        buffer << file.rdbuf();

        return ParseConfiguration(buffer.str());
    }

    return Configuration{};
}

/// Returns the configuration, reloading it when the file changed.
///
/// `soc:U` asks for a hostname on every DNS lookup, so the timestamp check is throttled: a settings
/// change is still picked up without restarting the emulator, and lookups stay cheap.
inline const Configuration& CurrentConfiguration() {
    static Configuration configuration;
    static std::chrono::steady_clock::time_point last_check{};
    static bool loaded = false;

    const auto now = std::chrono::steady_clock::now();
    if (loaded && now - last_check < std::chrono::seconds{1}) {
        return configuration;
    }

    last_check = now;
    loaded = true;

    Configuration reloaded = LoadConfiguration();
    if (reloaded.enabled != configuration.enabled || reloaded.rules.size() != configuration.rules.size()) {
        LOG_INFO(Service_SOC, "Pretendo Network redirection: {} ({} rules)",
                 reloaded.enabled ? "enabled" : "disabled", reloaded.rules.size());

        if (reloaded.enabled && reloaded.rules.empty()) {
            LOG_WARNING(Service_SOC,
                        "Pretendo Network is enabled but no hostname rules were found, expected "
                        "pretendo-network.ini in {} or {}",
                        ConfigurationCandidates()[0], ConfigurationCandidates()[1]);
        }
    }

    configuration = std::move(reloaded);
    return configuration;
}

/// The hostname to resolve for `hostname`, honouring the Pretendo Network configuration.
inline std::string RedirectHostname(std::string_view hostname) {
    const Configuration& configuration = CurrentConfiguration();
    if (configuration.Empty()) {
        return std::string{hostname};
    }

    std::string redirected = configuration.Redirect(hostname);
    if (redirected != hostname) {
        LOG_DEBUG(Service_SOC, "Pretendo Network redirected \"{}\" to \"{}\"", hostname, redirected);
    }

    return redirected;
}

} // namespace Cytrus::Pretendo
