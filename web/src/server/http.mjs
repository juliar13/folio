import { createHmac, timingSafeEqual } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { BlockList, isIPv4 } from 'node:net';
import Fastify from 'fastify';
import { fetchArticleImage, fetchFavicon } from './feeds.mjs';
import { RequestError } from './library.mjs';

const limit = 5 * 1024 * 1024;
const sessionName = 'folio_session';
const headers = {
  'Cache-Control': 'no-store',
  'Content-Security-Policy': "default-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'none'; form-action 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' https: http:",
  'Referrer-Policy': 'no-referrer',
  'X-Content-Type-Options': 'nosniff'
};
const same = (actual, expected) => {
  if (typeof actual !== 'string') return false;
  const bytes = Buffer.from(actual);
  const comparison = Buffer.from(expected);
  return bytes.length === comparison.length && timingSafeEqual(bytes, comparison);
};

function allowsPrivateSubnet(address, prefix) {
  if (!isIPv4(address) || !Number.isInteger(prefix) || prefix > 32) return false;
  const [a, b] = address.split('.').map(Number);
  return (a === 10 && prefix >= 8) ||
    (a === 172 && b >= 16 && b <= 31 && prefix >= 12) ||
    (a === 192 && b === 168 && prefix >= 16);
}

export function listenerConfigs({ host = '127.0.0.1', network, port, secure = false }) {
  const loopback = '127.0.0.1';
  if ((host !== loopback && (!allowsPrivateSubnet(host, 32) || !network)) ||
      !Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error('待ち受けには 127.0.0.1、または専用のプライベート IPv4 と FOLIO_LAN_CIDR を指定してください。');
  }
  const defaultPort = secure ? 443 : 80;
  const config = (address, names, cidr) => ({
    host: address,
    hosts: names.map((name) => port === defaultPort ? name : name + ':' + port),
    networks: [cidr]
  });
  const local = config(loopback, [loopback, 'localhost'], loopback + '/32');
  return host === loopback ? [local] : [local, config(host, [host], network)];
}

export function createHandler({
  library, token, hosts, networks, secure = false, staticRoot, logError = () => {},
  loadIcon = fetchFavicon, loadArticleImage = fetchArticleImage
}) {
  const icons = new Map();
  const allowed = new BlockList();
  for (const network of networks) {
    const [address, width] = network.split('/');
    const prefix = Number(width);
    if (!(address === '127.0.0.1' && prefix === 32) && !allowsPrivateSubnet(address, prefix)) {
      throw new Error('FOLIO_LAN_CIDR はプライベート IPv4 のサブネットを指定してください。');
    }
    allowed.addSubnet(address, prefix, 'ipv4');
  }
  const scheme = secure ? 'https://' : 'http://';
  const session = createHmac('sha256', token).update('folio-browser-session-v1').digest('base64url');
  const sessionCookie = (value, age) => sessionName + '=' + value + '; Path=/; HttpOnly; SameSite=Strict; Max-Age=' + age + (secure ? '; Secure' : '');
  const make = (status, body, type = 'application/json; charset=utf-8', extras = {}) => ({
    status, body, headers: { ...headers, 'Content-Type': type, ...extras }
  });
  const problem = (status, error) => make(status, { error });

  async function handle({ method, path, address, headers: incoming, body }) {
    const ip = address?.replace(/^::ffff:/i, '');
    if (!hosts.includes(incoming.host) || !isIPv4(ip ?? '') || !allowed.check(ip, 'ipv4')) {
      return problem(403, 'このネットワークから Folio に接続できません。');
    }
    if ((incoming.origin && incoming.origin !== scheme + incoming.host) || incoming['sec-fetch-site'] === 'cross-site') {
      return problem(403, 'Folio の画面から操作してください。');
    }

    const url = new URL('http://folio.invalid' + path);
    if (url.pathname === '/api/session' && method === 'POST') {
      if (!same(body?.token, token)) return problem(401, '接続キーを確認してください。');
      return make(200, { authenticated: true }, undefined, { 'Set-Cookie': sessionCookie(session, 60 * 60 * 24 * 30) });
    }
    if (url.pathname === '/api/session' && method === 'DELETE') {
      return make(200, { authenticated: false }, undefined, { 'Set-Cookie': sessionCookie('', 0) });
    }
    if (url.pathname.startsWith('/api/')) {
      const cookie = incoming.cookie?.split(';').map((value) => value.trim())
        .find((value) => value.startsWith(sessionName + '='))?.slice(sessionName.length + 1);
      if (!same(incoming.authorization, 'Bearer ' + token) && !same(cookie, session)) {
        return problem(401, 'Folio に接続してください。');
      }
      if (method === 'GET' && url.pathname === '/api/library') {
        const revision = url.searchParams.get('revision');
        return make(200, library.state(revision !== null && /^\d+$/.test(revision) ? Number(revision) : undefined));
      }
      if (method === 'GET' && url.pathname === '/api/article-image') {
        const entry = library.articleEntry(url.searchParams.get('id'));
        if (!entry) return problem(404, '記事が見つかりません。');
        const imageURL = entry.imageURL || (entry.link ? await loadArticleImage(entry.link) : null);
        return make(200, { imageURL });
      }
      const iconRoute = /^\/api\/feeds\/([\da-f-]{36})\/icon$/i.exec(url.pathname);
      if (method === 'GET' && iconRoute) {
        const site = library.feedSite(iconRoute[1].toLowerCase());
        if (!site) return problem(404, '購読先が見つかりません。');
        let record = icons.get(site);
        if (!record || record.expires <= Date.now()) {
          if (icons.size >= 96) icons.delete(icons.keys().next().value);
          record = { expires: Infinity, image: null };
          record.image = Promise.resolve().then(() => loadIcon(site)).catch(() => null).then((icon) => {
            record.expires = Date.now() + (icon ? 86_400_000 : 600_000);
            return icon;
          });
          icons.set(site, record);
        }
        const icon = await record.image;
        return icon ? make(200, icon.bytes, icon.type, { 'Cache-Control': 'private, max-age=3600' })
          : problem(404, 'アイコンが見つかりません。');
      }
      if (method === 'POST' && url.pathname === '/api/commands') {
        try {
          return make(200, await library.execute(body));
        } catch (error) {
          if (error instanceof RequestError) return problem(error.status, error.message);
          logError(error);
          return problem(500, 'ライブラリを更新できませんでした。');
        }
      }
      if (method === 'GET' && url.pathname === '/api/library.opml') {
        return make(200, library.exportOPML(), 'text/xml; charset=utf-8', { 'Content-Disposition': 'attachment; filename="Folio.opml"' });
      }
      return problem(404, '操作が見つかりません。');
    }

    if (method === 'GET' && staticRoot) {
      const page = url.pathname === '/';
      const asset = /^\/assets\/([\w.-]+\.(?:js|css))$/.exec(url.pathname);
      if (page || asset) {
        const name = page ? 'index.html' : 'assets/' + asset[1];
        let content;
        try {
          content = await readFile(new URL(name, staticRoot));
        } catch (error) {
          if (error.code !== 'ENOENT') throw error;
          return problem(page ? 503 : 404, page ? '先に npm run build を実行してください。' : 'ファイルが見つかりません。');
        }
        const type = page ? 'text/html' : name.endsWith('.css') ? 'text/css' : 'text/javascript';
        return make(200, content, type + '; charset=utf-8');
      }
    }
    return problem(404, 'ページが見つかりません。');
  }
  return handle;
}

export function createHTTPServer({ tls, ...config }) {
  const server = Fastify({ bodyLimit: limit, requestTimeout: 30_000, https: tls });
  const handler = createHandler({ ...config, secure: Boolean(tls) });
  server.all('/*', async (request, reply) => {
    const response = await handler({
      method: request.method, path: request.url, address: request.ip,
      headers: request.headers, body: request.body
    });
    return reply.code(response.status).headers(response.headers).send(response.body);
  });
  server.setErrorHandler((error, _, reply) => {
    const status = error.statusCode ?? 500;
    if (status >= 500) config.logError?.(error);
    reply.code(status).headers(headers).send({ error: status === 413 ? '送信できるサイズの上限を超えています。' : 'Folio に接続できませんでした。' });
  });
  return server;
}
