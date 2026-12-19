// Runs the relay locally and checks that normal (and very busy) listeners are
// never limited, while floods are cut off without affecting the room.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const port = 8799;
const base = `http://127.0.0.1:${port}`;
const root = fileURLToPath(new URL('..', import.meta.url));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const server = spawn(
  process.execPath,
  ['node_modules/wrangler/bin/wrangler.js', 'dev', '--port', String(port), '--ip', '127.0.0.1'],
  { cwd: root, stdio: ['pipe', 'pipe', 'pipe'], env: { ...process.env, CI: '1' } },
);
let log = '';
server.stdout.on('data', (d) => (log += d));
server.stderr.on('data', (d) => (log += d));

const state = (position) => ({
  bookTitle: 'Dune', totalDurationMs: 3_600_000, playing: true,
  globalPositionMs: position, speed: 1,
});

/** Opens a socket; resolves to null if the relay refused the connection. */
function connect(room) {
  return new Promise((resolve) => {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?room=${room}`);
    const client = {
      ws, messages: [], closeCode: null,
      send: (m) => ws.send(typeof m === 'string' ? m : JSON.stringify(m)),
      async until(check, what, ms = 8000) {
        for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) {
          if (check(client)) return;
        }
        assert.fail(`timed out waiting for: ${what}`);
      },
      count: (type) => client.messages.filter((m) => m.type === type).length,
    };
    ws.onmessage = (e) => client.messages.push(JSON.parse(e.data));
    ws.onclose = (e) => { client.closeCode = e.code; resolve(null); };
    ws.onerror = () => resolve(null);
    ws.onopen = () => resolve(client);
  });
}

async function join(room, clientId, extra = {}) {
  const c = await connect(room);
  assert.ok(c, `${clientId} could not connect`);
  c.send({ type: 'join', clientId, name: clientId, state: state(0), ...extra });
  await c.until(() => c.count('welcome') === 1, `${clientId} welcome`);
  return c;
}

async function run() {
  for (let i = 0; ; i++) {
    try { if ((await fetch(`${base}/health`)).ok) break; } catch { /* starting */ }
    assert.ok(i < 120 && server.exitCode === null, 'relay did not start');
    await sleep(250);
  }

  const host = await join('LIMITS', 'host');
  const busy = await join('LIMITS', 'busy');

  // 250 taps with no pause at all, far beyond what a person can do.
  for (let i = 1; i <= 250; i++) busy.send({ type: 'update_state', state: state(i) });
  await busy.until(() => busy.count('ack') === 250, 'all 250 rapid taps accepted');
  await host.until(() => host.count('room_state') === 250, 'host saw every tap');
  assert.equal(busy.closeCode, null);
  console.log('ok  a listener tapping absurdly fast is not limited');

  const flood = await join('LIMITS', 'flood');
  for (let i = 0; i < 1000; i++) {
    // Re-joining must not reset the allowance.
    flood.send(i % 100 === 50
      ? { type: 'join', clientId: 'flood', name: 'flood' }
      : { type: 'ping', clientTimeMs: i });
  }
  await flood.until(() => flood.closeCode !== null, 'flood closed');
  assert.equal(flood.closeCode, 1008);
  assert.ok(flood.count('pong') <= 320, `flood got ${flood.count('pong')} replies`);
  console.log('ok  a flood is cut off');

  host.send({ type: 'update_state', state: state(999) });
  await busy.until(
    () => busy.messages.some((m) => m.state?.globalPositionMs === 999),
    'room still syncing',
  );
  assert.equal(host.closeCode, null);
  assert.equal(busy.closeCode, null);
  const back = await join('LIMITS', 'flood');
  assert.equal(back.messages.find((m) => m.type === 'welcome').state.globalPositionMs, 999);
  console.log('ok  others are unaffected, and the limited client can rejoin in sync');

  const big = await join('LIMITS', 'big');
  big.send(JSON.stringify({ type: 'ping', pad: 'x'.repeat(20_000) }));
  await big.until(() => big.closeCode !== null, 'oversized closed');
  console.log('ok  oversized messages are refused');

  // 12 devices on one address all reconnecting 8 times: under the limit.
  // (5 connections were used above.)
  for (let i = 0; i < 8; i++) {
    const wave = await Promise.all(Array.from({ length: 12 }, () => connect('WAVE')));
    assert.ok(wave.every(Boolean), 'a struggling household was refused');
    wave.forEach((c) => c.ws.close());
  }
  console.log('ok  a household of 12 reconnecting constantly is not limited');

  let refused = false;
  for (let i = 0; i < 300 && !refused; i++) refused = (await connect('STORM')) === null;
  assert.ok(refused, 'connection storm was never limited');
  assert.equal(host.closeCode, null);
  host.send({ type: 'ping', clientTimeMs: 1 });
  await host.until(() => host.count('pong') === 1, 'host still connected');
  console.log('ok  a connection storm is refused, existing listeners stay connected');
}

let failed = false;
try {
  await run();
} catch (e) {
  failed = true;
  console.error(e, '\n--- relay log ---\n', log.slice(-3000));
}
// Only our own process tree.
if (process.platform === 'win32') {
  await new Promise((r) => spawn('taskkill', ['/pid', String(server.pid), '/t', '/f']).on('exit', r));
} else {
  server.kill();
}
process.exit(failed ? 1 : 0);
