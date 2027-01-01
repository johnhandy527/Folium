# Pretendo Network support (Nintendo 3DS)

[Pretendo Network](https://pretendo.network) is a community-run replacement for Nintendo Network,
which Nintendo shut down. This document describes what Folium does to support it on the emulated
Nintendo 3DS, what you need, and — just as important — what it does not do.

> **Status: unverified.** Everything below is written against Cytrus sources and Pretendo's own
> documentation, but Folium has never been built or run in an environment with a 3DS core available,
> and no connection to a live Pretendo deployment has been attempted. Treat this as a starting point
> that needs testing on a device, not as a finished feature.

## How Pretendo works, and why an emulator is different

On a real console, Pretendo is installed with **Nimbus**, together with Luma3DS. Nimbus applies IPS
patches to the system modules so that they stop talking to Nintendo and start talking to Pretendo:

| Module | Title ID | What the patch changes |
| --- | --- | --- |
| ACT (account/NNID) | `0004013000003802` | `account.nintendo.net` → `account.pretendo.cc` |
| FRD (friends/NASC) | `0004013000003202` | NASC endpoint → `nasc.pretendo.cc` |
| HTTP | `0004013000002902` | every `nintendo.net`, `nintendowifi.net`, `pokemon-gl.com` host → `pretendo.cc` |
| SOC | `0004013000002E02` | `nncs1/nncs2.app.nintendowifi.net` → `*.app.pretendo.cc` |
| SSL | `0004013000002F02` | certificate checks, adds `juxt-prod.pem` |
| ACT/Miiverse | `000400300000BC02/BD02/BE02` | Miiverse → Juxtaposition |

An emulator has no firmware patching layer, so the same effect has to be reproduced inside the core.
Cytrus already has two hooks that make most of this possible without touching the emulated software:

1. **`http:C` URL replacement rules.** The HLE HTTP service rewrites the host of every request it
   performs using the rules stored in `<user directory>/sysdata/http_hle_replace_rules.txt`, which is
   read when the emulated system boots. That is the exact counterpart of Pretendo's HTTP IPS patch.
2. **"Required Online LLE Modules".** This setting loads the real ACT, BOSS, CECD, FRD and NIM system
   modules. Those are the modules that talk to the account server, and they are what Pretendo actually
   replaces.

What is left over — hostnames that games resolve themselves instead of going through `http:C` — is
handled by the optional core patch in [`Tools/cytrus-pretendo`](Tools/cytrus-pretendo).

## Requirements

* A Nintendo 3DS/2DS **you own**, so you can supply its console-unique files:
  `SecureInfo_A`, `LocalFriendCodeSeed_B`, `otp.bin`/`ctcert` and the shared `aes_keys.txt`. Folium
  never ships or downloads these, and neither does Pretendo — you have to dump them yourself.
* A NAND image with the account, friends, HTTP and SSL system titles installed, so the LLE modules
  can actually be loaded. Without them the emulated system has no account services at all.
* A **Pretendo Network ID (PNID)**. PNIDs are separate accounts: existing Nintendo Network IDs cannot
  be migrated, and Pretendo's own documentation asks you to create a new one.
* Network access from the device running Folium.

## Enabling Pretendo in Folium

`Settings → Nintendo 3DS → Core`:

| Setting | Default | What it does |
| --- | --- | --- |
| **Pretendo Network** | off | Turns on the URL replacement rules and the LLE modules needed for online play |
| **Required Online LLE Modules** | off | Loaded automatically when Pretendo is enabled |

`Settings → Nintendo 3DS → Web/API`:

| Setting | Default | What it does |
| --- | --- | --- |
| **Account Server** | `https://account.pretendo.cc/v1/api/` | Point it somewhere else to use a self-hosted [Pretendo account server](https://github.com/PretendoNetwork/account) |
| **NASC Server** | `https://nasc.pretendo.cc/ac/` | Same, for NASC |
| **Redirect Socket Hostnames** | on | Also rewrites hosts resolved through `soc:U`; requires the core patch below |
| **Web API URL** | empty | Unrelated to Pretendo, kept from the existing settings screen |

Changing any of these writes two files into Folium's Cytrus directory
(`Documents/Cytrus/system_data/`, also `sysdata/` when that is the directory the core uses):

* `http_hle_replace_rules.txt` — the rules Cytrus applies to HTTP requests. Existing rules registered
  by the emulated software are preserved; Pretendo's rules are merged in and removed again when you
  turn Pretendo off.
* `pretendo-network.ini` — read by the optional core patch. Harmless when the patch is not applied.

**The emulated system has to be restarted** for changed rules to be picked up.

## What works, what does not

Honest expectations, based on what Pretendo supports today:

* ✅ Account/NASC requests made through `http:C` are pointed at Pretendo. This is the same mechanism
  Pretendo's own HTTP IPS patch uses.
* ✅ The LLE modules Pretendo relies on are loaded, and the account server is configurable.
* ⚠️ **Games that use NEX** (`*.app.nintendowifi.net`) are not proven to work. The hostnames are
  rewritten, but whether the emulated SSL/NEX stack completes a handshake with Pretendo's servers is
  untested.
* ❌ **No PNID linking UI.** Folium cannot create or link a Pretendo account; the emulated system will
  ask for one, which requires Pretendo's account flow to work end to end.
* ❌ **No Nimbus.** Pretendo's supported emulator (Azahar) is set up by installing Nimbus *inside* the
  emulator and letting it patch the system titles in the emulated NAND. Folium's Cytrus build does not
  expose CIA installation to the app, so that path is not available yet. If you have a patched NAND
  from elsewhere, you can point Folium's `nand` folder at it, in which case the files here are
  redundant but harmless.
* ❌ **No eShop, no Miiverse**, and no Nintendo Network ID migration.
* ❌ **Not supported by Pretendo.** Pretendo supports Azahar and Cemu; Citra-derived emulators are
  explicitly unsupported, and Folium will not get help from them if something breaks.

Nothing here downloads or distributes console-unique files, and Pretendo's own terms apply to the
service.

## The optional core patch

`Tools/cytrus-pretendo/pretendo.patch` adds hostname rewriting to `soc:U`, so that hostnames resolved
directly by games and by the online system modules are redirected too — the counterpart of Pretendo's
SOC IPS patch. See [`Tools/cytrus-pretendo/README.md`](Tools/cytrus-pretendo/README.md) for how to
apply it and run its tests.

Without the patch, Folium works exactly as described above; the setting is simply a no-op.

## Verification status

What has actually been checked for this feature:

* The redirect logic (`pretendo.h`) is unit tested: `cd Tools/cytrus-pretendo && make test`.
* The patch applies cleanly to Cytrus `6f4205a` (`git apply --check`).
* The configuration file Folium writes is parsed by that logic (the format is asserted in the tests).

What has **not** been checked:

* Any Swift file in this repository was compiled. There is no Xcode toolchain here, so `Pretendo.swift`,
  the re-enabled `CytrusSettings.swift` and the `SceneDelegate`/`SettingsController` changes are
  reviewed by hand only.
* The patched Cytrus core was not built, and no request was ever made to a Pretendo server.
* Pretendo's endpoints, and the behaviour of the emulated account system, may have changed since this
  was written.
