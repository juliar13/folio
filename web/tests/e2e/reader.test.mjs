import assert from 'node:assert/strict';
import { test } from 'node:test';
import { chromium, webkit } from 'playwright';
import { createHTTPServer } from '../../src/server/http.mjs';
import { createLibrary } from '../../src/server/library.mjs';

const host = '127.0.0.1';
const token = 'fixture-only-token';
// Linux WebKit validates the IDAT checksum when decoding this 1×1 PNG.
const pixelPNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=', 'base64'
);
const options = {
  token, networks: ['127.0.0.1/32'], staticRoot: new URL('../../dist/', import.meta.url),
  loadIcon: async () => ({ type: 'image/png', bytes: pixelPNG })
};

const engine = process.env.FOLIO_BROWSER === 'webkit' ? webkit : chromium;

async function signIn(page, base) {
  await page.goto(base);
  await page.getByLabel('接続キー').fill(token);
  await page.getByRole('button', { name: '接続する' }).click();
  await page.getByRole('heading', { name: 'すべての記事' }).waitFor();
}

async function touchGesture(page) {
  const session = engine === chromium ? await page.context().newCDPSession(page) : null;
  let point;
  let target;
  async function dispatch(type, x, y) {
    point = { x, y };
    const finished = type === 'End' || type === 'Cancel';
    if (session) {
      await session.send('Input.dispatchTouchEvent', {
        type: 'touch' + type,
        touchPoints: finished ? [] : [point]
      });
    } else {
      const touch = { identifier: 1, clientX: x, clientY: y };
      await target.dispatchEvent('touch' + type.toLowerCase(), {
        touches: finished ? [] : [touch],
        targetTouches: finished ? [] : [touch],
        changedTouches: [touch]
      });
    }
  }
  return {
    start(x, y, element = page.locator('.workspace')) {
      target = element;
      return dispatch('Start', x, y);
    },
    move: (x, y) => dispatch('Move', x, y),
    end: () => dispatch('End', point.x, point.y),
    cancel: () => dispatch('Cancel', point.x, point.y),
    async swipe(fromX, fromY, toX, toY) {
      await this.start(fromX, fromY);
      await this.move(toX, toY);
      await this.end();
    }
  };
}

test('Web で共通の設定を反映し、更新された記事を最初の日付で並べ替える', async () => {
  const today = new Date().setHours(0, 0, 0, 0);
  const yesterday = new Date(today).setDate(new Date(today).getDate() - 1);
  let revised = false;
  const library = createLibrary(':memory:', { fetchFeed: async (url) => ({
    url, title: '制作', websiteURL: url, entries: [
      { id: 'a', title: revised ? '改訂記事' : '元の記事', summary: '', content: '',
        publishedAt: revised ? today + 1000 : yesterday },
      { id: 'b', title: '新着記事', summary: '', content: '', publishedAt: today }
    ]
  }) });
  const hosts = [];
  const server = createHTTPServer({ ...options, library, hosts });
  const browser = await engine.launch();
  try {
    await library.execute({ operation: 'add', url: 'https://example.org/rss' });
    revised = true;
    await library.execute({ operation: 'refresh' });
    const base = await server.listen({ host, port: 0 });
    hosts.push(new URL(base).host);
    const page = await browser.newPage({ viewport: { width: 1280, height: 820 } });
    await signIn(page, base);
    const rows = page.locator('.article-row strong');
    await rows.first().filter({ hasText: '改訂記事' }).waitFor();
    const todayButton = page.getByRole('navigation', { name: '購読先' }).getByRole('button', { name: /^今日/ });
    await todayButton.click();
    assert.deepEqual(await rows.allTextContents(), ['改訂記事', '新着記事']);

    await library.execute({ operation: 'setIgnoreUpdatedArticles', value: true });
    await page.evaluate(() => window.dispatchEvent(new Event('focus')));
    await rows.filter({ hasText: '改訂記事' }).waitFor({ state: 'hidden' });
    assert.deepEqual(await rows.allTextContents(), ['新着記事']);
    await page.getByRole('navigation', { name: '購読先' }).getByRole('button', { name: /^すべての記事/ }).click();
    assert.deepEqual(await rows.allTextContents(), ['新着記事', '改訂記事']);
  } finally {
    await browser.close();
    await server.close();
    library.close();
  }
});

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
  const browser = await engine.launch();
  let server;
  try {
    let port;
    ({ server, port } = await boot(0));
    const base = 'http://' + host + ':' + port;
    const page = await browser.newPage({ viewport: { width: 1280, height: 820 } });
    await signIn(page, base);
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
    await signIn(mobile, base);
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

async function mobileReader(t, entries, serverOptions = {}) {
  const library = createLibrary(':memory:', { fetchFeed: async (url) => ({
    url, title: '制作ノート', websiteURL: url, entries
  }) });
  const hosts = [];
  const server = createHTTPServer({ ...options, ...serverOptions, library, hosts });
  let browser;
  t.after(async () => {
    await browser?.close();
    await server.close();
    await library.close();
  });
  await library.execute({ operation: 'add', url: 'https://example.org/rss' });
  await server.listen({ host, port: 0 });
  hosts.push(host + ':' + server.server.address().port);
  browser = await engine.launch();
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
  await signIn(page, 'http://' + hosts[0]);
  return { library, page, touch: await touchGesture(page) };
}

test('本文内の写真と太字を表示し、同じカバー画像は繰り返さない', async (t) => {
  const photo = 'https://example.org/photo.png';
  const { page } = await mobileReader(t, [{
    id: 'rich', title: '写真の記事', contentBaseURL: 'https://example.org/feed.xml', imageURL: photo,
    link: 'https://example.org/articles/rich', summary: '記事の冒頭 […]',
    content: `<p><img src="/photo.png" alt="本文の写真"></p>
      <p><strong>記事の冒頭</strong>、<a href="/related">関連情報</a></p>
      <img src="javascript:void(0)" alt="無効な画像">
      <script>配信元スクリプト</script>`
  }]);
  await page.route(photo, (route) => route.fulfill({ contentType: 'image/png', body: pixelPNG }));
  await page.getByRole('button', { name: /写真の記事/ }).click();
  const copy = page.locator('.article-copy');
  const image = copy.getByRole('img', { name: '本文の写真' });
  await image.waitFor({ timeout: 2_000 });
  await image.evaluate((element) => element.decode());
  assert.equal(await copy.locator('img').count(), 1);
  assert.equal(await copy.locator('p').first().getByRole('img').count(), 1);
  assert.equal(await copy.locator('strong').innerText(), '記事の冒頭');
  assert.equal(await copy.getByRole('link', { name: '関連情報' }).getAttribute('href'), 'https://example.org/related');
  assert.doesNotMatch(await copy.innerText(), /配信元スクリプト/);
});

test('抜粋だけの保存済み記事にも元記事の写真を表示する', async (t) => {
  const original = 'https://example.org/articles/feature';
  const photo = 'https://example.org/feature.png';
  const { page } = await mobileReader(t, [{
    id: 'excerpt', title: '抜粋の記事', link: original, content: '配信元の抜粋', summary: '配信元の抜粋'
  }], {
    loadArticleImage: async (address) => {
      assert.equal(address, original);
      return photo;
    }
  });
  await page.route(photo, (route) => route.fulfill({ contentType: 'image/png', body: pixelPNG }));
  await page.getByRole('button', { name: /抜粋の記事/ }).click();
  const copy = page.locator('.article-copy');
  const image = copy.getByRole('img', { name: '記事のカバー画像' });
  await image.waitFor({ timeout: 2_000 });
  await image.evaluate((element) => element.decode());
  assert.equal(await copy.locator('img').count(), 1);
  assert.equal(await copy.innerText(), '配信元の抜粋');
});

test('スマホの検索欄でスワイプしても一覧に留まり、検索結果を開ける', async (t) => {
  const { page, touch } = await mobileReader(t, [
    { id: 'a', title: '記事 A', content: '本文 A', summary: '' },
    { id: 'b', title: '記事 B', content: '本文 B', summary: '' }
  ]);
  const search = page.getByRole('textbox', { name: '記事を検索' });
  const box = await search.boundingBox();
  const x = Math.round(box.x + box.width / 2);
  const y = Math.round(box.y + box.height / 2);
  await touch.start(x, y, search);
  for (const dx of [40, 75, 98, 108, 110]) await touch.move(x + dx, y);
  assert.equal(await page.locator('.sidebar').evaluate((pane) => getComputedStyle(pane).visibility), 'hidden');
  await touch.end();
  assert.equal(await page.locator('.workspace').getAttribute('data-page'), 'list');

  await search.fill('記事 A');
  await page.getByRole('button', { name: /記事 B/ }).waitFor({ state: 'hidden' });
  await page.getByRole('button', { name: /記事 A/ }).tap();
  await page.getByRole('heading', { name: '記事 A' }).waitFor();
});

test('スマホの左スワイプで右上の角からページがめくれる', async (t) => {
  const { page, touch } = await mobileReader(t, [
    { id: 'a', title: '記事 A', content: '本文の段落です。\n'.repeat(100), summary: '概要' }
  ]);
  const article = page.getByRole('heading', { name: '記事 A' });
  const currentPage = () => page.locator('.workspace').getAttribute('data-page');
  const waitForPage = (name) => page.locator(`.workspace[data-page="${name}"]`).waitFor({ timeout: 2_000 });

  await touch.swipe(300, 400, 80, 400);
  assert.equal(await currentPage(), 'list');
  await touch.swipe(8, 400, 255, 400);
  assert.equal(await currentPage(), 'list');

  await touch.start(70, 400);
  await touch.move(220, 402);
  assert.equal(await page.locator('.sidebar').evaluate((pane) => getComputedStyle(pane).visibility), 'visible');
  await touch.end();
  await waitForPage('feeds');

  await touch.start(300, 400);
  await touch.move(250, 400);
  const corner = await page.locator('.sidebar').evaluate((pane) => ({
    width: pane.clientWidth,
    height: pane.clientHeight,
    points: Array.from(getComputedStyle(pane).clipPath.matchAll(/([\d.]+)px ([\d.]+)px/g),
      ([, x, y]) => [Number(x), Number(y)])
  }));
  assert.ok(corner.points.some(([x, y]) => y === 0 && x > 0 && x < corner.width));
  assert.ok(corner.points.some(([x, y]) => x === corner.width && y > 0 && y < corner.height));
  assert.ok(corner.points.some(([x, y]) => x === corner.width && y === corner.height));
  await touch.end();
  await page.locator('.sidebar[data-turn]').waitFor({ state: 'detached', timeout: 2_000 });
  assert.equal(await currentPage(), 'feeds');
  await touch.start(300, 400);
  await touch.move(80, 400);
  await touch.cancel();
  await page.locator('.sidebar[data-turn]').waitFor({ state: 'detached', timeout: 2_000 });
  assert.equal(await currentPage(), 'feeds');
  await touch.swipe(300, 400, 80, 400);
  await waitForPage('list');

  await page.getByRole('button', { name: /記事 A/ }).tap();
  await article.waitFor();

  if (engine === chromium) {
    // A fling can keep scrolling after touchend. Finish it before switching panes.
    await page.locator('.reader').evaluate((pane) => {
      pane.addEventListener('scrollend', () => { pane.dataset.scrollEnded = 'true'; }, { once: true });
    });
    await touch.start(175, 650);
    // Slow down before lifting the finger, rather than flinging the last 200px in one frame.
    for (const y of [560, 470, 400, 355, 330, 322, 320]) await touch.move(180, y);
    await touch.end();
    await page.locator('.reader[data-scroll-ended]').waitFor();
  } else {
    await page.locator('.reader').evaluate((pane) => pane.scrollTop = 250);
    await touch.swipe(175, 650, 180, 320);
  }
  assert.equal(await currentPage(), 'reader');
  const scrollTop = () => page.locator('.reader').evaluate((pane) => pane.scrollTop);
  const position = await scrollTop();
  assert.ok(position > 100);
  await page.getByRole('button', { name: '記事一覧に戻る' }).dispatchEvent('click');
  await waitForPage('list');
  await touch.swipe(300, 400, 70, 400);
  await waitForPage('reader');
  await article.waitFor();
  assert.ok(Math.abs(await scrollTop() - position) < 1, '記事に戻ったときにスクロール位置が変わりました');

  await page.emulateMedia({ reducedMotion: 'reduce' });
  await page.waitForFunction(() => matchMedia('(prefers-reduced-motion: reduce)').matches, undefined, { timeout: 2_000 });
  await page.getByRole('button', { name: '記事一覧に戻る' }).tap();
  await waitForPage('list');
  await touch.start(300, 400);
  await touch.move(70, 400);
  assert.equal(await page.locator('.reader').evaluate((pane) => getComputedStyle(pane).visibility), 'hidden');
  await touch.end();
  await waitForPage('reader');
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth));
});

test('スマホの本文は右スワイプで前の記事、左スワイプで次の記事へ進む', async (t) => {
  const { library, page, touch } = await mobileReader(t, ['A', 'B', 'C'].map((letter, index) => ({
    id: letter, title: '記事 ' + letter, content: '本文の段落です。\n'.repeat(100), summary: '',
    publishedAt: Date.UTC(2026, 10, 23 - index)
  })));
  const read = (id) => library.state().snapshot.articles.find(({ entry }) => entry.id === id).isRead;
  const reader = page.getByRole('region', { name: '記事本文' });
  const waitForArticle = (letter) => reader.getByRole('heading', { name: '記事 ' + letter }).waitFor({ timeout: 2_000 });
  await page.getByRole('button', { name: /記事 B/ }).tap();
  await waitForArticle('B');
  await reader.evaluate((pane) => pane.scrollTop = 350);

  await touch.start(300, 400);
  await touch.move(220, 400);
  assert.equal(await read('C'), false);
  await touch.cancel();
  await page.locator('[data-screen="reader"][data-turn]').waitFor({ state: 'detached', timeout: 2_000 });
  await waitForArticle('B');
  assert.equal(await read('C'), false);
  assert.equal(await reader.evaluate((pane) => pane.scrollTop), 350);

  await touch.swipe(300, 400, 70, 400);
  await waitForArticle('C');
  assert.equal(await read('C'), true);
  assert.equal(await reader.evaluate((pane) => pane.scrollTop), 0);
  await touch.swipe(300, 400, 70, 400);
  await waitForArticle('C');
  await touch.swipe(70, 400, 300, 400);
  await waitForArticle('B');
  await touch.swipe(70, 400, 300, 400);
  await waitForArticle('A');
  assert.equal(await read('A'), true);
  await touch.swipe(70, 400, 300, 400);
  await waitForArticle('A');

  await page.getByRole('button', { name: '記事一覧に戻る' }).tap();
  await page.getByLabel('並び順').selectOption('oldest');
  await page.getByRole('button', { name: /記事 B/ }).tap();
  await waitForArticle('B');
  await touch.swipe(300, 400, 70, 400);
  await waitForArticle('A');
});

test('購読フィード・フォルダの最後の記事から次へ進もうとしたときだけトーストを表示する', async (t) => {
  const library = createLibrary(':memory:', { fetchFeed: async (url) => ({
    url, title: '制作ノート', websiteURL: url, entries: ['A', 'B'].map((letter, index) => ({
      id: letter, title: '記事 ' + letter, content: '本文 ' + letter, summary: '',
      publishedAt: Date.UTC(2026, 10, 23 - index)
    }))
  }) });
  const hosts = [];
  const server = createHTTPServer({ ...options, library, hosts });
  let browser;
  t.after(async () => {
    await browser?.close();
    await server.close();
    await library.close();
  });
  await library.execute({ operation: 'add', url: 'https://example.org/rss', folder: '技術' });
  await server.listen({ host, port: 0 });
  hosts.push(host + ':' + server.server.address().port);
  const base = 'http://' + hosts[0];
  browser = await engine.launch();

  const desktop = await browser.newPage({ viewport: { width: 1280, height: 820 } });
  await signIn(desktop, base);
  const desktopToast = desktop.locator('.toast');
  const desktopReader = desktop.getByRole('region', { name: '記事本文' });
  await desktop.keyboard.press('j');
  await desktopReader.getByRole('heading', { name: '記事 A' }).waitFor();
  await desktop.keyboard.press('j');
  await desktopReader.getByRole('heading', { name: '記事 B' }).waitFor();
  await desktop.keyboard.press('j');
  assert.equal(await desktopToast.count(), 0);

  const sidebar = desktop.getByRole('navigation', { name: '購読先' });
  await sidebar.locator('.nav-row').filter({ hasText: '技術' }).click();
  await desktop.keyboard.press('j');
  await desktopReader.getByRole('heading', { name: '記事 A' }).waitFor();
  await desktop.keyboard.press('j');
  await desktopReader.getByRole('heading', { name: '記事 B' }).waitFor();
  await desktop.keyboard.press('j');
  await desktopToast.filter({ hasText: '最後の記事です' }).waitFor({ timeout: 2_000 });
  await desktop.keyboard.press('k');
  await desktopReader.getByRole('heading', { name: '記事 A' }).waitFor();
  await desktopToast.waitFor({ state: 'detached', timeout: 2_000 });

  await sidebar.getByRole('button', { name: /^制作ノート/ }).click();
  await desktop.getByRole('button', { name: /記事 B/ }).click();
  await desktopReader.getByRole('heading', { name: '記事 B' }).waitFor();
  await desktop.keyboard.press('j');
  await desktopToast.filter({ hasText: '最後の記事です' }).waitFor({ timeout: 2_000 });
  await desktopToast.waitFor({ state: 'detached', timeout: 4_000 });

  await library.execute({
    operation: 'readMany',
    ids: library.state().snapshot.articles.map((article) => article.subscriptionID + '/' + article.entry.id),
    value: false
  });
  const mobile = await browser.newPage({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
  await signIn(mobile, base);
  const touch = await touchGesture(mobile);
  const mobileToast = mobile.locator('.toast');
  const mobileReaderPane = mobile.getByRole('region', { name: '記事本文' });

  await mobile.getByRole('button', { name: /記事 B/ }).tap();
  await mobileReaderPane.getByRole('heading', { name: '記事 B' }).waitFor();
  await touch.swipe(300, 400, 70, 400);
  assert.equal(await mobileToast.count(), 0);

  await mobile.getByRole('button', { name: '記事一覧に戻る' }).tap();
  await mobile.getByRole('button', { name: '‹ 購読先' }).tap();
  await mobile.getByRole('navigation', { name: '購読先' }).getByRole('button', { name: /^制作ノート/ }).tap();
  await mobile.getByRole('button', { name: /記事 B/ }).tap();
  await mobileReaderPane.getByRole('heading', { name: '記事 B' }).waitFor();
  await touch.swipe(300, 400, 70, 400);
  await mobileToast.filter({ hasText: '最後の記事です' }).waitFor({ timeout: 2_000 });
  await touch.swipe(70, 400, 300, 400);
  await mobileReaderPane.getByRole('heading', { name: '記事 A' }).waitFor();
  await mobileToast.waitFor({ state: 'detached', timeout: 2_000 });
});
