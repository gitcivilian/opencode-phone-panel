import { createHash } from 'node:crypto';

// SDK 0.7.0 doesn't expose client-certificate options. Apply the policy at
// its local TLS termination point, before it can open an upstream socket.
// An SDK change requires re-review; never fall back to the unguarded tunnel.
const sdkUrl = new URL('./node_modules/@opentunnel/client/dist/effect/tunnel.js', import.meta.url).href;
let fingerprint;
let testChannel;

export function initialize(data) {
  if (!/^[A-F0-9]{64}$/.test(data.fingerprint)) throw new Error('No trusted phone certificate');
  fingerprint = data.fingerprint;
  testChannel = data.testChannel === true;
}

export async function load(url, context, nextLoad) {
  const result = await nextLoad(url, context);
  if (url !== sdkUrl) return result;
  const source = Buffer.from(result.source);
  if (createHash('sha256').update(source).digest('hex') !== '8073a5102d8c479d0d3fa5177201d98c8fdf2dae5282fee6a0b9ab18b9afa0d8') {
    throw new Error('OpenTunnel SDK changed; device enforcement must be reviewed');
  }
  let guarded = source.toString('utf8')
    .replace('            isServer: true,\n            secureContext,',
      '            isServer: true,\n            requestCert: true,\n            rejectUnauthorized: false,\n            secureContext,')
    .replace('this.tls.on("secure", () => {\n            const upstream', `this.tls.on("secure", () => {
            // TLS verifies possession; the self-signed leaf must match the USB-enrolled pin.
            const peer = this.tls.getPeerCertificate();
            if (!peer?.raw || peer.fingerprint256?.replaceAll(":", "") !== ${JSON.stringify(fingerprint)}) {
                this.tls.destroy();
                return;
            }
            const upstream`);
  guarded += '\nexport const deviceEnforcementInstalled = true;\n';
  if (testChannel) guarded += 'export { Channel as DeviceTestChannel };\n';
  return { ...result, source: guarded };
}
