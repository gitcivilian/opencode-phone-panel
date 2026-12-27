import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { once } from 'node:events';
import { createRelay } from './relay.mjs';

test('counts only streamed bytes in each direction, excluding direct local traffic', async () => {
  const answer = Buffer.alloc(83421, 53);
  const target = net.createServer({ allowHalfOpen: true }, connection => {
    let request = 0;
    connection.on('data', chunk => { request += chunk.length; });
    connection.on('end', () => connection.end(Buffer.concat([Buffer.from(String(request) + '\n'), answer])));
  });
  target.listen(0, '127.0.0.1');
  await once(target, 'listening');
  const relay = await createRelay(target.address().port);
  async function exchange(port, size) {
    const client = net.createConnection({ host: '127.0.0.1', port });
    client.end(Buffer.alloc(size, 71));
    const chunks = [];
    for await (const chunk of client) chunks.push(chunk);
    const data = Buffer.concat(chunks);
    assert.deepEqual(data, Buffer.concat([Buffer.from(String(size) + '\n'), answer]));
    return data.length;
  }
  try {
    await exchange(target.address().port, 91);
    assert.deepEqual(relay.totals(), { received: 0, sent: 0 });
    const [first, second] = await Promise.all([exchange(relay.port, 190283), exchange(relay.port, 1234)]);
    assert.deepEqual(relay.totals(), { received: 191517, sent: first + second });
  } finally {
    await relay.close();
    await new Promise(resolve => target.close(resolve));
  }
});
