# Multiplayer

Folium can link two (or more) devices so people can play together, either on the
same Wi-Fi network or from opposite sides of the internet.

| Transport | Discovery | Works across the internet | Needs a server |
| --- | --- | --- | --- |
| Nearby | MultipeerConnectivity / Bonjour (`_foliumlink._tcp`) | No | No |
| Internet | Six character room code through the Folium relay | Yes | Yes, tiny and self hostable |

## How it works

```
┌────────────┐   P2P.Packet    ┌──────────────────┐   P2P.Packet   ┌────────────┐
│ Folium     │ ──────────────► │ LinkManager      │ ◄───────────── │ Folium     │
│ host       │  input / video  │  • nearby (MC)   │                │ guest      │
│ (runs core)│ ◄────────────── │  • internet      │ ─────────────► │ (controls) │
└────────────┘                 └────────┬─────────┘                └────────────┘
                                        │ LinkProtocol frames
                                        ▼
                              ┌────────────────────┐
                              │ Tools/folium-relay │
                              │  rooms + fan out   │
                              └────────────────────┘
```

The host always runs the emulation. A guest receives screen frames and sends
input back; it never runs a core of its own. Everything that crosses the link is
a `P2P.Packet` (see `Folium/Structures/PeerToPeer.swift`):

| Payload | Direction | Notes |
| --- | --- | --- |
| `.prepare(system)` | host → guest | tells the guest which controls to show |
| `.frame(system)` | host → guest | JPEG of the host screen |
| `.button(system)` | guest → host | face, d-pad, shoulder, start and select |
| `.thumbstick(system)` | guest → host | 3DS circle pad and C-stick |
| `.touch(system)` | guest → host | 3DS bottom screen taps, normalised 0…1 |

Frames are rate limited per transport (30 fps nearby, 12 fps over the internet)
and dropped rather than queued, so a bad connection causes hitching instead of
input lag. Input packets are never dropped.

## Playing over the internet

1. Run a relay somewhere both players can reach:

   ```sh
   cd Tools/folium-relay
   PORT=7777 node relay.js
   ```

   Anything that can run Node 18+ works: a small VPS, Fly.io, Railway, Render, a
   NAS, or a Raspberry Pi with a port forward. See
   [`Tools/folium-relay/README.md`](Tools/folium-relay/README.md).

2. In Folium, tap the network button in the Games tab → **Internet** →
   **Host with Room Code**. The first time you will be asked for the relay
   address (`relay.example.com:7777`); it is remembered afterwards.

3. Share the six character room code the host is shown.

4. The other player taps network → **Internet** → **Join with Code…**, enters the
   relay address (only once) and the code.

5. The host starts a game. The guest is switched to the matching controls
   automatically.

Players on the same Wi-Fi can skip the relay entirely with **Nearby → Host /
Join**.

## 3DS specifics

* 3DS local wireless has a **second mode**: Citra link play. Cytrus contains
  Citra's network rooms and its `nwm::UDS` implementation already exchanges the
  emulated wireless packets through them, so both devices can run the game and
  the game itself sees another console. That needs the core patch in
  [Tools/cytrus-netplay](Tools/cytrus-netplay); see [CITRA_NETPLAY.md](CITRA_NETPLAY.md).
  The streaming mode below stays available for everything that link play cannot
  do (different games, no reachable port, games without local play).
* What Folium does instead is the same thing it does for the other systems: the
  host runs the 3DS game and streams both screens, the guest plays with on-screen
  controls. That means it works for games that support more than one player on a
  single system, and gives the guest the circle pad, C-stick, shoulders and touch
  screen.
* Cytrus renders directly into a `CAMetalLayer` and exposes no frame callback, so
  the two screens are captured with ReplayKit (`ScreenStreamer`) and cropped to
  the emulated screens before being encoded as JPEG.

## Adding another system

`LinkManager` is the only thing gameplay code talks to, so a new system needs:

1. A payload in `P2P` if it has input the existing types do not cover.
2. `send(...)` / `receive(...)` implementations in `ScreensController` (frames
   and buttons already work for anything that reports a `System`).
3. A `…MPController` for the guest, and a case in
   `GamesController.prepareGuestControls(for:)`.

## Relay protocol

Both directions are a four byte big endian length prefix followed by a UTF-8
JSON body (`Folium/Structures/Networking/LinkProtocol.swift`):

```json
{ "kind": "host" }
{ "kind": "hosted", "room": "K7M2QP", "peers": 1 }
{ "kind": "join", "room": "K7M2QP" }
{ "kind": "joined", "room": "K7M2QP", "peers": 2 }
{ "kind": "data", "payload": "<base64 of P2P.Packet>" }
{ "kind": "left", "peers": 1 }
{ "kind": "error", "message": "No game is being hosted with that code" }
```

The relay never parses `payload`, it only fans it out to the rest of the room, so
the gameplay protocol can change without touching the server.

## Security notes

* A relay sees every packet. It cannot decrypt anything (there is no encryption
  yet), so do not treat it as private: run your own relay if that matters.
* Room codes are six characters from a 32 symbol alphabet (~1 billion
  combinations) and rooms are single use, but the relay does not rate limit
  joins. Put it behind a reverse proxy that does if you expose it publicly.
* Multiplayer is only shown when the extra features entitlement is present, same
  as before.
