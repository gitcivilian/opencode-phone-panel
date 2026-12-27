import { randomBytes } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { register } from 'node:module';
import { createRelay } from './relay.mjs';
import { certificateFingerprint, trustedPhoneFile } from './device-trust.mjs';

const emit = data => process.stdout.write(JSON.stringify(data) + '\n');
const port = Number(process.argv[2]);
if (!Number.isInteger(port) || port < 1 || port > 65535 || !process.env.LOCALAPPDATA) {
  emit({ type: 'error' });
  process.exit(1);
}

// Store the route name, not pairing links or traffic. The SDK saves the tunnel identity.
const state = join(process.env.LOCALAPPDATA, 'OpenCodeControlPanel', 'StreamState');
async function getRoute() {
  await mkdir(state, { recursive: true });
  const file = join(state, 'route');
  try { await writeFile(file, randomBytes(8).toString('hex'), { flag: 'wx' }); }
  catch (error) { if (error.code !== 'EEXIST') throw error; }
  const route = (await readFile(file, 'utf8')).trim();
  if (!/^[a-f0-9]{16}$/.test(route)) throw new Error('Invalid stored route name');
  return route;
}

const controller = new AbortController();
const stdin = createInterface({ input: process.stdin });
const stop = () => controller.abort();
stdin.on('line', line => { if (line === 'stop') stop(); });
stdin.on('close', stop);
process.once('SIGINT', stop);
process.once('SIGTERM', stop);

let relay, client, connection, timer, emitSample;
try {
  let fingerprint;
  try { fingerprint = certificateFingerprint(await readFile(trustedPhoneFile)); }
  catch { emit({ type: 'error', code: 'PHONE_NOT_ENROLLED' }); process.exit(1); }
  register('./device-tls-loader.mjs', import.meta.url, { data: { fingerprint } });
  const guarded = await import('./node_modules/@opentunnel/client/dist/effect/tunnel.js');
  if (guarded.deviceEnforcementInstalled !== true) throw new Error('Device enforcement did not load');
  const { create } = await import('@opentunnel/client');
  const route = await getRoute();
  if (controller.signal.aborted) throw controller.signal.reason;
  relay = await createRelay(port);
  // Explicit API prevents an unrelated environment override from choosing a different server.
  client = create({ api: 'https://opentunnel.xyz' });
  connection = await client.tunnel.connect({
    profile: 'opencode-panel-meter',
    routes: { [route]: `127.0.0.1:${relay.port}` },
    signal: controller.signal,
    onRouteConflict: 'fail',
    onEvent(event) {
      if (event.type === 'connected') emit({ type: 'bridge', online: true });
      if (['disconnected', 'reconnecting', 'stopped'].includes(event.type)) emit({ type: 'bridge', online: false });
    },
  });
  emit({ type: 'ready', url: connection.urls[route] });
  let before = relay.totals();
  let tick = performance.now();
  emitSample = () => {
    const totals = relay.totals();
    const now = performance.now();
    const interval = Math.max((now - tick) / 1000, 0.001);
    emit({ type: 'sample', ...totals,
      receiveRate: (totals.received - before.received) / interval,
      sendRate: (totals.sent - before.sent) / interval });
    before = totals;
    tick = now;
  };
  timer = setInterval(emitSample, 1000);
  await Promise.race([connection.closed, new Promise(resolve => {
    if (controller.signal.aborted) resolve();
    else controller.signal.addEventListener('abort', resolve, { once: true });
  })]);
} catch (error) {
  if (!controller.signal.aborted) {
    emit({ type: 'error', code: typeof error?.code === 'string' ? error.code : '' });
    process.exitCode = 1;
  }
} finally {
  clearInterval(timer);
  stdin.close();
  await relay?.close();
  emitSample?.();
  await connection?.close().catch(() => {});
  await client?.dispose().catch(() => {});
  process.stdin.pause();
}
