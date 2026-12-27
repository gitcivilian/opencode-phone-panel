import { X509Certificate } from 'node:crypto';
import { join } from 'node:path';

export const trustedPhoneFile = join(process.env.LOCALAPPDATA, 'OpenCodeControlPanel', 'StreamState', 'phone-certificate.der');

export function certificateFingerprint(bytes) {
  const cert = new X509Certificate(bytes);
  if (!cert.raw.equals(bytes) || cert.publicKey.asymmetricKeyType !== 'ec'
      || cert.publicKey.asymmetricKeyDetails.namedCurve !== 'prime256v1'
      || !cert.verify(cert.publicKey)) throw new Error('Expected a self-signed P-256 phone certificate');
  return cert.fingerprint256.replaceAll(':', '');
}
