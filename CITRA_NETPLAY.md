# Citra link play for the Nintendo 3DS (local multiplayer over the internet)

Folium has two ways to play a 3DS game with somebody else:

| | How it works | Who runs the game | Cost |
| --- | --- | --- | --- |
| **Streaming** ([MULTIPLAYER.md](MULTIPLAYER.md)) | The host streams both screens, the guest streams input back | Host only | ~12 fps of JPEG per player, works for any game |
| **Link play** (this document) | Both devices emulate the game, only the emulated local wireless traffic is forwarded | Both | Real link play, needs the same game on both sides |

Link play is the one that behaves like two 3DSes in the same room: the game itself thinks it is
connected to another console, so download play, local races and local co-op work as they would on
hardware.

> **Status: unverified.** The bridge code, the room browser and the UI were all written against
> Cytrus sources, but this repository has no toolchain for the Cytrus core, so nothing here has been
> built, and no two devices have ever been linked. Treat it as a starting point.

## How it works

Cytrus contains Citra's multiplayer stack, and its `nwm::UDS` (local wireless) implementation already
exchanges its WiFi packets through it:

```
game → nwm:UDS (HLE) → Network::GetRoomMember()->SendWifiPacket() → ENet room → other emulators
```

`Network::Init()` is already called when the core loads a game, so the only thing missing is a way to
create and join a room from the app. That is what [`Tools/cytrus-netplay/netplay.patch`](Tools/cytrus-netplay)
adds: create/destroy a room, join/leave a room, and report the room state back to Swift.

Rooms are announced to, and listed from, the **Web API** the 3DS settings already have
(`Settings → Nintendo 3DS → Web/API → Web API URL`, `cytrus.webAPIURL`):

* the core announces a hosted room with `POST /lobby` and keeps it updated, via
  `Network::AnnounceMultiplayerSession` (this needs `ENABLE_WEB_SERVICE` in the Cytrus build);
* Folium lists rooms with `GET /lobby`, whose `{"rooms": [...]}` response is the one Citra's lobby
  uses, so any Citra compatible lobby works.

Every player in the room has to run the same game, and the host's port (`24872` by default) has to be
reachable from the internet. There is no NAT traversal: use port forwarding, or fall back to the
streaming mode.

## Enabling it

1. Apply the core patch and rebuild the Cytrus framework:

   ```sh
   cd Cytrus
   git apply /path/to/Folium/Tools/cytrus-netplay/netplay.patch
   ```

   See [`Tools/cytrus-netplay/README.md`](Tools/cytrus-netplay/README.md) for what it changes and how
   its tests run.

2. Add the `CYTRUS_NETPLAY` compilation condition to the app target, so the bridge calls compile:

   *Xcode → app target → Build Settings → Swift Compiler - Custom Flags → Active Compilation
   Conditions*, add `CYTRUS_NETPLAY` (for both Debug and Release), or add it to
   `SWIFT_ACTIVE_COMPILATION_CONDITIONS` in `project.pbxproj`.

   It is deliberately **off** in this repository: without the patch the bridge functions do not exist,
   and the app would not compile. With the flag off, the app builds everywhere and the multiplayer
   menu shows *Link Play (3DS) → Not available in this build*.

3. Set a Web API URL in the 3DS settings if you want rooms to be listed. Without one, hosting still
   works and players can join by address.

## Using it

Open a 3DS game, then use the multiplayer button in the library toolbar:

* **Link Play (3DS) → Host a Room…** creates a room on the default port, joins it, and (when a Web
  API is set) announces it. The footer shows the port to forward, the sheet lists everyone in the
  room.
* **Open Rooms…** lists the rooms the lobby knows about. Pick one to join, with the room password if
  it has one.
* **Join by Address…** joins `ip:port` directly, for when the lobby is unavailable.
* **Lobby…** changes the Web API URL, the same setting the 3DS settings screen writes.

While a room is active the streaming options are hidden, because both modes would fight over the
same screens and input.

## Verification status

What has been checked:

* `Tools/cytrus-netplay/netplay.patch` applies cleanly to Cytrus `6f4205a`, on its own and together
  with `Tools/cytrus-pretendo/pretendo.patch`.
* The bridge additions are compiled and executed on the host by
  `Tools/cytrus-netplay/syntax_check/test.sh`, against stand-ins that mirror the Cytrus signatures
  they call: create → host joined → players listed → destroy → join → leave, plus the "no game
  loaded" error path.

What has **not** been checked:

* No Swift file was compiled, and the patched Cytrus core was never built.
* No room has ever been announced, listed or joined, and no UDS packet has crossed a room.
* The `GET /lobby` schema is taken from Cytrus' own `RoomJson` client; a lobby that deviates from it
  would need the decoding in `CitraNetplayRoom` adjusted.

## Limitations

* **Same game, same region, without an update** on both devices. UDS packets are only meaningful to
  the same build of the same title.
* **No NAT traversal.** ENet uses UDP: the host needs an open/forwarded port (`24872` by default) or
  both players need to be on the same VPN (Tailscale, WireGuard, …).
* **No lobby is hosted by the project.** A Citra compatible Web API has to be provided; joining by
  address works without one.
* **Savestates are disabled while a room is active** — `savestate.cpp` refuses to save or load while
  in a network room, the same as Citra.
* **Not official.** Pretendo, Citra and Azahar are unrelated to this; nothing here is endorsed. The
  netplay code it exposes is Citra's, under the GPLv2.
* **Built against one snapshot.** The patch targets Cytrus `6f4205a`. `git apply --3way` if your
  submodule has moved on.
