import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { register } from 'node:module';
import net from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import tls from 'node:tls';
import { X509Certificate } from 'node:crypto';
import { certificateFingerprint } from './device-trust.mjs';
import { createEnrollmentServer, enrollmentPath } from './enrollment-server.mjs';

test('actual SDK channel forwards only after the enrolled device proves key possession', { timeout: 15000 }, async t => {
  const dir = await mkdtemp(join(process.env.LOCALAPPDATA ? join(process.env.LOCALAPPDATA, 'Temp') : tmpdir(), 'opencode-device-test-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  async function issue(name) {
    const key = join(dir, `${name}.key`);
    const cert = join(dir, `${name}.pem`);
    execFileSync(process.env.OPENSSL_BINARY || 'openssl', ['req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256',
      '-nodes', '-days', '1', '-subj', `/CN=${name}`, '-keyout', key, '-out', cert], { stdio: 'pipe' });
    return { key: await readFile(key), cert: await readFile(cert) };
  }
  const serverIdentity = await issue('localhost');
  const phone = await issue('phone');
  const stranger = await issue('stranger');
  const phoneDer = new X509Certificate(phone.cert).raw;
  await t.test('enrollment proposes a device but only local approval saves it', async () => {
    let clock = 1, saved;
    const save = async certificate => { assert.equal(saved, undefined); saved = certificate; };
    const listen = async () => {
      const service = createEnrollmentServer(save, () => clock);
      service.server.listen(0, '127.0.0.1');
      await once(service.server, 'listening');
      return service;
    };
    const sendEnrollment = (service, body, path = enrollmentPath) => fetch(
      `http://127.0.0.1:${service.server.address().port}${path}`, { method: 'POST', headers: { 'content-type': 'application/json' },
        body: JSON.stringify(body), signal: AbortSignal.timeout(2000) });
    const certificate = phoneDer.toString('base64');
    const service = await listen();
    try {
      assert.equal((await sendEnrollment(service, { certificate })).status, 410, 'not active before the QR is shown');
      service.activate(50);
      assert.equal((await sendEnrollment(service, { certificate }, '/api/info')).status, 404, 'no OpenCode upstream');
      const proposal = await sendEnrollment(service, { certificate });
      assert.equal(proposal.status, 202);
      const { code } = await proposal.json();
      assert.match(code, /^[A-F0-9]{12}$/);
      assert.equal((await sendEnrollment(service, { code }, '/approve')).status, 404, 'no HTTP approval endpoint');
      assert.equal(await service.approve('wrong-code'), false);
      assert.equal(saved, undefined);
      assert.equal(await service.approve(code), true);
      assert.deepEqual(saved, phoneDer);
      assert.equal(await service.approve(code), false, 'approval cannot be reused');
      assert.equal((await sendEnrollment(service, { certificate })).status, 410);
    } finally { service.server.close(); }
    const limited = await listen();
    try {
      limited.activate(50);
      const { code } = await (await sendEnrollment(limited, { certificate })).json();
      clock = 50;
      assert.equal(await limited.approve(code), false);
      assert.equal((await sendEnrollment(limited, { certificate })).status, 410, 'expired');
    } finally { limited.server.close(); }
  });
  const fingerprint = certificateFingerprint(phoneDer);
  register('./device-tls-loader.mjs', import.meta.url, { data: { fingerprint, testChannel: true } });
  const { DeviceTestChannel } = await import('./node_modules/@opentunnel/client/dist/effect/tunnel.js');

  const sockets = new Set();
  const track = socket => {
    sockets.add(socket);
    socket.once('close', () => sockets.delete(socket));
  };
  let forwarded = 0;
  const upstream = net.createServer(socket => {
    track(socket);
    forwarded++;
    socket.once('data', () => socket.end('OK'));
  });
  const context = tls.createSecureContext(serverIdentity);
  const edge = net.createServer(socket => {
    track(socket);
    const channel = new DeviceTestChannel(1, 'test', { host: '127.0.0.1', port: upstream.address().port }, undefined, context, {
      sendData(_id, chunk, done) { socket.write(chunk, done); },
      sendControl() { },
      closed() { socket.destroy(); },
    });
    socket.on('data', data => channel.push(data));
    socket.on('end', () => channel.endInbound());
    socket.on('error', () => {});
    socket.on('close', () => channel.finish());
  });
  t.after(() => {
    for (const socket of sockets) socket.destroy();
    edge.close();
    upstream.close();
  });
  upstream.listen(0, '127.0.0.1');
  edge.listen(0, '127.0.0.1');
  await Promise.all([once(upstream, 'listening'), once(edge, 'listening')]);

  async function send(clientIdentity, protocol) {
    return new Promise((resolve, reject) => {
      const socket = tls.connect({ ...clientIdentity, ca: serverIdentity.cert, servername: 'localhost', host: '127.0.0.1',
        port: edge.address().port, minVersion: protocol, maxVersion: protocol });
      let result = '';
      track(socket);
      socket.setTimeout(3000, () => { socket.destroy(); reject(new Error('TLS check timed out')); });
      socket.on('secureConnect', () => socket.write('same QR HTTP request'));
      socket.on('data', chunk => { result += chunk; });
      socket.on('error', () => {});
      socket.on('close', () => resolve(result));
    });
  }
  for (const protocol of ['TLSv1.2', 'TLSv1.3']) {
    const before = forwarded;
    assert.equal(await send({}, protocol), '', 'copied QR with no phone certificate');
    assert.equal(await send(stranger, protocol), '', 'copied QR with the wrong certificate');
    assert.equal(forwarded, before, 'denied connections must never reach OpenCode');
    assert.equal(await send(phone, protocol), 'OK');
    assert.equal(forwarded, before + 1);
  }
});
