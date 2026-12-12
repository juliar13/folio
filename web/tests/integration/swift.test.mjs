import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { createHTTPServer } from '../../src/server/http.mjs';
import { createLibrary } from '../../src/server/library.mjs';

test('Swift の実クライアントが共通サーバーを読み、Web と同じ記事の既読を書き込む', async () => {
  const token = 'swift-api-fixture';
  let publishedAt;
  const library = createLibrary(':memory:', {
    now: () => 1_800_000_000_000,
    fetchFeed: async (url) => ({
      url, title: 'Folio', websiteURL: null,
      entries: [{ id: 'a', title: '共通 API の記事', content: 'テスト本文', summary: '', publishedAt }]
    })
  });
  await library.execute({ operation: 'add', url: 'https://example.org/rss' });
  publishedAt = 1_800_086_400_000;
  await library.execute({ operation: 'refresh' });
  const hosts = [];
  const server = createHTTPServer({ library, token, hosts, networks: ['127.0.0.1/32'] });
  try {
    const address = await server.listen({ host: '127.0.0.1', port: 0 });
    hosts.push(new URL(address).host);
    const run = promisify(execFile);
    const result = await run('swift', ['test', '--disable-sandbox', '--filter', 'matchesTheWebServerWireFormat'], {
      cwd: fileURLToPath(new URL('../../../', import.meta.url)),
      env: { ...process.env, FOLIO_TEST_SERVER: address, FOLIO_TEST_KEY: token },
      timeout: 180_000
    });
    assert.match(result.stdout + result.stderr, /matchesTheWebServerWireFormat\(\) passed/);
    assert.equal(library.state().snapshot.articles[0].isRead, true);
    assert.equal(library.state().snapshot.ignoreUpdatedArticles, true);
  } finally {
    await server.close();
    await library.close();
  }
});
