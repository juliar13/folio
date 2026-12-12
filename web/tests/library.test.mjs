import assert from 'node:assert/strict';
import { copyFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { gzipSync } from 'node:zlib';
import { createLibrary } from '../src/server/library.mjs';
import { articleImage, decodeFeedDocument, parseFeed } from '../src/server/feeds.mjs';
import { createHandler, listenerConfigs } from '../src/server/http.mjs';

const address = 'https://example.org/rss';
const feedXML = '<rss version="2.0"><channel><title>制作</title><link>https://example.org/</link><item><guid>a</guid><title>記事 A</title><description><![CDATA[<p>本文です</p>]]></description></item><item><guid>b</guid><title>記事 B</title></item></channel></rss>';
const fetchFeed = async (url) => ({ url, ...parseFeed(feedXML, url) });
const articleID = (article) => article.subscriptionID.toUpperCase() + '/' + article.entry.id;

test('配信元の画像指定を優先し、本文中の関連画像をカバーにしない', () => {
  const page = 'https://news.example.org/articles/feature';
  assert.equal(articleImage(`<head>
    <!-- <meta property="og:image" content="/comment.jpg"> -->
    <script>const example = '<body><meta property="og:image" content="/example.jpg">';</script>
    <meta name="twitter:image:src" content="/alternate.jpg">
    <meta content="../photo.jpg?w=900&amp;q=90" property="OG:IMAGE">
    </head><body><img src="/ad.jpg"></body>`, page), 'https://news.example.org/photo.jpg?w=900&q=90');
  assert.equal(articleImage(`<head><meta property="og:image" content="data:image/png,invalid">
    <meta name="twitter:image" content="//img.example.org/photo.jpg"></head>`, page), 'https://img.example.org/photo.jpg');
  assert.equal(articleImage('<body><meta property="og:image" content="/related.jpg"></body>', page), null);
});

test('認証済みの端末が保存済み記事の代表画像を取得できる', async (t) => {
  const original = 'https://example.org/articles/feature';
  const photo = 'https://example.org/photos/feature.jpg';
  const library = createLibrary(':memory:', { fetchFeed: async (url) => ({
    url, title: '配信元', websiteURL: 'https://example.org/', entries: [
      { id: 'old / feature', title: '抜粋の記事', content: '配信元の抜粋', link: original },
      { id: 'with-photo', title: '写真付き', content: 'すでに写真あり', link: original, imageURL: photo }
    ]
  }) });
  t.after(() => library.close());
  const { snapshot } = await library.execute({ operation: 'add', url: address });
  const requests = [];
  const handler = createHandler({
    library, token: 'fixture-token', hosts: ['127.0.0.1:8787'], networks: ['127.0.0.1/32'],
    loadArticleImage: async (url) => {
      requests.push(url);
      return photo;
    }
  });
  const get = (id, authorized = true) => handler({
    method: 'GET', path: '/api/article-image?' + new URLSearchParams({ id }), address: '127.0.0.1',
    headers: { host: '127.0.0.1:8787', authorization: authorized ? 'Bearer fixture-token' : undefined }
  });
  const [excerpt, withPhoto] = snapshot.articles;
  assert.equal((await get(articleID(excerpt), false)).status, 401);
  assert.equal((await get(articleID(excerpt) + '/unknown')).status, 404);
  assert.deepEqual((await get(articleID(withPhoto))).body, { imageURL: photo });
  assert.deepEqual((await get(articleID(excerpt))).body, { imageURL: photo });
  assert.deepEqual(requests, [original]);
  assert.deepEqual(library.state().snapshot, snapshot);
});

test('購読先のファビコンを認証済みの画面に返し、フィードごとにキャッシュする', async () => {
  const library = createLibrary(':memory:', { fetchFeed });
  try {
    const { subscriptionID: id } = await library.execute({ operation: 'add', url: address });
    const requests = [];
    const handler = createHandler({
      library, token: 'fixture-token', hosts: ['127.0.0.1:8787'], networks: ['127.0.0.1/32'],
      loadIcon: async (url) => {
        requests.push(url);
        return { type: 'image/png', bytes: Buffer.from([137, 80, 78, 71]) };
      }
    });
    const get = (authenticated, feed = id) => handler({
      method: 'GET', path: '/api/feeds/' + feed + '/icon', address: '127.0.0.1',
      headers: { host: '127.0.0.1:8787', authorization: authenticated ? 'Bearer fixture-token' : undefined }
    });
    assert.equal((await get(false)).status, 401);
    assert.equal((await get(true, 'unknown')).status, 404);
    const icon = await get(true);
    assert.equal(icon.status, 200);
    assert.equal(icon.headers['Content-Type'], 'image/png');
    assert.deepEqual((await get(true)).body, icon.body);
    assert.deepEqual(requests, ['https://example.org/']);
  } finally {
    library.close();
  }
});

test('Mac と Web が同じ記事を読み、変更を反対側から取得できる', async () => {
  const library = createLibrary(':memory:', { fetchFeed });
  try {
    await library.execute({ operation: 'add', url: address });
    const [a, b] = library.state().snapshot.articles;
    assert.equal(a.entry.content, '<p>本文です</p>');
    const first = await library.execute({ operation: 'read', articleID: articleID(a), value: true, key: 'mac-1' });
    assert.equal(library.state(first.revision).snapshot, undefined);
    assert.equal(library.state().snapshot.articles[0].isRead, true);
    await library.execute({ operation: 'read', articleID: articleID(b), value: true, key: 'web-1' });
    await library.execute({ operation: 'read', articleID: articleID(a), value: false, key: 'web-2' });
    await library.execute({ operation: 'read', articleID: articleID(a), value: true, key: 'mac-1' });
    assert.deepEqual(library.state().snapshot.articles.map((article) => article.isRead), [false, true]);
  } finally {
    library.close();
  }
});

test('再取得と再起動が、重複を作らず既読・保存を保持する', async () => {
  const directory = mkdtempSync(join(tmpdir(), 'folio-test-'));
  const path = join(directory, 'library.sqlite');
  let library = createLibrary(path, { fetchFeed });
  try {
    await library.execute({ operation: 'add', url: address });
    const a = library.state().snapshot.articles[0];
    await library.execute({ operation: 'read', articleID: articleID(a), value: true });
    await library.execute({ operation: 'save', articleID: articleID(a), value: true });
    await library.execute({ operation: 'refresh' });
    library.close();
    const restored = join(directory, 'restored.sqlite');
    copyFileSync(path, restored);
    library = createLibrary(restored, { fetchFeed });
    const state = library.state().snapshot;
    assert.equal(state.articles.length, 2);
    assert.equal(state.articles[0].isRead, true);
    assert.equal(state.articles[0].isSaved, true);
  } finally {
    library.close();
    rmSync(directory, { recursive: true, force: true });
  }
});

test('Atom の名前空間、相対リンク、本文を扱う', () => {
  const document = parseFeed('<a:feed xmlns:a="http://www.w3.org/2005/Atom" xml:base="/blog/">' +
    '<a:title>Folio</a:title><a:entry><a:id>atom-a</a:id><a:title>Atom</a:title><a:link href="a"/>' +
    '<a:content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml"><p><strong>本文</strong></p></div></a:content>' +
    '</a:entry></a:feed>', 'https://example.org/feed.xml');
  assert.equal(document.entries[0].link, 'https://example.org/blog/a');
  assert.match(document.entries[0].content, /<p><strong>本文<\/strong><\/p>/);
  assert.equal(document.entries[0].contentBaseURL, 'https://example.org/blog/');
});

test('フィード更新で既存の記事を重複させずに画像と本文の書式を取得する', async () => {
  let xml = feedXML;
  const library = createLibrary(':memory:', { fetchFeed: async (url) => ({ url, ...parseFeed(xml, url) }) });
  try {
    await library.execute({ operation: 'add', url: address });
    const [a] = library.state().snapshot.articles;
    await library.execute({ operation: 'read', articleID: articleID(a), value: true });
    await library.execute({ operation: 'save', articleID: articleID(a), value: true });
    xml = `<rss xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>制作</title>
      <item><guid>a</guid><title>記事 A</title>
      <description><![CDATA[<p><img src="/photo.jpg"></p>記事の冒頭 […] ]]></description>
      <content:encoded><![CDATA[<p><img src="/photo.jpg" alt="写真"></p><p><strong>記事の冒頭</strong>、本文</p>]]></content:encoded>
      </item></channel></rss>`;
    await library.execute({ operation: 'refresh' });
    const updated = library.state().snapshot.articles.filter(({ entry }) => entry.id === 'a');
    assert.equal(updated.length, 1);
    assert.equal(updated[0].isRead, true);
    assert.equal(updated[0].isSaved, true);
    assert.equal(updated[0].entry.imageURL, 'https://example.org/photo.jpg');
    assert.match(updated[0].entry.content, /<img src="\/photo.jpg" alt="写真">.*<strong>記事の冒頭<\/strong>/);
    assert.equal(updated[0].entry.summary, '記事の冒頭 […]');
  } finally {
    library.close();
  }
});

test('更新した記事の初回の日付と設定を共通ライブラリに保存する', async () => {
  const directory = mkdtempSync(join(tmpdir(), 'folio-test-'));
  const path = join(directory, 'library.sqlite');
  const originalDate = 1_800_000_000_000;
  const revisedDate = originalDate + 86_400_000;
  let entries = [{ id: 'a', title: '初版', content: '', summary: '' }];
  const options = {
    now: () => originalDate,
    fetchFeed: async (url) => ({ url, title: '制作', websiteURL: null, entries })
  };
  let library = createLibrary(path, options);
  try {
    const added = await library.execute({ operation: 'add', url: address });
    assert.equal(added.snapshot.ignoreUpdatedArticles, false);
    const [original] = added.snapshot.articles;
    await library.execute({ operation: 'read', articleID: articleID(original), value: true });
    await library.execute({ operation: 'save', articleID: articleID(original), value: true });
    entries = [{ id: 'a', title: '更新版', content: '最新の本文', summary: '', publishedAt: revisedDate }];
    const refreshed = await library.execute({ operation: 'refresh' });
    assert.equal(refreshed.snapshot.articles[0].entry.publishedAt, revisedDate);
    assert.equal(refreshed.snapshot.articles[0].originalListDate, originalDate);
    await assert.rejects(library.execute({ operation: 'setIgnoreUpdatedArticles', value: 'true' }), { status: 422 });
    const configured = await library.execute({ operation: 'setIgnoreUpdatedArticles', value: true });
    assert.equal(library.state(refreshed.revision).snapshot.ignoreUpdatedArticles, true);
    assert.equal(library.state(configured.revision).snapshot, undefined);
    library.close();
    library = createLibrary(path, options);
    entries = [
      { ...entries[0], publishedAt: revisedDate + 1000 },
      { id: 'b', title: '新規', content: '', summary: '', publishedAt: revisedDate }
    ];
    const { snapshot } = await library.execute({ operation: 'refresh' });
    assert.equal(snapshot.ignoreUpdatedArticles, true);
    const [updated, fresh] = snapshot.articles;
    assert.equal(updated.originalListDate, originalDate);
    assert.equal(updated.entry.publishedAt, revisedDate + 1000);
    assert.equal(updated.entry.content, '最新の本文');
    assert.equal(updated.isRead, true);
    assert.equal(updated.isSaved, true);
    assert.equal(fresh.originalListDate, null);
    assert.equal((await library.execute({ operation: 'setIgnoreUpdatedArticles', value: false }))
      .snapshot.ignoreUpdatedArticles, false);
  } finally {
    library.close();
    rmSync(directory, { recursive: true, force: true });
  }
});

test('圧縮されたフィードと UTF-16 のバイト列を解釈できる', () => {
  assert.equal(decodeFeedDocument(gzipSync(feedXML), { 'content-encoding': 'gzip' }), feedXML);
  const utf16 = Buffer.concat([Buffer.from([255, 254]), Buffer.from(feedXML, 'utf16le')]);
  assert.equal(decodeFeedDocument(utf16, {}), feedXML);
});

test('OPML の往復、重複排除、空フォルダを扱う', async () => {
  const library = createLibrary(':memory:', { fetchFeed });
  const xml = '<opml><body><outline text="制作"><outline text="例" xmlUrl="' + address + '"/></outline><outline text="空"/></body></opml>';
  try {
    assert.equal((await library.execute({ operation: 'import', xml })).added, 1);
    assert.equal((await library.execute({ operation: 'import', xml })).skipped, 1);
    assert.match(library.exportOPML(), /text="空"/);
    await library.execute({ operation: 'renameFolder', folder: '制作', name: '開発' });
    assert.equal(library.state().snapshot.subscriptions[0].category, '開発');
    await library.execute({ operation: 'deleteFolder', folder: '開発' });
    assert.equal(library.state().snapshot.subscriptions[0].category, '');
  } finally {
    library.close();
  }
});

test('許可した LAN からの認証済み要求だけがライブラリを取得できる', async () => {
  const library = createLibrary(':memory:', { fetchFeed });
  const handler = createHandler({
    library, token: 'fixture-token', hosts: ['192.168.2.3:8787'], networks: ['192.168.2.0/24']
  });
  const request = (headers, address = '192.168.2.5') => handler({
    method: 'GET', path: '/api/library', address, headers: { host: '192.168.2.3:8787', ...headers }
  });
  try {
    assert.equal((await request({})).status, 401);
    assert.equal((await request({ authorization: 'Bearer fixture-token' })).status, 200);
    assert.equal((await request({ authorization: 'Bearer fixture-token' }, '10.0.0.4')).status, 403);
    assert.equal((await request({ authorization: 'Bearer fixture-token', host: 'unknown.example' })).status, 403);
    assert.equal((await request({ authorization: 'Bearer fixture-token' })).headers['Cache-Control'], 'no-store');
  } finally {
    library.close();
  }
});

test('LAN を有効にすると、既存のローカル接続と指定した LAN の両方で同じライブラリを読める', async () => {
  const library = createLibrary(':memory:', { fetchFeed });
  const token = 'fixture-token';
  try {
    const local = listenerConfigs({ port: 8787 });
    const configured = listenerConfigs({ host: '192.168.2.3', network: '192.168.2.0/24', port: 8787 });
    assert.deepEqual(local.map(({ host }) => host), ['127.0.0.1']);
    assert.deepEqual(configured.map(({ host }) => host), ['127.0.0.1', '192.168.2.3']);
    const [loopback, lan] = configured.map((config) => createHandler({ library, token, ...config }));
    const request = (handler, host, address) => handler({
      method: 'GET', path: '/api/library', address, headers: { host, authorization: 'Bearer ' + token }
    });
    const localResponse = await request(loopback, 'localhost:8787', '127.0.0.1');
    const lanResponse = await request(lan, '192.168.2.3:8787', '192.168.2.5');
    assert.equal(localResponse.status, 200);
    assert.equal(lanResponse.status, 200);
    assert.deepEqual(lanResponse.body, localResponse.body);
    assert.equal((await request(lan, '192.168.2.3:8787', '192.168.3.5')).status, 403);
    assert.equal((await request(lan, 'localhost:8787', '192.168.2.5')).status, 403);
    assert.equal((await request(loopback, 'localhost:8787', '192.168.2.5')).status, 403);
  } finally {
    library.close();
  }
});
