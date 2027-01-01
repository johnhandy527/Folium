# Folium
Folium is a beautifully designed, high performing multi-system emulation app bringing retro console and handheld gaming to Apple devices

## Multiplayer

Folium can link devices on the same Wi-Fi or over the internet with a room code. See [MULTIPLAYER.md](MULTIPLAYER.md) for how it works, and [Tools/folium-relay](Tools/folium-relay) for the relay you can self host.

Nintendo 3DS games have a second option: [Citra link play](CITRA_NETPLAY.md) forwards the emulated local wireless traffic between devices, so both of them run the game and it behaves like two consoles in the same room. It needs the optional [Tools/cytrus-netplay](Tools/cytrus-netplay) core patch.

## Pretendo Network

The Nintendo 3DS core can point its account and authentication servers at [Pretendo Network](https://pretendo.network), the community replacement for Nintendo Network. See [PRETENDO.md](PRETENDO.md) for what is supported, what is not, and the optional [Tools/cytrus-pretendo](Tools/cytrus-pretendo) core patch.

## Building

Folium needs Xcode on macOS, the sibling `SharedDependencies` and `AntiqueKit` packages, all submodules and the externals' generated projects. See [BUILDING.md](BUILDING.md) for the full list and `Tools/build-ipa.sh` for the one command that does it.
