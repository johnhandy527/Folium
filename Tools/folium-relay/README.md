# Folium Link Relay

A room code relay for Folium multiplayer. It has no dependencies beyond Node 18,
keeps everything in memory, and forwards opaque gameplay packets between the
members of a room.

```
host  ──►  ┌───────────────┐  ◄──  guest
           │ folium-relay  │
           │  room K7M2QP  │
           └───────────────┘
```

## Run it

```sh
node relay.js                    # 0.0.0.0:7777
PORT=9000 node relay.js
HOST=127.0.0.1 PORT=9000 node relay.js
HEALTH_PORT=8080 node relay.js   # adds GET /health returning JSON, for load balancers
```

Then enter `<your host>:<port>` in Folium's **Internet → Host with Room Code**
prompt.

Docker:

```sh
docker build -t folium-relay .
docker run -d --restart unless-stopped -p 7777:7777 folium-relay
```

## Configuration

| Variable | Default | Meaning |
| --- | --- | --- |
| `PORT` | `7777` | TCP port to listen on |
| `HOST` | `0.0.0.0` | Interface to bind |
| `HEALTH_PORT` | unset | Optional HTTP health check port |
| `MAX_ROOM_SIZE` | `8` | Devices per room |
| `MAX_MESSAGE_BYTES` | `16777216` | Largest accepted frame |
| `PING_INTERVAL_MS` | `25000` | How often idle connections are pinged |
| `IDLE_TIMEOUT_MS` | `75000` | When a silent connection is dropped |
| `EMPTY_ROOM_TTL_MS` | `600000` | How long an empty room code stays reserved |

## Protocol

Four byte big endian length prefix, then a UTF-8 JSON body.

Client → relay: `host`, `join`, `data`, `ping`, `pong`, `leave`
Relay → client: `hosted`, `joined`, `peer`, `left`, `data`, `ping`, `pong`, `error`

```json
{ "kind": "host" }                                  → { "kind": "hosted", "room": "K7M2QP", "peers": 1 }
{ "kind": "join", "room": "k7m2qp" }                → { "kind": "joined", "room": "K7M2QP", "peers": 2 }
{ "kind": "data", "payload": "<base64>" }           → forwarded to every other member of the room
```

Room codes are six characters from `ABCDEFGHJKMNPQRSTUVWXYZ23456789` (no `0/O/1/I`
so people can read them aloud). Joining normalises case and strips punctuation.

The relay does not inspect `payload`. It is whatever the app put there, in
practice a JSON encoded `P2P.Packet`.

## Test

```sh
npm test        # or: node test/protocol-test.js
```

The test starts a relay on a scratch port and exercises hosting, joining,
data forwarding, membership updates, bad codes and disconnects.

## Deploying

Fly.io:

```sh
cd Tools/folium-relay
fly launch --no-deploy
fly deploy
fly ips list          # give players <ip>:7777
```

Railway / Render: point the service at this directory, start command
`node relay.js`, and expose TCP 7777 (both platforms call this a TCP proxy or
public networking, not HTTP).

Behind nginx you need a raw TCP stream, not a `location` block:

```
stream {
    server {
        listen 7777;
        proxy_pass 127.0.0.1:7777;
    }
}
```

## Operational notes

* State is in memory: restarting the relay drops every room, and there is no
  session resumption, so players re-enter a code.
* One process fans out directly. Rooms are independent, so scale horizontally
  only if you add sticky room-to-node routing (not implemented).
* `SIGINT`/`SIGTERM` close every connection cleanly, which is what a platform
  wants on deploy.
