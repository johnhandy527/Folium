#!/usr/bin/env node
/*
 * Folium Link Relay
 *
 * A tiny, dependency free TCP relay that lets Folium on two (or more) devices
 * play together over the internet. The host creates a room, the relay hands out
 * a six character room code, and every packet the app sends is forwarded to the
 * other members of the same room.
 *
 * Wire format (both directions, see Folium/Structures/Networking/LinkProtocol.swift):
 *
 *   +--------------------------+--------------------------------------+
 *   | 4 byte big endian length | UTF-8 JSON body (length bytes long)  |
 *   +--------------------------+--------------------------------------+
 *
 *   Body: { "kind": "...", "room": "ABC123", "peers": 2,
 *           "payload": "<base64>", "message": "..." }
 *
 *   client -> server : host, join, data, ping, pong, leave
 *   server -> client : hosted, joined, peer, left, data, pong, ping, error
 *
 * Usage:
 *   node relay.js                  # listens on 0.0.0.0:7777
 *   PORT=9000 node relay.js
 *   HOST=127.0.0.1 PORT=9000 node relay.js
 *   HEALTH_PORT=8080 node relay.js # optional plain HTTP health check
 */

'use strict';

const net = require('node:net');
const http = require('node:http');
const crypto = require('node:crypto');

const PORT = Number.parseInt(process.env.PORT ?? '7777', 10);
const HOST = process.env.HOST ?? '0.0.0.0';
const HEALTH_PORT = process.env.HEALTH_PORT ? Number.parseInt(process.env.HEALTH_PORT, 10) : null;

const MAX_MESSAGE_BYTES = Number.parseInt(process.env.MAX_MESSAGE_BYTES ?? String(16 * 1024 * 1024), 10);
const MAX_ROOM_SIZE = Number.parseInt(process.env.MAX_ROOM_SIZE ?? '8', 10);
const PING_INTERVAL_MS = Number.parseInt(process.env.PING_INTERVAL_MS ?? '25000', 10);
const IDLE_TIMEOUT_MS = Number.parseInt(process.env.IDLE_TIMEOUT_MS ?? '75000', 10);
const EMPTY_ROOM_TTL_MS = Number.parseInt(process.env.EMPTY_ROOM_TTL_MS ?? String(10 * 60 * 1000), 10);

const ROOM_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const ROOM_CODE_LENGTH = 6;

/** @type {Map<string, {code: string, members: Set<net.Socket>, createdAt: number, emptySince: number|null}>} */
const rooms = new Map();

function log(...args) {
  console.log(new Date().toISOString(), ...args);
}

function generateRoomCode() {
  for (let attempt = 0; attempt < 256; attempt += 1) {
    const bytes = crypto.randomBytes(ROOM_CODE_LENGTH);
    let code = '';
    for (let index = 0; index < ROOM_CODE_LENGTH; index += 1) {
      code += ROOM_ALPHABET[bytes[index] % ROOM_ALPHABET.length];
    }
    if (!rooms.has(code)) {
      return code;
    }
  }
  throw new Error('Unable to generate a unique room code');
}

function normalizeRoomCode(raw) {
  if (typeof raw !== 'string') {
    return null;
  }
  const code = raw.toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (code.length !== ROOM_CODE_LENGTH) {
    return null;
  }
  for (const character of code) {
    if (!ROOM_ALPHABET.includes(character)) {
      return null;
    }
  }
  return code;
}

function encodeFrame(body) {
  const payload = Buffer.from(JSON.stringify(body), 'utf8');
  const header = Buffer.allocUnsafe(4);
  header.writeUInt32BE(payload.length, 0);
  return Buffer.concat([header, payload]);
}

function send(socket, body) {
  if (!socket || socket.destroyed || !socket.writable) {
    return;
  }
  socket.write(encodeFrame(body));
}

function broadcast(room, body, except) {
  for (const member of room.members) {
    if (member === except) {
      continue;
    }
    send(member, body);
  }
}

function memberCount(room) {
  return room.members.size;
}

function leaveRoom(socket, reason) {
  const code = socket.foliumRoom;
  if (!code) {
    return;
  }
  socket.foliumRoom = null;

  const room = rooms.get(code);
  if (!room) {
    return;
  }

  room.members.delete(socket);
  if (memberCount(room) === 0) {
    room.emptySince = Date.now();
    log(`room ${code} is empty (${reason ?? 'left'})`);
  } else {
    broadcast(room, { kind: 'left', room: code, peers: memberCount(room) }, socket);
    log(`room ${code} lost a member (${reason ?? 'left'}), ${memberCount(room)} remaining`);
  }
}

function createRoom() {
  const code = generateRoomCode();
  const room = { code, members: new Set(), createdAt: Date.now(), emptySince: null };
  rooms.set(code, room);
  return room;
}

function handleHost(socket) {
  if (socket.foliumRoom) {
    send(socket, { kind: 'error', message: 'This connection is already in a room' });
    return;
  }

  const room = createRoom();
  room.members.add(socket);
  socket.foliumRoom = room.code;

  log(`room ${room.code} created`);
  send(socket, { kind: 'hosted', room: room.code, peers: memberCount(room) });
}

function handleJoin(socket, message) {
  if (socket.foliumRoom) {
    send(socket, { kind: 'error', message: 'This connection is already in a room' });
    return;
  }

  const code = normalizeRoomCode(message.room);
  if (!code) {
    send(socket, { kind: 'error', message: 'That room code is not valid' });
    return;
  }

  const room = rooms.get(code);
  if (!room) {
    send(socket, { kind: 'error', message: 'No game is being hosted with that code' });
    return;
  }

  if (memberCount(room) >= MAX_ROOM_SIZE) {
    send(socket, { kind: 'error', message: 'That game is full' });
    return;
  }

  room.members.add(socket);
  room.emptySince = null;
  socket.foliumRoom = code;

  log(`room ${code} joined, ${memberCount(room)} members`);
  send(socket, { kind: 'joined', room: code, peers: memberCount(room) });
  broadcast(room, { kind: 'peer', room: code, peers: memberCount(room) }, socket);
}

function handleData(socket, message) {
  const code = socket.foliumRoom;
  if (!code) {
    send(socket, { kind: 'error', message: 'Join a room before sending gameplay data' });
    return;
  }

  const room = rooms.get(code);
  if (!room) {
    return;
  }

  broadcast(room, { kind: 'data', room: code, payload: message.payload }, socket);
}

function handleMessage(socket, message) {
  if (!message || typeof message !== 'object') {
    send(socket, { kind: 'error', message: 'Malformed message' });
    return;
  }

  switch (message.kind) {
    case 'host':
      handleHost(socket);
      break;
    case 'join':
      handleJoin(socket, message);
      break;
    case 'data':
      handleData(socket, message);
      break;
    case 'leave':
      leaveRoom(socket, 'leave');
      break;
    case 'ping':
      send(socket, { kind: 'pong' });
      break;
    case 'pong':
      break;
    default:
      send(socket, { kind: 'error', message: `Unknown message kind: ${String(message.kind)}` });
      break;
  }
}

const server = net.createServer((socket) => {
  socket.setNoDelay(true);
  socket.setKeepAlive(true, 15000);

  socket.foliumRoom = null;
  socket.foliumBuffered = Buffer.alloc(0);
  socket.foliumLastSeen = Date.now();

  log(`connection from ${socket.remoteAddress}:${socket.remotePort}`);

  socket.on('data', (chunk) => {
    socket.foliumLastSeen = Date.now();
    socket.foliumBuffered = Buffer.concat([socket.foliumBuffered, chunk]);

    while (socket.foliumBuffered.length >= 4) {
      const length = socket.foliumBuffered.readUInt32BE(0);
      if (length === 0 || length > MAX_MESSAGE_BYTES) {
        log('closing connection: invalid frame length', length);
        socket.destroy();
        return;
      }

      if (socket.foliumBuffered.length < 4 + length) {
        return;
      }

      const body = socket.foliumBuffered.subarray(4, 4 + length);
      socket.foliumBuffered = socket.foliumBuffered.subarray(4 + length);

      let message = null;
      try {
        message = JSON.parse(body.toString('utf8'));
      } catch (error) {
        send(socket, { kind: 'error', message: 'Message was not valid JSON' });
        continue;
      }

      handleMessage(socket, message);
    }
  });

  socket.on('close', () => leaveRoom(socket, 'disconnected'));
  socket.on('error', (error) => {
    log('socket error', error.message);
    leaveRoom(socket, 'error');
  });
});

server.on('error', (error) => {
  log('relay error', error.message);
  process.exitCode = 1;
});

server.listen(PORT, HOST, () => {
  log(`Folium relay listening on ${HOST}:${PORT}`);
});

if (HEALTH_PORT !== null) {
  const health = http.createServer((request, response) => {
    if (request.url === '/health' || request.url === '/') {
      response.writeHead(200, { 'content-type': 'application/json' });
      response.end(JSON.stringify({ status: 'ok', rooms: rooms.size }));
      return;
    }
    response.writeHead(404, { 'content-type': 'text/plain' });
    response.end('not found');
  });
  health.listen(HEALTH_PORT, HOST, () => log(`health check listening on ${HOST}:${HEALTH_PORT}`));
}

const janitor = setInterval(() => {
  const now = Date.now();

  for (const [code, room] of rooms) {
    if (memberCount(room) === 0 && room.emptySince !== null && now - room.emptySince > EMPTY_ROOM_TTL_MS) {
      rooms.delete(code);
      log(`room ${code} expired`);
    }
  }
}, 30000);
janitor.unref();

const heartbeat = setInterval(() => {
  const now = Date.now();

  for (const room of rooms.values()) {
    for (const member of room.members) {
      if (now - (member.foliumLastSeen ?? now) > IDLE_TIMEOUT_MS) {
        log('closing idle connection');
        member.destroy();
        continue;
      }
      send(member, { kind: 'ping' });
    }
  }
}, PING_INTERVAL_MS);
heartbeat.unref();

function shutdown() {
  log('shutting down');
  for (const room of rooms.values()) {
    for (const member of room.members) {
      member.destroy();
    }
  }
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 2000).unref();
}

process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);

module.exports = { encodeFrame, normalizeRoomCode, ROOM_ALPHABET, ROOM_CODE_LENGTH };
