import qrcode from 'qrcode-generator';

// The one-time credential is passed only over a pipe, never in arguments, logs, or files.
let input = '';
for await (const chunk of process.stdin.setEncoding('utf8')) {
  input += chunk;
  if (input.length > 514) process.exit(1);
}
const link = input.trim();
if (!/^https:\/\/[a-f0-9]{16}\.[a-z0-9-]+\.opentunnel\.xyz\/(?:device-enroll|auth\/connect\/[A-Za-z0-9._~%+=@:-]+)$/.test(link)) process.exit(1);
const qr = qrcode(0, 'M');
qr.addData(link, 'Byte');
qr.make();
const size = qr.getModuleCount();
for (let y = 0; y < size; y++) {
  let row = '';
  for (let x = 0; x < size; x++) row += qr.isDark(y, x) ? '1' : '0';
  process.stdout.write(row + '\n');
}
