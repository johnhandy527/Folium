# Cytrus netplay patch

Bridge functions that expose Citra's multiplayer rooms to Folium, so 3DS local wireless (link play)
can be forwarded over the internet. See [`CITRA_NETPLAY.md`](../../CITRA_NETPLAY.md) for the feature
itself.

Cytrus already contains the whole stack — `System/network/{room,room_member,network}.cpp` (ENet), the
`AnnounceMultiplayerSession` that lists rooms on a Web API, and an `nwm::UDS` implementation that
already calls `Network::GetRoomMember()->SendWifiPacket()` for every emulated wireless frame.
`Network::Init()` is called when a game is loaded. What was missing is the frontend: nothing in the
iOS bridge creates or joins a room.

## What the patch adds

* `System/include/cytrus/bridge.h` — a small C API: `netplay_create_room`, `netplay_destroy_room`,
  `netplay_join_room`, `netplay_leave_room`, `netplay_state`, `netplay_room_name`,
  `netplay_room_port`, `netplay_player_count`, `netplay_players`, `netplay_status_message` and a
  `netplay_state_changed_callback`.
* `System/bridge.cpp` — the implementation. It owns one `NetplaySession` (room, announce session and
  the two callback handles, so they are not destroyed under the room's own threads), joins the room
  it creates (a host that is not a room member never sees the other players' packets), announces the
  room to `Settings::values.web_api_url` when the build has `ENABLE_WEB_SERVICE`, and maps
  `RoomMember::Error` values to readable messages for the UI.
* `Cytrus.swift` — the Swift wrapper used by Folium: `createRoom`, `destroyRoom`, `joinRoom`,
  `leaveRoom`, `netplayState`, `netplayRoomName`, `netplayRoomPort`, `netplayPlayerCount`,
  `netplayPlayers`, `netplayStatus`, `netplayStateDidChange`.

No new translation units and no build file changes: everything lives in files that are already
compiled.

## Applying

```sh
cd Cytrus            # the submodule of this repository
git apply --check /path/to/Folium/Tools/cytrus-netplay/netplay.patch
git apply /path/to/Folium/Tools/cytrus-netplay/netplay.patch
```

Then rebuild the Cytrus framework, and add the `CYTRUS_NETPLAY` compilation condition to the Folium
app target (see `CITRA_NETPLAY.md`), which is what compiles the Swift half.

The patch targets Cytrus `6f4205aff142bc73fab2abb4a65a9b83e1f4d1c8` and applies independently of
`Tools/cytrus-pretendo/pretendo.patch` (they touch different files).

## Behaviour

* Hosting: `Room::Create` binds ENet to the port (default `24872`), the host joins its own room on
  `127.0.0.1`, then the room is announced when a Web API URL is configured. Without one the room is
  still open, players just have to join by address.
* Joining: `RoomMember::Join` with the nickname from the app; an empty console ID hash is used, which
  the core accepts and means "no preference".
* Verification: rooms use `VerifyUser::NullBackend`, so joining does not require a token. Pass one
  when your lobby checks users.
* State: `NETPLAY_STATE` reports `IDLE`, `HOSTING`, `JOINING`, `JOINED` and `ERROR`; the callback
  carries a human readable message (wrong password, room full, unreachable host, …).

## Tests

```sh
cd Tools/cytrus-netplay/syntax_check
./test.sh
```

The script extracts the added block from `netplay.patch` and compiles it on the host against stand-ins
that mirror the Cytrus signatures (`room.h`, `room_member.h`, `announce_multiplayer_session.h`,
`verify_user.h`), then runs it: create → host joined → guest added → players listed → destroy → join
→ leave, plus the "no game loaded" path. That validates the logic and the API usage, not the real
emulator:

* The real headers pull in ENet, Boost, fmt and the rest of Cytrus; there is no toolchain for them in
  this repository.
* Nothing here has been linked against an actual Cytrus build, and no packets were ever exchanged
  between two emulators.

## Caveats

* `ENABLE_WEB_SERVICE` has to be defined in the Cytrus build for rooms to be announced (otherwise the
  announce backend is a no-op and only direct connections work). That flag lives in the build of the
  framework, not in this patch.
* ENet is UDP: the host needs a reachable port. No NAT traversal is attempted.
* Savestates are refused by `savestate.cpp` while a room is active, the same as Citra.
