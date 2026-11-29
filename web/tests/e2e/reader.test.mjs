import assert from 'node:assert/strict';
import { test } from 'node:test';
import { chromium, webkit } from 'playwright';
import { createHTTPServer } from '../../src/server/http.mjs';
import { createLibrary } from '../../src/server/library.mjs';

const host = '127.0.0.1';
const token = 'fixture-only-token';
const options = {
  token, networks: ['127.0.0.1/32'], staticRoot: new URL('../../dist/', import.meta.url),
  loadIcon: async () => ({
    type: 'image/png',
    bytes: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aW2QAAAAASUVORK5CYII=', 'base64')
  })
};

test('PC とスマホで記事を読み、停止時はエラーになり、復帰時は状態を再取得する', async () => {
  const library = createLibrary(':memory:', { fetchFeed: async (url) => ({
    url, title: '制作ノート', websiteURL: url, entries: [
      { id: 'a', title: '記事 A', content: 'A の本文', summary: '' },
      { id: 'b', title: '記事 B', content: 'B の本文', summary: '' }
    ]
  }) });
  await library.execute({ operation: 'add', url: 'https://example.org/rss', folder: '制作' });
  const [, b] = library.state().snapshot.articles;
  const boot = async (port) => {
    const hosts = [];
    const server = createHTTPServer({ ...options, library, hosts });
    await server.listen({ host, port });
    const selectedPort = server.server.address().port;
    hosts.push(host + ':' + selectedPort);
    return { server, port: selectedPort };
  };
  const browser = await (process.env.FOLIO_BROWSER === 'webkit' ? webkit : chromium).launch();
  let server;
  try {
    let port;
    ({ server, port } = await boot(0));
    const base = 'http://' + host + ':' + port;
    const page = await browser.newPage({ viewport: { width: 1280, height: 820 } });
    const signIn = async (screen) => {
      await screen.goto(base);
      await screen.getByLabel('接続キー').fill(token);
      await screen.getByRole('button', { name: '接続する' }).click();
      await screen.getByRole('heading', { name: 'すべての記事' }).waitFor();
    };
    await signIn(page);
    const sidebar = page.getByRole('navigation', { name: '購読先' });
    await sidebar.locator('.feed-mark img').evaluate((icon) => icon.decode());
    await page.getByRole('button', { name: /記事 A/ }).locator('.feed-mark img').evaluate((icon) => icon.decode());
    const originalWidth = (await sidebar.boundingBox()).width;
    const divider = page.getByRole('separator', { name: 'サイドバーの幅' });
    const handle = await divider.boundingBox();
    await page.mouse.move(handle.x + handle.width / 2, handle.y + 100);
    await page.mouse.down();
    await page.mouse.move(handle.x + 40, handle.y + 100);
    await page.mouse.up();
    assert.ok((await sidebar.boundingBox()).width > originalWidth);
    await page.getByRole('button', { name: /記事 A/ }).click();
    await page.getByRole('heading', { name: '記事 A' }).waitFor();
    assert.equal(library.state().snapshot.articles[0].isRead, true);
    const response = await fetch(base + '/api/commands', {
      method: 'POST',
      headers: { authorization: 'Bearer ' + token, 'content-type': 'application/json' },
      body: JSON.stringify({ operation: 'read', articleID: b.subscriptionID.toUpperCase() + '/' + b.entry.id, value: true })
    });
    assert.equal(response.status, 200);
    await page.getByRole('button', { name: /記事 B/ }).waitFor({ state: 'hidden' });

    await server?.close();
    await page.getByRole('heading', { name: '共通サーバーに接続できません' }).waitFor();
    await page.getByRole('heading', { name: '記事 A' }).waitFor({ state: 'hidden' });
    ({ server } = await boot(port));
    await page.getByRole('button', { name: '再接続' }).click();
    await page.getByRole('heading', { name: 'すべての記事' }).waitFor();
    await page.getByRole('button', { name: /記事 B/ }).waitFor({ state: 'hidden' });
    await page.getByRole('button', { name: '購読を管理' }).click();
    await page.locator('input[type=file]').setInputFiles({
      name: 'Folio.opml', mimeType: 'text/xml',
      buffer: Buffer.from('<opml><body><outline text="空のフォルダ"/></body></opml>')
    });
    await page.getByRole('dialog').locator('.manage-row > span').filter({ hasText: /^空のフォルダ$/ }).waitFor();
    const exported = await page.request.get(base + '/api/library.opml');
    assert.match(await exported.text(), /text="空のフォルダ"/);
    await page.getByRole('button', { name: '閉じる' }).click();

    const mobile = await browser.newPage({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
    await library.execute({ operation: 'read', articleID: b.subscriptionID + '/' + b.entry.id, value: false });
    await signIn(mobile);
    await mobile.getByRole('button', { name: /記事 B/ }).click();
    await mobile.getByRole('heading', { name: '記事 B' }).waitFor();
    await mobile.getByRole('button', { name: '記事一覧に戻る' }).click();
    await mobile.getByRole('heading', { name: 'すべての記事' }).waitFor();
    assert.ok(await mobile.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth));
  } finally {
    await browser.close();
    await server?.close();
    await library.close();
  }
});
