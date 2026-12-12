import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { feedAddress, fetchFeed as downloadFeed, parseOPML, writeOPML } from './feeds.mjs';

const colors = ['green', 'blue', 'orange', 'purple', 'rose', 'gold'];
const symbol = 'dot.radiowaves.up.forward';
const folderName = (value) => typeof value === 'string' ? value.trim() : '';
const migrations = ['001-library.sql', '002-article-list-date.sql'].map((file) =>
  readFileSync(new URL('../../db/migrations/' + file, import.meta.url), 'utf8'));

export class RequestError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function validateFolder(name) {
  if (!name || name.length > 120) throw new RequestError(422, 'フォルダ名を 1〜120 文字で入力してください。');
  return name;
}

function parts(id) {
  if (typeof id !== 'string' || id[36] !== '/') throw new RequestError(404, '記事が見つかりません。');
  return [id.slice(0, 36).toLowerCase(), id.slice(37)];
}

export function createLibrary(filename, { fetchFeed = downloadFeed, now = Date.now } = {}) {
  const db = new DatabaseSync(filename);
  db.exec('PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 3000; PRAGMA foreign_keys = ON;');
  db.exec('BEGIN IMMEDIATE');
  try {
    const version = db.prepare('PRAGMA user_version').get().user_version;
    if (version > migrations.length || version < 0) throw new Error('このバージョンではライブラリを開けません。');
    for (const migration of migrations.slice(version)) db.exec(migration);
    db.exec('COMMIT');
  } catch (error) {
    db.exec('ROLLBACK');
    db.close();
    throw error;
  }

  let refreshing;
  const meta = db.prepare('SELECT revision, refreshed_at AS lastRefresh, ignore_updated_articles AS ignoreUpdatedArticles FROM library');
  const folders = db.prepare('SELECT name FROM folders ORDER BY name');
  const feeds = db.prepare("SELECT id, url, title, website_url AS websiteURL, coalesce(folder, '') AS category, tint FROM subscriptions ORDER BY rowid");
  const articles = db.prepare('SELECT feed_id AS subscriptionID, entry, received_at AS receivedAt, is_read AS isRead, is_saved AS isSaved, original_list_date AS originalListDate FROM articles ORDER BY rowid');
  const findFolder = db.prepare('SELECT name FROM folders WHERE name = ?');
  const addFolder = db.prepare('INSERT OR IGNORE INTO folders VALUES (?)');
  const findFeed = db.prepare('SELECT id FROM subscriptions WHERE url = ?');
  const findByID = db.prepare('SELECT id FROM subscriptions WHERE id = ?');
  const feedSite = db.prepare('SELECT coalesce(website_url, url) AS address FROM subscriptions WHERE id = ?');
  const insertFeed = db.prepare('INSERT INTO subscriptions (id, url, title, website_url, folder, tint) VALUES (?, ?, ?, ?, ?, ?)');
  const getArticle = db.prepare('SELECT entry, received_at AS receivedAt FROM articles WHERE feed_id = ? AND entry_id = ?');
  const writeArticle = db.prepare(
    'INSERT INTO articles (feed_id, entry_id, entry, received_at, original_list_date) VALUES (?, ?, ?, ?, ?) ' +
    'ON CONFLICT (feed_id, entry_id) DO UPDATE SET entry = excluded.entry, ' +
    'original_list_date = coalesce(articles.original_list_date, excluded.original_list_date)'
  );
  const setIgnoreUpdatedArticles = db.prepare('UPDATE library SET ignore_updated_articles = ?');
  const markRead = db.prepare('UPDATE articles SET is_read = ? WHERE feed_id = ? AND entry_id = ?');
  const markSaved = db.prepare('UPDATE articles SET is_saved = ? WHERE feed_id = ? AND entry_id = ?');
  const getOperation = db.prepare('SELECT request FROM operations WHERE key = ?');
  const writeOperation = db.prepare('INSERT INTO operations VALUES (?, ?, ?)');
  const pruneOperations = db.prepare('DELETE FROM operations WHERE recorded_at < ?');

  function state(knownRevision) {
    const { revision, lastRefresh, ignoreUpdatedArticles } = meta.get();
    if (revision === knownRevision) return { revision };
    return {
      revision,
      snapshot: {
        subscriptions: feeds.all().map((feed) => ({ ...feed, symbol })),
        articles: articles.all().map((article) => ({
          ...article, entry: JSON.parse(article.entry), isRead: Boolean(article.isRead), isSaved: Boolean(article.isSaved)
        })),
        folders: folders.all().map(({ name }) => name), lastRefresh, ignoreUpdatedArticles: Boolean(ignoreUpdatedArticles)
      }
    };
  }

  function transaction(work) {
    db.exec('BEGIN IMMEDIATE');
    let result;
    try {
      result = work();
      db.exec('UPDATE library SET revision = revision + 1; COMMIT;');
    } catch (error) {
      db.exec('ROLLBACK');
      throw error;
    }
    return { ...state(), ...result };
  }

  function register({ url, title, websiteURL, category }) {
    const id = randomUUID();
    if (category) addFolder.run(validateFolder(category));
    const count = db.prepare('SELECT count(*) AS count FROM subscriptions').get().count;
    insertFeed.run(id, url, title || new URL(url).hostname, websiteURL, category || null, colors[count % colors.length]);
    return id;
  }

  function merge(feedID, entries) {
    for (const entry of entries) {
      const old = getArticle.get(feedID, entry.id);
      const previous = old ? JSON.parse(old.entry) : {};
      const updated = { ...entry };
      for (const field of ['link', 'summary', 'content', 'author', 'publishedAt', 'imageURL']) {
        if (entry[field] === undefined || entry[field] === null || entry[field] === '') {
          updated[field] = previous[field] ?? entry[field];
        }
      }
      if (!entry.content) updated.contentBaseURL = previous.contentBaseURL;
      const previousDate = previous.publishedAt ?? old?.receivedAt;
      const updatedDate = updated.publishedAt ?? old?.receivedAt;
      const originalListDate = old && previousDate !== updatedDate ? previousDate : null;
      writeArticle.run(feedID, entry.id, JSON.stringify(updated), now(), originalListDate);
    }
  }

  async function add(action) {
    const url = feedAddress(action.url);
    if (!url) throw new RequestError(422, 'Web サイトまたはフィードの URL を入力してください。');
    if (findFeed.get(url)) throw new RequestError(409, 'このフィードはすでに購読しています。');
    const category = folderName(action.folder);
    const selectedFolder = category && findFolder.get(category);
    let feed;
    try {
      feed = await fetchFeed(url);
    } catch (error) {
      throw new RequestError(422, error.message || 'フィードを取得できませんでした。');
    }
    return transaction(() => {
      if (findFeed.get(feed.url)) throw new RequestError(409, 'このフィードはすでに購読しています。');
      if (selectedFolder && !findFolder.get(category)) throw new RequestError(409, '指定されたフォルダが見つかりません。');
      const subscriptionID = register({ ...feed, category });
      merge(subscriptionID, feed.entries);
      return { subscriptionID };
    });
  }

  async function refreshAll() {
    const targets = feeds.all();
    if (!targets.length) return state();
    const results = [];
    for (let index = 0; index < targets.length; index += 5) {
      results.push(...await Promise.allSettled(targets.slice(index, index + 5).map(({ url }) => fetchFeed(url))));
    }
    return transaction(() => {
      let successes = 0;
      const failures = [];
      for (const [index, result] of results.entries()) {
        const target = targets[index];
        if (!findByID.get(target.id)) continue;
        if (result.status === 'rejected') {
          failures.push(target.title);
          continue;
        }
        const feed = result.value;
        db.prepare('UPDATE subscriptions SET title = ?, website_url = coalesce(?, website_url) WHERE id = ?')
          .run(feed.title, feed.websiteURL, target.id);
        merge(target.id, feed.entries);
        successes += 1;
      }
      if (successes) db.prepare('UPDATE library SET refreshed_at = ?').run(now());
      return failures.length
        ? { warning: failures.length + ' 件のフィードを更新できませんでした（' + failures.slice(0, 3).join('、') + '）。' }
        : {};
    });
  }

  async function execute(action) {
    if (!action || typeof action !== 'object') throw new RequestError(422, '操作を確認してください。');
    const operation = action.operation;
    if (operation === 'add') return add(action);
    if (operation === 'refresh') {
      refreshing ??= refreshAll().finally(() => { refreshing = undefined; });
      return refreshing;
    }
    if (operation === 'setIgnoreUpdatedArticles') {
      if (typeof action.value !== 'boolean') throw new RequestError(422, 'フィード更新の設定を確認してください。');
      return transaction(() => { setIgnoreUpdatedArticles.run(Number(action.value)); });
    }
    if (operation === 'import') {
      let outline;
      try {
        if (typeof action.xml !== 'string') throw new Error();
        outline = parseOPML(action.xml);
      } catch {
        throw new RequestError(422, 'OPML ファイルを読み込めませんでした。');
      }
      return transaction(() => {
        for (const folder of outline.folders) addFolder.run(validateFolder(folder));
        let added = 0;
        for (const subscription of outline.subscriptions) {
          if (!subscription.url || findFeed.get(subscription.url)) continue;
          register(subscription);
          added += 1;
        }
        return { added, skipped: outline.subscriptions.length - added };
      });
    }

    const folder = folderName(action.folder);
    const name = folderName(action.name);
    if (['read', 'readMany', 'save'].includes(operation)) {
      if (typeof action.value !== 'boolean') throw new RequestError(422, '記事の状態を確認してください。');
      const ids = operation === 'readMany' ? action.ids : [action.articleID];
      if (!Array.isArray(ids) || ids.length > 20_000) throw new RequestError(422, '記事の選択を確認してください。');
      const key = typeof action.key === 'string' && action.key.length <= 100 ? action.key : null;
      const request = JSON.stringify([operation, ids, action.value]);
      const previous = key && getOperation.get(key);
      if (previous) {
        if (previous.request !== request) throw new RequestError(409, '操作の識別子が重複しました。');
        return state();
      }
      const write = operation === 'save' ? markSaved : markRead;
      return transaction(() => {
        for (const id of ids) {
          const result = write.run(Number(action.value), ...parts(id));
          if (!result.changes && operation !== 'readMany') throw new RequestError(404, '記事が見つかりません。');
        }
        if (key) {
          const timestamp = now();
          pruneOperations.run(timestamp - 86_400_000);
          writeOperation.run(key, request, timestamp);
        }
      });
    }

    if (operation === 'createFolder' || operation === 'renameFolder') {
      validateFolder(name);
      if (operation === 'renameFolder' && !findFolder.get(folder)) throw new RequestError(404, '指定されたフォルダが見つかりません。');
      if (operation === 'renameFolder' && folder === name) return state();
      if (findFolder.get(name)) throw new RequestError(409, '同じ名前のフォルダがすでにあります。');
      return transaction(() => {
        if (operation === 'createFolder') addFolder.run(name);
        else db.prepare('UPDATE folders SET name = ? WHERE name = ?').run(name, folder);
      });
    }
    if (operation === 'deleteFolder') {
      if (!findFolder.get(folder)) throw new RequestError(404, '指定されたフォルダが見つかりません。');
      return transaction(() => { db.prepare('DELETE FROM folders WHERE name = ?').run(folder); });
    }
    if (operation === 'moveFeed' || operation === 'deleteFeed') {
      const id = typeof action.id === 'string' ? action.id.toLowerCase() : '';
      if (!findByID.get(id)) throw new RequestError(404, '購読先が見つかりません。');
      return transaction(() => {
        if (operation === 'deleteFeed') db.prepare('DELETE FROM subscriptions WHERE id = ?').run(id);
        else {
          if (folder) addFolder.run(validateFolder(folder));
          db.prepare('UPDATE subscriptions SET folder = ? WHERE id = ?').run(folder || null, id);
        }
      });
    }
    throw new RequestError(400, '操作が見つかりません。');
  }

  return {
    state, execute,
    feedSite: (id) => feedSite.get(id)?.address,
    articleEntry(id) {
      if (typeof id !== 'string' || id[36] !== '/') return null;
      const article = getArticle.get(...parts(id));
      return article ? JSON.parse(article.entry) : null;
    },
    exportOPML: () => writeOPML(feeds.all(), folders.all().map(({ name }) => name)),
    close() {
      if (refreshing) return refreshing.finally(() => db.close());
      db.close();
    }
  };
}
