import { createHash } from 'node:crypto';
import { lookup } from 'node:dns/promises';
import { request as httpRequest } from 'node:http';
import { request as httpsRequest } from 'node:https';
import { BlockList, isIP } from 'node:net';
import { brotliDecompressSync, gunzipSync, inflateSync } from 'node:zlib';
import { SaxesParser } from 'saxes';

const atom = 'http://www.w3.org/2005/Atom';
const rssContent = 'http://purl.org/rss/1.0/modules/content/';
const mediaRSS = 'http://search.yahoo.com/mrss/';
const maximumBytes = 4 * 1024 * 1024;
const blocked = new BlockList();
for (const [ip, prefix] of [
  ['0.0.0.0', 8], ['10.0.0.0', 8], ['100.64.0.0', 10], ['127.0.0.0', 8],
  ['169.254.0.0', 16], ['172.16.0.0', 12], ['192.0.0.0', 24], ['192.0.2.0', 24],
  ['192.168.0.0', 16], ['198.18.0.0', 15], ['198.51.100.0', 24],
  ['203.0.113.0', 24], ['224.0.0.0', 3]
]) blocked.addSubnet(ip, prefix, 'ipv4');
const globalIPv6 = new BlockList();
globalIPv6.addSubnet('2000::', 3, 'ipv6');
for (const [ip, prefix] of [['2001::', 23], ['2001:db8::', 32], ['2002::', 16], ['3fff::', 20]]) {
  blocked.addSubnet(ip, prefix, 'ipv6');
}

export function webURL(value, base) {
  if (typeof value !== 'string' || !value.trim()) return null;
  try {
    const url = new URL(value, base);
    if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) return null;
    url.hash = '';
    return url.href;
  } catch {
    return null;
  }
}

export function feedAddress(value) {
  if (typeof value !== 'string' || !value.trim() || value.length > 4096) return null;
  const input = value.trim();
  return webURL(input.startsWith('//') ? 'https:' + input : /:\/\//.test(input) ? input : 'https://' + input);
}

export function isPublicAddress(address) {
  const ip = isIP(address);
  if (ip === 4) return !blocked.check(address, 'ipv4');
  return ip === 6 && globalIPv6.check(address, 'ipv6') && !blocked.check(address, 'ipv6');
}

function parseXML(xml) {
  let root;
  const stack = [];
  const parser = new SaxesParser({ xmlns: true, position: false });
  parser.on('doctype', () => { throw new Error('外部定義を含む XML は読み込めません。'); });
  parser.on('opentag', (tag) => {
    if (stack.length >= 100) throw new Error('XML の階層が深すぎます。');
    const item = { name: tag.local, uri: tag.uri, attributes: new Map(), base: null, parts: [] };
    for (const attr of Object.values(tag.attributes)) item.attributes.set(attr.name.toLowerCase(), attr.value);
    if (stack.length) stack.at(-1).parts.push(item);
    else root = item;
    const inherited = stack.at(-1)?.base;
    const own = item.attributes.get('xml:base');
    item.base = own ? [...(inherited ?? []), own] : inherited;
    stack.push(item);
  });
  for (const event of ['text', 'cdata']) parser.on(event, (value) => { stack.at(-1)?.parts.push(value); });
  parser.on('closetag', () => stack.pop());
  parser.write(xml).close();
  return root;
}

function decompress(bytes, headers, sizeLimit) {
  const encoding = headers['content-encoding']?.toLowerCase().trim();
  const options = { maxOutputLength: sizeLimit };
  switch (encoding) {
    case undefined:
    case 'identity': return bytes;
    case 'gzip': return gunzipSync(bytes, options);
    case 'deflate': return inflateSync(bytes, options);
    case 'br': return brotliDecompressSync(bytes, options);
    default: throw new Error('配信元の圧縮形式に対応していません。');
  }
}

export function decodeFeedDocument(bytes, headers) {
  bytes = decompress(bytes, headers, maximumBytes);
  const littleEndian = bytes[0] === 0xff && bytes[1] === 0xfe;
  const bigEndian = bytes[0] === 0xfe && bytes[1] === 0xff;
  const declared = /^\s*<\?xml[^>]*encoding\s*=\s*['"]([^'"]+)['"]/i.exec(bytes.subarray(0, 256).toString('latin1'))?.[1];
  const charset = /charset\s*=\s*["']?([\w-]+)/i.exec(headers['content-type'] ?? '')?.[1];
  const encodingName = littleEndian ? 'utf-16le' : bigEndian ? 'utf-16be' : declared ?? charset ?? 'utf-8';
  try {
    return new TextDecoder(encodingName).decode(bytes);
  } catch {
    return bytes.toString('utf8');
  }
}

const children = (node, name) => node?.parts.filter((part) => typeof part !== 'string' && (!name || part.name === name)) ?? [];
const child = (node, name) => children(node, name)[0];
const raw = (node) => node?.parts.map((part) => typeof part === 'string' ? part : raw(part) + (['p', 'div', 'br', 'li'].includes(part.name) ? '\n' : '')).join('') ?? '';
const attr = (node, key) => node?.attributes.get(key);
const baseURL = (node, base) => (node?.base ?? []).reduce((previous, next) => webURL(next, previous) ?? previous, base);
const resolve = (node, value, base) => webURL(value, baseURL(node, base));

const escapeText = (value) => value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
const escapeXML = (value) => escapeText(value).replaceAll('"', '&quot;').replaceAll("'", '&apos;');
function markup(node, escape) {
  return node?.parts.map((part) => {
    if (typeof part === 'string') return escape ? escapeText(part) : part;
    const attributes = [...part.attributes].map(([name, value]) => ' ' + name + '="' + escapeXML(value) + '"').join('');
    const opening = '<' + part.name + attributes + '>';
    if (/^(?:area|base|br|col|embed|hr|img|input|link|meta|param|source|track|wbr)$/i.test(part.name)) return opening;
    return opening + markup(part, true) + '</' + part.name + '>';
  }).join('') ?? '';
}

const entities = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };
function decodeEntities(text) {
  return text.replace(/&(#x[\da-f]+|#\d+|amp|lt|gt|quot|apos|nbsp);/gi, (original, name) => {
    if (!name.startsWith('#')) return entities[name.toLowerCase()];
    const code = name[1].toLowerCase() === 'x' ? Number.parseInt(name.slice(2), 16) : Number(name.slice(1));
    return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : original;
  });
}

function plainText(html) {
  return decodeEntities(html.replace(/<!--[^]*?-->|<(script|style)\b[^>]*>[^]*?<\/\1\s*>/gi, '')
    .replace(/<\/?(?:p|div|br|li|blockquote|h[1-6])\b[^>]*>/gi, '\n')
    .replace(/<[^>]+>/g, ''))
    .replace(/\r\n?/g, '\n').replace(/[^\S\n]+/g, ' ').replace(/ *\n */g, '\n').replace(/\n{3,}/g, '\n\n').trim();
}

function firstImage(html, base) {
  const visible = html.replace(/<!--[^]*?-->|<(script|style|template|iframe|svg)\b[^>]*>[^]*?<\/\1\s*>/gi, '');
  for (const [tag] of visible.matchAll(/<img\b(?:[^"'<>]|"[^"]*"|'[^']*')*>/gi)) {
    const attrs = tagAttributes(tag);
    if (attrs.get('width') === '1' && attrs.get('height') === '1') continue;
    const url = ['data-src', 'data-lazy-src', 'src'].map((key) => webURL(attrs.get(key), base)).find(Boolean);
    if (url) return url;
  }
  return null;
}

function entryImage(item, base, isAtom) {
  const isImage = (node, url) => attr(node, 'type')?.toLowerCase().startsWith('image/') ??
    /\.(?:avif|gif|heic|jpe?g|png|svg|webp)$/i.test(new URL(url).pathname);
  for (const group of [item, ...children(item, 'group').filter((node) => node.uri === mediaRSS)]) {
    for (const node of children(group, 'thumbnail').concat(children(group, 'content'))) {
      if (node.uri !== mediaRSS) continue;
      const url = resolve(node, attr(node, 'url'), base);
      if (url && (node.name === 'thumbnail' || attr(node, 'medium') === 'image' || isImage(node, url))) return url;
    }
  }
  const enclosures = isAtom ? children(item, 'link').filter((node) => attr(node, 'rel') === 'enclosure') : children(item, 'enclosure');
  for (const node of enclosures) {
    const url = resolve(node, attr(node, isAtom ? 'href' : 'url'), base);
    if (url && isImage(node, url)) return url;
  }
  return null;
}

function date(value) {
  if (!value.trim()) return null;
  const parsed = Date.parse(value);
  return Number.isFinite(parsed) ? parsed : null;
}

function link(node, base, isAtom) {
  const tag = children(node, 'link').find((value) => !isAtom || [undefined, 'alternate'].includes(attr(value, 'rel')));
  return resolve(tag, isAtom ? attr(tag, 'href') : raw(tag), base);
}

export function parseFeed(xml, url) {
  const root = parseXML(xml);
  const isAtom = root?.name === 'feed' && [atom, ''].includes(root.uri);
  const isRDF = root?.name === 'RDF' && root.uri === 'http://www.w3.org/1999/02/22-rdf-syntax-ns#';
  const channel = isAtom ? root : child(root, 'channel');
  if (!channel || (!isAtom && !isRDF && root?.name !== 'rss')) throw new Error('RSS または Atom を読み取れませんでした。');
  const seen = new Set();
  const entries = [];
  for (const item of children(isRDF ? root : channel, isAtom ? 'entry' : 'item')) {
    const title = plainText(raw(child(item, 'title'))) || 'タイトルなし';
    const entryLink = link(item, url, isAtom);
    const introduction = child(item, isAtom ? 'summary' : 'description');
    const preferred = isAtom ? child(item, 'content') : children(item, 'encoded').find((node) => node.uri === rssContent);
    const articleMarkup = (node) => markup(node, isAtom && (attr(node, 'type') ?? 'text') === 'text').trim();
    const introductionMarkup = articleMarkup(introduction);
    const summary = plainText(introductionMarkup);
    const preferredMarkup = articleMarkup(preferred);
    const content = preferredMarkup || introductionMarkup;
    const contentBaseURL = baseURL(preferredMarkup ? preferred : introduction, url);
    const imageURL = entryImage(item, url, isAtom) ?? firstImage(content, contentBaseURL) ??
      firstImage(introductionMarkup, baseURL(introduction, url));
    const dateText = raw(child(item, 'published') ?? child(item, 'pubDate') ?? child(item, 'updated') ?? child(item, 'date'));
    const suppliedID = raw(child(item, isAtom ? 'id' : 'guid')).trim() || attr(item, 'rdf:about');
    const id = suppliedID || entryLink || legacyEntryID(item, title, dateText, introduction, isAtom);
    if (seen.has(id)) continue;
    seen.add(id);
    const author = child(item, 'author');
    entries.push({
      id, title, link: entryLink, summary, content, contentBaseURL, imageURL,
      author: (raw(child(author, 'name') ?? author) || raw(child(item, 'creator'))).trim() || null,
      publishedAt: date(dateText)
    });
  }
  return { title: plainText(raw(child(channel, 'title'))) || new URL(url).hostname, websiteURL: link(channel, url, isAtom), entries };
}

function legacyEntryID(item, title, dateText, introduction, isAtom) {
  const summary = plainText(raw(introduction));
  const content = plainText(raw(child(item, isAtom ? 'content' : 'encoded'))) || summary;
  return createHash('sha256').update([title, dateText, summary, content].join('\x1f')).digest('hex');
}

export function parseOPML(xml) {
  const root = parseXML(xml);
  const body = child(root, 'body');
  if (root?.name !== 'opml' || !body) throw new Error('OPML を読み込めませんでした。');
  const subscriptions = [];
  const folders = new Set();
  function visit(node, category = '') {
    const title = (attr(node, 'title') || attr(node, 'text') || '').trim();
    const url = attr(node, 'xmlurl');
    const nested = children(node, 'outline');
    if (url !== undefined) subscriptions.push({ url: webURL(url.trim()), title, websiteURL: webURL(attr(node, 'htmlurl')), category });
    else if (!nested.length && title && !attr(node, 'url') && [undefined, 'folder'].includes(attr(node, 'type')?.toLowerCase())) folders.add(title);
    for (const item of nested) visit(item, url !== undefined ? category : title || category);
  }
  for (const item of children(body, 'outline')) visit(item);
  return { subscriptions, folders };
}

export function writeOPML(subscriptions, folders) {
  const groups = new Map(folders.map((folder) => [folder, []]));
  const outlines = [];
  for (const { title, url, websiteURL, category } of subscriptions) {
    const site = websiteURL ? ' htmlUrl="' + escapeXML(websiteURL) + '"' : '';
    const outline = '<outline type="rss" text="' + escapeXML(title) + '" xmlUrl="' + escapeXML(url) + '"' + site + '/>';
    if (category) groups.get(category).push(outline);
    else outlines.push(outline);
  }
  for (const [name, items] of groups) outlines.push('<outline text="' + escapeXML(name) + '">' + items.join('\n') + '</outline>');
  return '<?xml version="1.0" encoding="UTF-8"?>\n<opml version="2.0"><head><title>Folio</title></head><body>\n' + outlines.join('\n') + '\n</body></opml>\n';
}

async function resolveAddress(hostname, signal) {
  const name = hostname.replace(/^\[|\]$/g, '');
  const addresses = isIP(name) ? [{ address: name, family: isIP(name) }] : await Promise.race([
    lookup(name, { all: true }),
    new Promise((_, reject) => signal.addEventListener('abort', () => reject(signal.reason), { once: true }))
  ]);
  const target = addresses.find(({ address }) => isPublicAddress(address));
  if (!target) throw new Error('公開されているフィード URL を入力してください。');
  return target;
}

async function fetchResource(address, signal, accept, sizeLimit = maximumBytes) {
  let url = new URL(address);
  for (let hop = 0; hop <= 5; hop += 1) {
    signal.throwIfAborted();
    const target = await resolveAddress(url.hostname, signal);
    const send = url.protocol === 'https:' ? httpsRequest : httpRequest;
    const response = await new Promise((resolveResponse, reject) => {
      const req = send(url, {
        signal, agent: false, family: target.family, autoSelectFamily: false,
        lookup: (_, options, callback) => options.all
          ? callback(null, [target]) : callback(null, target.address, target.family),
        headers: { Accept: accept }
      }, resolveResponse);
      req.once('error', reject);
      req.end();
    });
    if (response.statusCode >= 300 && response.statusCode < 400 && response.headers.location) {
      const destination = webURL(response.headers.location, url.href);
      response.destroy();
      if (!destination) throw new Error('転送先を確認できません。');
      url = new URL(destination);
      continue;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      response.destroy();
      throw new Error('フィード配信元が HTTP ' + response.statusCode + ' を返しました。');
    }
    let size = 0;
    const chunks = [];
    for await (const chunk of response) {
      size += chunk.length;
      if (size > sizeLimit) throw new Error('受信サイズが上限を超えました。');
      chunks.push(chunk);
    }
    return { bytes: Buffer.concat(chunks), headers: response.headers, url: url.href };
  }
  throw new Error('フィードの転送回数が上限を超えました。');
}

async function fetchDocument(address, signal) {
  const resource = await fetchResource(address, signal, 'application/rss+xml, application/atom+xml, application/xml, text/html, */*;q=0.5');
  return { body: decodeFeedDocument(resource.bytes, resource.headers), url: resource.url };
}

function tagAttributes(tag) {
  return new Map([...tag.matchAll(/([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>]+))/g)]
    .map(([, name, a, b, c]) => [name.toLowerCase(), decodeEntities(a ?? b ?? c)]));
}

function headMarkup(html) {
  return html.replace(/<!--[^]*?-->|<(script|style|template)\b[^>]*>[^]*?<\/\1\s*>/gi, '')
    .split(/<\/head\s*>|<body\b/i, 1)[0];
}

function headLinks(html) {
  return [...headMarkup(html).matchAll(/<link\b(?:[^"'<>]|"[^"]*"|'[^']*')*>/gi)].map(([tag]) => tagAttributes(tag));
}

export function articleImage(html, base) {
  const metadata = [...headMarkup(html).matchAll(/<meta\b(?:[^"'<>]|"[^"]*"|'[^']*')*>/gi)]
    .map(([tag]) => tagAttributes(tag));
  for (const name of ['og:image', 'og:image:url', 'og:image:secure_url', 'twitter:image', 'twitter:image:src']) {
    for (const attrs of metadata) {
      if ((attrs.get('property') ?? attrs.get('name'))?.trim().toLowerCase() !== name) continue;
      const url = webURL(attrs.get('content'), base);
      if (url) return url;
    }
  }
  return null;
}

export async function fetchArticleImage(address) {
  try {
    const url = webURL(address);
    if (!url) return null;
    const signal = AbortSignal.timeout(5_000);
    const result = await fetchResource(url, signal, 'text/html, application/xhtml+xml');
    if (!/^(?:text\/html|application\/xhtml\+xml)(?:;|$)/i.test(result.headers['content-type'] ?? '')) return null;
    return articleImage(decodeFeedDocument(result.bytes, result.headers), result.url);
  } catch {
    return null;
  }
}

function discoveredFeeds(html, base) {
  const candidates = [];
  for (const attrs of headLinks(html)) {
    if (!attrs.get('rel')?.toLowerCase().split(/\s+/).includes('alternate')) continue;
    if (!/(rss|atom|rdf)\+xml/i.test(attrs.get('type') ?? '')) continue;
    const url = webURL(attrs.get('href'), base);
    if (url && url !== base) candidates.push(url);
  }
  return [...new Set(candidates)].slice(0, 5);
}

const imageTypes = new Set(['image/x-icon', 'image/vnd.microsoft.icon', 'image/png', 'image/gif', 'image/jpeg', 'image/webp', 'image/avif']);
export async function fetchFavicon(address) {
  const signal = AbortSignal.timeout(6_000);
  const root = new URL('/favicon.ico', address).href;
  async function image(url) {
    try {
      const sizeLimit = 256 * 1024;
      const result = await fetchResource(url, signal, 'image/*', sizeLimit);
      const type = result.headers['content-type']?.split(';')[0].trim().toLowerCase();
      if (imageTypes.has(type) && result.bytes.length) return { type, bytes: decompress(result.bytes, result.headers, sizeLimit) };
    } catch { /* Try the next icon when available. */ }
    return null;
  }
  const standard = await image(root);
  if (standard || signal.aborted) return standard;
  try {
    const page = await fetchDocument(address, signal);
    const icons = new Set(headLinks(page.body).filter((link) =>
      /(?:^|\s)(?:icon|apple-touch-icon)(?:\s|$)/i.test(link.get('rel') ?? '') &&
      (!link.has('type') || imageTypes.has(link.get('type').toLowerCase()))
    ).map((link) => webURL(link.get('href'), page.url)));
    for (const candidate of [...icons].filter((url) => url && url !== root).slice(0, 3)) {
      const found = await image(candidate);
      if (found || signal.aborted) return found;
    }
  } catch { /* Fall back to the reader's default icon. */ }
  return null;
}

export async function fetchFeed(address) {
  const signal = AbortSignal.timeout(12_000);
  const document = await fetchDocument(address, signal);
  try {
    return { url: document.url, ...parseFeed(document.body, document.url) };
  } catch (error) {
    for (const candidate of discoveredFeeds(document.body, document.url)) {
      try {
        const feed = await fetchDocument(candidate, signal);
        return { url: feed.url, ...parseFeed(feed.body, feed.url) };
      } catch {
        signal.throwIfAborted();
      }
    }
    throw new Error('RSS・Atom フィードを見つけられませんでした。', { cause: error });
  }
}
