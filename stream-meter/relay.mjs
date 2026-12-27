import net from 'node:net';
import { Transform } from 'node:stream';

// Only socket payloads on this dedicated path are counted; no HTTP contents are recorded.
export async function createRelay(targetPort) {
  let received = 0;
  let sent = 0;
  const sockets = new Set();
  function counter(add) {
    return new Transform({ transform(chunk, _, callback) { add(chunk.length); callback(null, chunk); } });
  }
  const server = net.createServer({ allowHalfOpen: true }, client => {
    const upstream = net.createConnection({ host: '127.0.0.1', port: targetPort, allowHalfOpen: true });
    const toServer = counter(n => { received += n; });
    const toPhone = counter(n => { sent += n; });
    for (const socket of [client, upstream]) {
      sockets.add(socket);
      socket.setNoDelay(true);
      socket.on('close', () => {
        sockets.delete(socket);
        if (!client.destroyed) client.destroy();
        if (!upstream.destroyed) upstream.destroy();
        toServer.destroy();
        toPhone.destroy();
      });
      socket.on('error', () => socket.destroy());
    }
    client.pipe(toServer).pipe(upstream);
    upstream.pipe(toPhone).pipe(client);
  });
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', resolve);
  });
  return {
    port: server.address().port,
    totals: () => ({ received, sent }),
    close: () => new Promise(resolve => {
      server.close(resolve);
      for (const socket of sockets) socket.destroy();
    }),
  };
}
