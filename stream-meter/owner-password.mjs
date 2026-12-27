import { randomBytes, scryptSync, timingSafeEqual } from 'node:crypto';
import { mkdir, readFile, unlink, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { trustedPhoneFile } from './device-trust.mjs';

export const ownerFile = join(dirname(trustedPhoneFile), 'owner-password.json');
const valid = password => typeof password === 'string' && /^[!-~][ -~]{14,62}[!-~]$(?![\s\S])/.test(password);
const hash = (password, salt) => scryptSync(password, salt, 32, { N: 65536, r: 8, p: 1, maxmem: 96 * 1024 * 1024 });

export async function setOwner(password) {
  if (!valid(password)) throw new Error('Invalid password');
  const salt = randomBytes(32);
  const digest = hash(password, salt);
  await mkdir(dirname(ownerFile), { recursive: true });
  await writeFile(ownerFile, JSON.stringify({ version: 1, salt: salt.toString('hex'), digest: digest.toString('hex') }), { flag: 'wx' });
}

export async function verifyOwner(password) {
  if (!valid(password)) return false;
  try {
    const { version, salt, digest } = JSON.parse(await readFile(ownerFile, 'utf8'));
    return version === 1 && typeof salt === 'string' && typeof digest === 'string'
      && /^[0-9a-f]{64}$/.test(salt) && /^[0-9a-f]{64}$/.test(digest)
      && timingSafeEqual(hash(password, Buffer.from(salt, 'hex')), Buffer.from(digest, 'hex'));
  } catch { return false; }
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  try {
    let input = '';
    for await (const chunk of process.stdin.setEncoding('utf8')) {
      input += chunk;
      if (input.length > 512) throw new Error('Invalid input');
    }
    const password = JSON.parse(input);
    if (process.argv[2] === 'setup') await setOwner(password);
    else if (process.argv[2] === 'revoke' && await verifyOwner(password)) await unlink(trustedPhoneFile);
    else throw new Error('Denied');
  } catch { process.exitCode = 1; }
}
