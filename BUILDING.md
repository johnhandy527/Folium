# Building Folium for iOS

An `.ipa` is an iOS app bundle, so building one needs the Apple toolchain: **Xcode on macOS**, the
iOS SDK, and — for an installable app — an Apple Developer certificate and provisioning profile.
None of that exists on Linux, which is why the archive attached to any given commit has to be
produced on a Mac (yours or a CI runner).

This document lists what a build needs, then walks through it. `Tools/build-ipa.sh` automates the
whole thing.

## What a build needs

| Requirement | Why |
| --- | --- |
| macOS with Xcode 16 or newer | `xcodebuild`, the iOS SDK, `actool`, the Swift toolchain |
| This repository, checked out with all submodules | The 12 emulator cores live in submodules, and their sources are compiled into the app |
| `../SharedDependencies` and `../AntiqueKit` next to the repository | The project references both as local Swift packages (`XCLocalSwiftPackageReference`, `relativePath = ../…`) |
| The `externals/*/build/*.xcodeproj` projects | Cemu, Ludara (yuzu), PPSSPP, RPCS3 and Vita3K are pulled in as sub-projects; those build projects are produced inside their submodules |
| A signing identity | Only needed for an app that can be installed as is, see [Signing](#signing) |

The folder structure the project expects:

```
some-folder/
├── Folium/               ← this repository
├── SharedDependencies/   ← github.com/folium-app/SharedDependencies
└── AntiqueKit/           ← github.com/jarrodnorwell/AntiqueKit
```

```sh
git clone https://github.com/johnhandy527/Folium
git clone https://github.com/folium-app/SharedDependencies
git clone https://github.com/jarrodnorwell/AntiqueKit
cd Folium
git submodule update --init --recursive
```

The app links 12 static libraries built by targets inside `Folium.xcodeproj`
(`Cherry`, `Cytrus`, `Durian`, `Grape`, `Guava`, `Kiwi`, `Lychee`, `Mandarine`, `Mango`, `MesenCE`,
`Plum`, `Tomato`), plus the frameworks of the five externals through sub-project references:

```
libCytrus.a  libCherry.a  libDurian.a  libGrape.a  libGuava.a  libKiwi.a
libLychee.a  libMandarine.a  libMango.a  libMesenCE.a  libPlum.a  libTomato.a
Vita3K, PPSSPPKit, RPCS3-iOS, CemuCore, yuzu  (externals/*/build/*.xcodeproj)
```

If any of those is missing, the build fails in the *Link Binary With Libraries* step before anything
of Folium itself is compiled.

### The externals

The five sub-project references point at build products that **each fork generates with its own
tooling** — they are not committed anywhere, so they have to be produced once per checkout:

| Submodule | Repository | Project the app links | Documented in that repo |
| --- | --- | --- | --- |
| `externals/Cemu` | `jarrodnorwell/cemu` | `build/CemuCore.xcodeproj` | `BUILD.md` |
| `externals/Ludara` | `ludara-emu/Ludara` | `build/yuzu.xcodeproj` | — |
| `externals/PPSSPP` | `jarrodnorwell/ppsspp` | `PPSSPPKit/build/PPSSPPKit.xcodeproj` | `PPSSPPKit/generate.sh` (and `fetch_submodules.sh` for its own submodules) |
| `externals/RPCS3` | `jarrodnorwell/rpcs3` | `build/RPCS3-iOS.xcodeproj` | `BUILDING.md` |
| `externals/Vion` | `vion-app-org/Vion` (`apple-os-metal`) | `build/Vita3K.xcodeproj` | `building.md` |

There is no single command that produces all of them: each fork has its own CMake invocations or
scripts. `Tools/build-ipa.sh --dry-run` reports which ones are still missing, so it is worth running
it after every `git submodule update`.

### Continuous integration

This repository has no CI configuration. A build job would need, at minimum:

1. a `macos-15` runner with Xcode,
2. `git submodule update --init --recursive`, plus the two sibling packages cloned next to the
   workspace,
3. the externals above generated, which is the slow and fragile part (five emulator cores, two of
   them C++ projects that take a long time to compile),
4. `Tools/build-ipa.sh` (unsigned), and signing secrets if a signed IPA is wanted.

Steps 1–2 and 4 are mechanical; step 3 is the reason this has not been wired up yet.

## Building

```sh
# Preflight only: reports every missing piece and runs no build
Tools/build-ipa.sh --dry-run

# Unsigned IPA, for sideloading tools (AltStore, Sideloadly, …) that re-sign it
Tools/build-ipa.sh

# Signed IPA for your own devices
Tools/build-ipa.sh --team ABCDE12345 --method development

# App Store / TestFlight upload package
Tools/build-ipa.sh --team ABCDE12345 --method app-store
```

Output lands in `build/ipa/`:

* `Folium-unsigned.ipa` — `Payload/Folium.app`, no signature
* `Folium.ipa` — exported by `xcodebuild -exportArchive` and signed

The script archives with:

```sh
xcodebuild -project Folium.xcodeproj -scheme Folium -configuration Release \
           -destination 'generic/platform=iOS' -archivePath build/ipa/Folium.xcarchive \
           archive
```

Useful options:

| Option | Meaning |
| --- | --- |
| `--configuration Debug` | build the debug configuration instead of release |
| `--output DIR` | put the artifacts somewhere else |
| `--team ID` | set `DEVELOPMENT_TEAM`; otherwise your Xcode account's default is used |
| `--method app-store\|ad-hoc\|development\|enterprise` | `-exportArchive` method, signing only |
| `--bundle-id ID` | override `PRODUCT_BUNDLE_IDENTIFIER` (`com.antique.Folium-iOS` by default) |
| `--netplay` | add the `CYTRUS_NETPLAY` compilation condition, see [Citra link play](CITRA_NETPLAY.md) |
| `--no-submodules` | skip `git submodule update --init --recursive` |
| `--dry-run` | run every check, print the commands, build nothing |

## Signing

An IPA that iOS will install has to be signed:

* **Free/personal team** — installs on your own devices for 7 days, `--method development`.
* **Paid team** — `--method ad-hoc` for registered devices, `app-store` for TestFlight/App Store.
* **No team** — build unsigned with the default invocation and let a sideloading tool re-sign it. This
  is also the only option on a CI runner without certificates, and the App Store will not accept it.

The project has no team set, so pass `--team`, or let Xcode pick it up from your account
(`Xcode → Settings → Accounts`).

## Expected build failures

These are properties of the tree, not of your setup:

1. **The app has never been compiled in this repository's history.** Every change in the branch that
   introduced the 3DS settings screen, Pretendo support and Citra link play was reviewed by hand
   only; there is no CI and no Mac in the environment it was written in. Expect to fix fallout in
   `Folium/Structures/Pretendo.swift`, the re-enabled `CytrusSettings.swift`, and the `#if
   CYTRUS_NETPLAY` blocks.
2. **`CYTRUS_NETPLAY` is off by default.** With the flag off nothing from `CitraNetplay.swift` or
   `CytrusNetplayController.swift` is compiled, so link play needs both the Cytrus patch and
   `--netplay`. Without either, the app builds and the menu entry says "Not available in this build".
3. **Pretendo's core patch is optional too.** `Tools/cytrus-pretendo/pretendo.patch` changes the
   Cytrus core; the app calls no new symbols for it, so it builds either way.
4. **Submodule revisions are pinned** (`git submodule status`), and five of them project external
   build projects. If a submodule moved, `externals/*/build/*.xcodeproj` may not exist yet and the
   preflight check will tell you.

## Why this cannot be done in the sandbox

The environment this repository is being worked on in is Linux without any Apple toolchain:

```
$ uname -s                     → Linux
$ xcodebuild -version          → command not found
$ swiftc --version             → command not found
$ ls /Applications             → empty
```

There is no iOS SDK, no `codesign`, no `actool`, and no way to produce a Mach-O binary for arm64
iOS, let alone a signed bundle. The `Dependencies/` folder only carries the prebuilt xcframeworks
(Boost, FFmpeg, MoltenVK, SDL3); everything else that goes into the app is compiled at build time.

So: run `Tools/build-ipa.sh` on a Mac, or point a macOS CI runner at it — `BUILDING.md` and the
script are written to make that a single command.
