import { create } from '@opentunnel/client';
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { access, mkdir, writeFile } from 'node:fs/promises';
import { dirname } from 'node:path';
import { createInterface } from 'node:readline';
import { createEnrollmentServer, enrollmentPath } from './enrollment-server.mjs';
import { trustedPhoneFile } from './device-trust.mjs';
import { ownerFile, verifyOwner } from './owner-password.mjs';

const emit = data => process.stdout.write(JSON.stringify(data) + '\n');
const controller = new AbortController();
const input = createInterface({ input: process.stdin });
const stop = () => controller.abort();
input.once('close', stop);
let deadline, startup, enrollment, connection, client;
try {
  const save = async cert => {
    await mkdir(dirname(trustedPhoneFile), { recursive: true });
    await writeFile(trustedPhoneFile, cert, { flag: 'wx' });
  };
  await access(ownerFile);
  enrollment = createEnrollmentServer(save);
  // This listener has no OpenCode upstream, even before the device is enrolled.
  enrollment.server.listen(0, '127.0.0.1');
  await once(enrollment.server, 'listening');
  const route = randomBytes(8).toString('hex');
  client = create({ api: 'https://opentunnel.xyz' });
  startup = setTimeout(() => { emit({ type: 'error' }); stop(); }, 180000);
  connection = await client.tunnel.connect({ profile: 'opencode-panel-enrollment',
    routes: { [route]: `127.0.0.1:${enrollment.server.address().port}` }, signal: controller.signal, onRouteConflict: 'fail' });
  if (controller.signal.aborted) throw controller.signal.reason;
  clearTimeout(startup);
  const origin = connection.urls[route]?.replace(/\/$/, '');
  if (!origin || !new RegExp(`^https://${route}\\.[a-z0-9-]+\\.opentunnel\\.xyz$`).test(origin)) throw new Error('Invalid enrollment origin');
  const expires = Date.now() + 300000;
  enrollment.activate(expires);
  deadline = setTimeout(() => { emit({ type: 'expired' }); stop(); }, 300000);
  let wrong = 0, checking = false;
  input.on('line', async line => {
    if (controller.signal.aborted || checking || line.length > 512) return;
    checking = true;
    try {
      const { code, password } = JSON.parse(line);
      if (typeof code !== 'string' || !/^[A-F0-9]{12}$/.test(code)) return;
      if (!await verifyOwner(password)) {
        if (++wrong >= 5) { emit({ type: 'locked' }); stop(); }
        else emit({ type: 'denied' });
        return;
      }
      if (controller.signal.aborted) return;
      if (await enrollment.approve(code)) { emit({ type: 'enrolled' }); stop(); }
      else emit({ type: 'no-match' });
    } catch { emit({ type: 'error' }); stop(); }
    finally { checking = false; }
  });
  emit({ type: 'ready', url: origin + enrollmentPath, expires });
  await Promise.race([connection.closed, new Promise(resolve => {
    if (controller.signal.aborted) resolve();
    else controller.signal.addEventListener('abort', resolve, { once: true });
  })]);
} catch {
  if (!controller.signal.aborted) emit({ type: 'error' });
} finally {
  clearTimeout(deadline);
  clearTimeout(startup);
  input.close();
  process.stdin.destroy();
  enrollment?.server.close();
  enrollment?.server.closeAllConnections();
  await connection?.close().catch(() => {});
  await client?.dispose().catch(() => {});
}
