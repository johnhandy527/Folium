// Copyright 2026 Folium contributors
// Licensed under GPLv3 or any later version
// Refer to the LICENSE.txt file included.

// Unit tests for the pure half of the Pretendo Network redirect (`pretendo.h`).
//
// Build and run with `make test` from this directory.

#include <cstdio>
#include <string>
#include <vector>

#include "pretendo.h"

namespace {

int failures = 0;

void Expect(const std::string& actual, const std::string& expected, const char* what) {
    if (actual == expected) {
        std::printf("  ok    %s -> %s\n", what, actual.c_str());
        return;
    }

    std::printf("  FAIL  %s -> \"%s\", expected \"%s\"\n", what, actual.c_str(), expected.c_str());
    ++failures;
}

void ExpectTrue(bool value, const char* what) {
    if (value) {
        std::printf("  ok    %s\n", what);
        return;
    }

    std::printf("  FAIL  %s\n", what);
    ++failures;
}

/// The exact contents `Pretendo.writeCoreConfiguration` writes when Pretendo is enabled with the
/// default servers (see `Folium/Structures/Pretendo.swift`), keeping the two in sync.
constexpr const char* kFoliumConfiguration = R"(# Written by Folium. Read by the optional Tools/cytrus-pretendo core patch.
enabled=1
account_server=https://account.pretendo.cc/v1/api/
nasc_server=https://nasc.pretendo.cc/ac/
redirect=account.nintendo.net>account.pretendo.cc
redirect=nasc.nintendowifi.net>nasc.pretendo.cc
redirect=nncs1.app.nintendowifi.net>nncs1.app.pretendo.cc
redirect=nncs2.app.nintendowifi.net>nncs2.app.pretendo.cc
redirect=discovery.olv.nintendo.net>discovery.olv.pretendo.cc
suffix=nintendo.net>pretendo.cc
suffix=nintendowifi.net>pretendo.cc
suffix=pokemon-gl.com>pretendo.cc
)";

void TestFoliumConfiguration() {
    std::printf("Folium's default configuration\n");

    const auto configuration = Cytrus::Pretendo::ParseConfiguration(kFoliumConfiguration);

    ExpectTrue(configuration.enabled, "enabled");
    ExpectTrue(!configuration.Empty(), "not empty");
    Expect(configuration.Redirect("account.nintendo.net"), "account.pretendo.cc",
           "account.nintendo.net");
    Expect(configuration.Redirect("nasc.nintendowifi.net"), "nasc.pretendo.cc",
           "nasc.nintendowifi.net");
    Expect(configuration.Redirect("nncs1.app.nintendowifi.net"), "nncs1.app.pretendo.cc",
           "nncs1.app.nintendowifi.net");
    Expect(configuration.Redirect("nncs2.app.nintendowifi.net"), "nncs2.app.pretendo.cc",
           "nncs2.app.nintendowifi.net");
    Expect(configuration.Redirect("discovery.olv.nintendo.net"), "discovery.olv.pretendo.cc",
           "discovery.olv.nintendo.net");

    // Covered by the suffix rules, exactly like Pretendo's HTTP IPS patch
    Expect(configuration.Redirect("conntest.nintendowifi.net"), "conntest.pretendo.cc",
           "conntest.nintendowifi.net (suffix)");
    Expect(configuration.Redirect("nintendo.net"), "pretendo.cc", "nintendo.net (suffix)");
    Expect(configuration.Redirect("gonintendo.net"), "gonintendo.net",
           "gonintendo.net is not *.nintendo.net");
    Expect(configuration.Redirect("pokemon-gl.com"), "pretendo.cc", "pokemon-gl.com (suffix)");

    // Untouched hosts
    Expect(configuration.Redirect("nintendo.com"), "nintendo.com", "nintendo.com");
    Expect(configuration.Redirect("example.com"), "example.com", "example.com");
    Expect(configuration.Redirect(""), "", "empty hostname");
}

void TestDisabled() {
    std::printf("Disabled configuration\n");

    const auto configuration = Cytrus::Pretendo::ParseConfiguration(R"(
enabled=0
redirect=account.nintendo.net>127.0.0.1
)");

    ExpectTrue(!configuration.enabled, "disabled");
    ExpectTrue(configuration.Empty(), "empty because disabled");
    Expect(configuration.Redirect("account.nintendo.net"), "account.nintendo.net",
           "no redirection while disabled");
}

void TestDerivedRules() {
    std::printf("Rules derived from the configured servers\n");

    const auto configuration = Cytrus::Pretendo::ParseConfiguration(R"(
# a self-hosted deployment
enabled=yes
account_server=https://account.example.test:8443/v1/api/
nasc_server=192.168.1.10/ac/
)");

    ExpectTrue(configuration.enabled, "enabled");
    Expect(configuration.Redirect("account.nintendo.net"), "account.example.test",
           "derived account rule");
    Expect(configuration.Redirect("nasc.nintendowifi.net"), "192.168.1.10",
           "derived NASC rule (bare host)");
    Expect(configuration.Redirect("nintendo.net"), "nintendo.net",
           "no suffix rules without explicit suffix lines");
}

void TestParsingEdgeCases() {
    std::printf("Parsing edge cases\n");

    // Explicit rules win over derived ones, comments and unknown keys are ignored, and a leading dot
    // in a suffix is accepted
    const auto configuration = Cytrus::Pretendo::ParseConfiguration(R"(
[pretendo]
enabled=TRUE
account_server=https://ignored.example/v1/api/
redirect = .account.nintendo.net > custom.example
suffix=.nintendowifi.net>pretendo.cc
unknown_key=whatever
malformed redirect line
)");

    ExpectTrue(configuration.enabled, "enabled accepts TRUE");
    Expect(configuration.Redirect("account.nintendo.net"), "custom.example",
           "explicit redirect wins over derived");
    Expect(configuration.Redirect("nasc.nintendowifi.net"), "nasc.pretendo.cc",
           "suffix with a leading dot");
    Expect(configuration.Redirect("nintendowifi.net"), "pretendo.cc", "bare suffix host");
}

void TestHostParsing() {
    std::printf("URL host parsing\n");

    Expect(Cytrus::Pretendo::HostOf("https://account.pretendo.cc/v1/api/"),
           "account.pretendo.cc", "https URL");
    Expect(Cytrus::Pretendo::HostOf("http://192.168.1.10:8080/ac/"), "192.168.1.10", "host and port");
    Expect(Cytrus::Pretendo::HostOf("account.pretendo.cc"), "account.pretendo.cc",
           "bare host without a scheme");
    Expect(Cytrus::Pretendo::HostOf(""), "", "empty URL");
}

} // namespace

int main() {
    TestFoliumConfiguration();
    TestDisabled();
    TestDerivedRules();
    TestParsingEdgeCases();
    TestHostParsing();

    if (failures == 0) {
        std::printf("\nAll Pretendo Network redirect tests passed\n");
        return 0;
    }

    std::printf("\n%d Pretendo Network redirect test(s) failed\n", failures);
    return 1;
}
