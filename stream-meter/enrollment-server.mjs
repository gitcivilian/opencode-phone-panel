import { randomBytes } from 'node:crypto';
import { createServer } from 'node:http';
import { certificateFingerprint } from './device-trust.mjs';

export const enrollmentPath = '/device-enroll';

export function createEnrollmentServer(save, now = Date.now) {
  let expires = 0, finished = false, saving = false;
  const proposals = new Map();
  const server = createServer({ maxHeaderSize: 8192, requestTimeout: 8000, headersTimeout: 6000 }, async (req, res) => {
    const respond = (status, body) => res.writeHead(status, { Connection: 'close', 'Cache-Control': 'no-store',
      'Content-Type': 'application/json' }).end(body);
    if (req.url !== enrollmentPath || req.method !== 'POST') return respond(404);
    if (finished || now() >= expires) return respond(410);
    const size = Number(req.headers['content-length']);
    if (req.headers['content-type'] !== 'application/json' || !Number.isInteger(size) || size < 1 || size > 8192) return respond(400);
    try {
      const chunks = [];
      for await (const chunk of req) chunks.push(chunk);
      const body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
      if (finished || now() >= expires) return respond(410);
      if (typeof body?.certificate !== 'string') return respond(400);
      const cert = Buffer.from(body.certificate, 'base64');
      if (cert.length > 4096 || cert.toString('base64') !== body.certificate) return respond(400);
      const fingerprint = certificateFingerprint(cert);
      for (const [code, proposal] of proposals) {
        if (proposal.fingerprint === fingerprint) return respond(202, JSON.stringify({ code }));
      }
      if (proposals.size >= 16) return respond(429);
      let code;
      do { code = randomBytes(6).toString('hex').toUpperCase(); } while (proposals.has(code));
      proposals.set(code, { cert, fingerprint });
      respond(202, JSON.stringify({ code }));
    } catch { respond(400); }
  });
  server.setTimeout(8000, socket => socket.destroy());
  return {
    server,
    activate: deadline => { expires = deadline; },
    async approve(code) {
      // Only the authenticated laptop's private stdin pipe can call this method.
      if (finished || saving || now() >= expires || !proposals.has(code)) return false;
      saving = true;
      try {
        await save(proposals.get(code).cert);
        finished = true;
        proposals.clear();
        return true;
      } finally { saving = false; }
    },
  };
}
