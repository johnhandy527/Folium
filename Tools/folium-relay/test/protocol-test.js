#!/usr/bin/env node
/*
 * End to end test for the Folium Link Relay.
 *
 *   node test/protocol-test.js
 *
 * Starts the relay on an ephemeral port, then verifies the room lifecycle that
 * the Folium app depends on: hosting, joining with a room code, plain data
 * forwarding between members, membership updates and error handling.
 */

'use strict';

const assert = require('node:assert');
const net = require('node:net');
const path = require('node:path');
const { spawn } = require('node:child_process');

const RELAY = path.join(__dirname, '..', 'relay.js');
const PORT = 7911 + Math.floor(Math.random() * 500);

function encodeFrame(body) {
  const payload = Buffer.from(JSON.stringify(body), 'utf8');
  const header = Buffer.allocUnsafe(4);
  header.writeUInt32BE(payload.length, 0);
  return Buffer.concat([header, payload]);
}

class TestClient {
  constructor(name) {
    this.name = name;
    this.buffer = Buffer.alloc(0);
    this.messages = [];
    this.waiters = [];
    this.socket = net.createConnection({ host: '127.0.0.1', port: PORT });
    this.socket.on('data', (chunk) => this.onData(chunk));
    this.closed = new Promise((resolve) => this.socket.on('close', resolve));
    this.ready = new Promise((resolve, reject) => {
      this.socket.once('connect', resolve);
      this.socket.once('error', reject);
    });
  }

  onData(chunk) {
    this.buffer = Buffer.concat([this.buffer, chunk]);

    while (this.buffer.length >= 4) {
      const length = this.buffer.readUInt32BE(0);
      if (this.buffer.length < 4 + length) {
        return;
      }

      const body = this.buffer.subarray(4, 4 + length);
      this.buffer = this.buffer.subarray(4 + length);

      const message = JSON.parse(body.toString('utf8'));
      if (message.kind === 'ping') {
        this.send({ kind: 'pong' });
        continue;
      }

      const waiterIndex = this.waiters.findIndex((waiter) => waiter.predicate(message));
      if (waiterIndex >= 0) {
        const [waiter] = this.waiters.splice(waiterIndex, 1);
        clearTimeout(waiter.timer);
        waiter.resolve(message);
      } else {
        this.messages.push(message);
      }
    }
  }

  send(body) {
    this.socket.write(encodeFrame(body));
  }

  expect(predicate, description, timeout = 3000) {
    const existingIndex = this.messages.findIndex(predicate);
    if (existingIndex >= 0) {
      const [message] = this.messages.splice(existingIndex, 1);
      return Promise.resolve(message);
    }

    return new Promise((resolve, reject) => {
      const waiter = {
        predicate,
        resolve,
        timer: setTimeout(() => {
          this.waiters = this.waiters.filter((candidate) => candidate !== waiter);
          reject(new Error(`${this.name}: timed out waiting for ${description}`));
        }, timeout)
      };
      this.waiters.push(waiter);
    });
  }

  close() {
    this.socket.destroy();
  }
}

function waitForRelay(relay, timeout = 5000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('relay did not start')), timeout);
    relay.stdout.on('data', (chunk) => {
      if (chunk.toString('utf8').includes('listening')) {
        clearTimeout(timer);
        resolve();
      }
    });
    relay.once('exit', (code) => {
      clearTimeout(timer);
      reject(new Error(`relay exited early with code ${code}`));
    });
  });
}

async function run() {
  const relay = spawn(process.execPath, [RELAY], {
    env: { ...process.env, PORT: String(PORT), HOST: '127.0.0.1' },
    stdio: ['ignore', 'pipe', 'pipe']
  });

  const relayLog = [];
  relay.stdout.on('data', (chunk) => relayLog.push(chunk.toString('utf8')));
  relay.stderr.on('data', (chunk) => relayLog.push(chunk.toString('utf8')));

  let host;
  let guest;

  try {
    await waitForRelay(relay);

    // 1. A host can create a room and is given a code the app can display.
    host = new TestClient('host');
    await host.ready;
    host.send({ kind: 'host' });

    const hosted = await host.expect((message) => message.kind === 'hosted', 'hosted');
    assert.match(hosted.room, /^[A-Z2-9]{6}$/, 'room code should be six characters from the safe alphabet');
    assert.strictEqual(hosted.peers, 1, 'a freshly hosted room has one member');

    // 2. A guest can join that room.
    guest = new TestClient('guest');
    await guest.ready;
    guest.send({ kind: 'join', room: hosted.room.toLowerCase() });
    const joined = await guest.expect((message) => message.kind === 'joined', 'joined');
    assert.strictEqual(joined.room, hosted.room, 'join should echo the normalised room code');
    assert.strictEqual(joined.peers, 2, 'the room now has two members');

    const peerUpdate = await host.expect((message) => message.kind === 'peer', 'peer');
    assert.strictEqual(peerUpdate.peers, 2, 'the host is told when a guest joins');

    // 3. Gameplay data is relayed to the other member but not echoed back.
    const payload = Buffer.from('frame-and-input-payload').toString('base64');
    host.send({ kind: 'data', payload });
    const received = await guest.expect((message) => message.kind === 'data', 'data');
    assert.strictEqual(received.payload, payload, 'guest receives the exact payload the host sent');

    guest.send({ kind: 'data', payload: Buffer.from('guest-input').toString('base64') });
    const upstream = await host.expect((message) => message.kind === 'data', 'data');
    assert.strictEqual(upstream.payload, Buffer.from('guest-input').toString('base64'), 'host receives guest input');

    // 4. Joining an unknown room fails with a usable message.
    const stranger = new TestClient('stranger');
    await stranger.ready;
    stranger.send({ kind: 'join', room: 'ZZZZZZ' });
    const missing = await stranger.expect((message) => message.kind === 'error', 'error');
    assert.ok(missing.message && missing.message.length > 0, 'error messages are human readable');
    stranger.close();

    // 5. Malformed codes are rejected.
    const sloppy = new TestClient('sloppy');
    await sloppy.ready;
    sloppy.send({ kind: 'join', room: 'nope' });
    await sloppy.expect((message) => message.kind === 'error', 'error for a malformed code');
    sloppy.close();

    // 6. Disconnects are broadcast so the remaining peer can react.
    guest.close();
    const left = await host.expect((message) => message.kind === 'left', 'left');
    assert.strictEqual(left.peers, 1, 'the host is told the guest left');

    // 7. Ping/pong keeps the connection alive without surfacing to the app.
    host.send({ kind: 'ping' });
    await host.expect((message) => message.kind === 'pong', 'pong');

    console.log('relay protocol test passed');
    return 0;
  } catch (error) {
    console.error('relay protocol test failed:', error.message);
    if (relayLog.length > 0) {
      console.error('--- relay log ---');
      console.error(relayLog.join(''));
    }
    return 1;
  } finally {
    if (host) {
      host.close();
    }
    if (guest) {
      guest.close();
    }
    relay.kill('SIGKILL');
  }
}

run().then((code) => process.exit(code));
