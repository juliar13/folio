import { randomBytes } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { createHTTPServer, listenerConfigs } from './http.mjs';
import { createLibrary } from './library.mjs';

const port = Number(process.env.FOLIO_PORT ?? 8787);

const cert = process.env.FOLIO_TLS_CERT;
const key = process.env.FOLIO_TLS_KEY;
if (Boolean(cert) !== Boolean(key)) throw new Error('TLS は証明書と秘密鍵を両方指定してください。');
const tls = cert && key ? { cert: readFileSync(cert), key: readFileSync(key) } : undefined;
const listeners = listenerConfigs({
  host: process.env.FOLIO_HOST, network: process.env.FOLIO_LAN_CIDR, port, secure: Boolean(tls)
});
const dataDirectory = process.env.FOLIO_DATA_DIR ?? join(homedir(), 'Library', 'Application Support', 'Folio', 'SharedServer');
mkdirSync(dataDirectory, { recursive: true, mode: 0o700 });
const tokenPath = join(dataDirectory, 'connection-key');
try {
  writeFileSync(tokenPath, randomBytes(32).toString('base64url') + '\n', { mode: 0o600, flag: 'wx' });
} catch (error) {
  if (error.code !== 'EEXIST') throw error;
}
const token = readFileSync(tokenPath, 'utf8').trim();
if (token.length < 32) throw new Error('接続キーのファイルを確認してください。');

const library = createLibrary(join(dataDirectory, 'library.sqlite'));
const servers = [];
async function closeServersAndLibrary() {
  await Promise.all(servers.map((server) => server.close()));
  await library.close();
}
try {
  const addresses = [];
  for (const { host, hosts, networks } of listeners) {
    const server = createHTTPServer({
      library, token, hosts, networks, tls, staticRoot: new URL('../../dist/', import.meta.url),
      logError: (error) => console.error('Folio:', error.message)
    });
    servers.push(server);
    addresses.push(await server.listen({ host, port }));
  }
  for (const address of addresses) console.log('Folio: ' + address);
} catch (error) {
  await closeServersAndLibrary();
  throw error;
}
console.log('接続キーの保存先: ' + tokenPath);

const refresh = async () => {
  try {
    const result = await library.execute({ operation: 'refresh' });
    if (result.warning) console.warn(result.warning);
  } catch (error) {
    console.error('定期更新:', error.message);
  }
};
const timer = setInterval(() => { void refresh(); }, 15 * 60 * 1000);
if (Date.now() - (library.state().snapshot.lastRefresh ?? 0) >= 15 * 60 * 1000) void refresh();
let closing = false;
async function shutdown() {
  if (closing) return;
  closing = true;
  clearInterval(timer);
  await closeServersAndLibrary();
}
process.once('SIGINT', shutdown);
process.once('SIGTERM', shutdown);
