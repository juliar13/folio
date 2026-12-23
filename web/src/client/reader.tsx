import { useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties, type PointerEvent, type ReactNode } from 'react';
import { articleDate, articleID, type Article, type Feed, type Snapshot, type useLibrary } from './library';
import { ArticleCopy, articleText } from './article-copy';
import { useMobilePageTurn, type Page } from './mobile-page-turn';
import { LibraryDialog, type Dialog } from './subscription-dialog';

type Library = ReturnType<typeof useLibrary>;
type Scope = { kind: 'all' | 'today' | 'unread' | 'saved' } | { kind: 'folder' | 'feed'; value: string };
const all: Scope = { kind: 'all' };
const names = {
  all: 'すべての記事', today: '今日の記事', unread: '未読', saved: '保存済み'
};
const scopes = [
  ['all', '▤'], ['today', '◷'], ['unread', '◯'], ['saved', '◇']
] as const;
const fullDate = new Intl.DateTimeFormat('ja', { dateStyle: 'medium', timeStyle: 'short' });
const shortDate = new Intl.DateTimeFormat('ja', { month: 'numeric', day: 'numeric' });

export function FolioMark() {
  return <div className="folio-mark" aria-hidden="true"><i /></div>;
}

function FeedMark({ feed }: { feed?: Feed }) {
  return <span className={'feed-mark ' + (feed?.tint ?? 'green')} aria-hidden="true">
    ◔
    {feed && <img key={feed.id} src={'/api/feeds/' + encodeURIComponent(feed.id) + '/icon'} alt="" loading="lazy"
      onError={(event) => { event.currentTarget.hidden = true; }} />}
  </span>;
}

function scopeEquals(a: Scope, b: Scope) {
  return a.kind === b.kind && (!('value' in a) || ('value' in b && a.value === b.value));
}

const widthLimits = { sidebar: [190, 330], list: [270, 470] } as const;
type Pane = keyof typeof widthLimits;

function paneWidth(pane: Pane, width: number) {
  return Math.min(widthLimits[pane][1], Math.max(widthLimits[pane][0], width));
}

function storedWidth(pane: Pane, fallback: number) {
  try {
    const value = localStorage.getItem('folio-width-' + pane);
    return value && Number.isFinite(Number(value)) ? paneWidth(pane, Number(value)) : fallback;
  } catch {
    return fallback;
  }
}

function Divider({ pane, width, change }: { pane: Pane; width: number; change: (value: number) => void }) {
  const start = useRef<{ x: number; width: number } | null>(null);
  function begin(event: PointerEvent<HTMLDivElement>) {
    if (event.button !== 0) return;
    start.current = { x: event.clientX, width };
    event.currentTarget.setPointerCapture(event.pointerId);
  }
  return <div className="divider" role="separator" aria-orientation="vertical" tabIndex={0}
    aria-label={pane === 'sidebar' ? 'サイドバーの幅' : '記事一覧の幅'}
    aria-valuenow={width} aria-valuemin={widthLimits[pane][0]} aria-valuemax={widthLimits[pane][1]}
    onPointerDown={begin} onPointerMove={(event) => {
      if (start.current) change(start.current.width + event.clientX - start.current.x);
    }} onLostPointerCapture={() => { start.current = null; }} onKeyDown={(event) => {
      if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
        event.preventDefault();
        change(width + (event.key === 'ArrowLeft' ? -12 : 12));
      }
    }} />;
}

export function Reader({ snapshot, library }: { snapshot: Snapshot; library: Library }) {
  const [scope, setScope] = useState<Scope>(all);
  const [mode, setMode] = useState<Page>('list');
  const [selected, setSelected] = useState<string | null>(null);
  const [query, setQuery] = useState('');
  const [oldest, setOldest] = useState(false);
  const [collapsed, setCollapsed] = useState<string[]>([]);
  const [recent, setRecent] = useState<Set<string>>(() => new Set());
  const [dialog, setDialog] = useState<Dialog | null>(null);
  const [toast, setToast] = useState<string | null>(null);
  const [sidebarWidth, setSidebarWidth] = useState(() => storedWidth('sidebar', 230));
  const [listWidth, setListWidth] = useState(() => storedWidth('list', 340));
  const toastTimer = useRef<number | null>(null);
  const search = useRef<HTMLInputElement>(null);
  const readerPane = useRef<HTMLElement>(null);
  const feeds = useMemo(() => new Map(snapshot.subscriptions.map((feed) => [feed.id, feed])), [snapshot.subscriptions]);
  const activeScope = ('value' in scope && ((scope.kind === 'feed' && !feeds.has(scope.value)) ||
    (scope.kind === 'folder' && !snapshot.folders.includes(scope.value)))) ? all : scope;
  const isSubscriptionScope = activeScope.kind === 'feed' || activeScope.kind === 'folder';
  const opened = snapshot.articles.find((article) => articleID(article) === selected);
  const page = mode === 'reader' && !opened ? 'list' : mode;
  const title = 'value' in activeScope
    ? activeScope.kind === 'feed' ? feeds.get(activeScope.value)?.title : activeScope.value
    : names[activeScope.kind];

  useEffect(() => { setRecent(new Set()); }, [snapshot.lastRefresh]);
  useLayoutEffect(() => { readerPane.current?.scrollTo(0, 0); }, [selected]);
  useEffect(() => () => {
    if (toastTimer.current !== null) window.clearTimeout(toastTimer.current);
  }, []);

  function clearToast() {
    if (toastTimer.current !== null) {
      window.clearTimeout(toastTimer.current);
      toastTimer.current = null;
    }
    setToast(null);
  }

  function showToast(text: string) {
    if (toastTimer.current !== null) window.clearTimeout(toastTimer.current);
    setToast(text);
    toastTimer.current = window.setTimeout(() => {
      toastTimer.current = null;
      setToast(null);
    }, 2_200);
  }

  function changePage(nextPage: Page) {
    clearToast();
    setMode(nextPage);
  }

  const unread = new Map<string, number>();
  let totalUnread = 0;
  let saved = 0;
  for (const article of snapshot.articles) {
    if (!article.isRead) {
      totalUnread += 1;
      unread.set(article.subscriptionID, (unread.get(article.subscriptionID) ?? 0) + 1);
    }
    if (article.isSaved) saved += 1;
  }

  function listDate(article: Article) {
    return (snapshot.ignoreUpdatedArticles ? article.originalListDate : undefined) ?? articleDate(article);
  }

  function inScope(article: Article) {
    switch (activeScope.kind) {
      case 'all': case 'unread': return true;
      case 'saved': return article.isSaved;
      case 'today': return new Date(listDate(article)).toDateString() === new Date().toDateString();
      case 'feed': return article.subscriptionID === activeScope.value;
      case 'folder': return feeds.get(article.subscriptionID)?.category === activeScope.value;
    }
  }

  const terms = query.normalize('NFKC').toLocaleLowerCase().trim().split(/\s+/).filter(Boolean);
  const matches = snapshot.articles.filter((article) => {
    if (!inScope(article) || (activeScope.kind !== 'saved' && article.isRead && !recent.has(articleID(article)))) return false;
    if (!terms.length) return true;
    const text = [article.entry.title, article.entry.summary, articleText(article.entry.content),
      article.entry.author, feeds.get(article.subscriptionID)?.title].join(' ').normalize('NFKC').toLocaleLowerCase();
    return terms.every((term) => text.includes(term));
  }).sort(compareArticles);

  function compareArticles(a: Article, b: Article) {
    const order = listDate(b) - listDate(a) || b.receivedAt - a.receivedAt || articleID(a).localeCompare(articleID(b));
    return oldest ? -order : order;
  }

  const firstAtOrAfterOpened = opened ? matches.findIndex((article) => compareArticles(article, opened) >= 0) : -1;
  const previous = opened && matches[(firstAtOrAfterOpened < 0 ? matches.length : firstAtOrAfterOpened) - 1];
  const next = opened && matches.find((article) => compareArticles(article, opened) > 0);
  const { isMobile, workspace, preview } = useMobilePageTurn({
    page, opened, previous, next, dialogOpen: Boolean(dialog), changePage, openArticle: open,
    onReachEnd: () => { if (opened && isSubscriptionScope) showToast('最後の記事です'); }
  });

  function select(next: Scope) {
    clearToast();
    setScope(next);
    setSelected(null);
    setMode('list');
  }

  function remember(id: string) {
    setRecent((ids) => new Set(ids).add(id));
  }

  async function open(article: Article, signal?: AbortSignal) {
    const id = articleID(article);
    const result = await library.execute({ operation: 'read', articleID: id, value: true });
    if (!result) return false;
    remember(id);
    if (signal?.aborted) return false;
    clearToast();
    setSelected(id);
    setMode('reader');
    return true;
  }

  async function toggleRead(article: Article) {
    const id = articleID(article);
    const read = !article.isRead;
    if (await library.execute({ operation: 'read', articleID: id, value: read }) && read) remember(id);
  }

  function toggleSaved(article: Article) {
    void library.execute({ operation: 'save', articleID: articleID(article), value: !article.isSaved });
  }

  async function refresh() {
    if (await library.execute({ operation: 'refresh' })) setRecent(new Set());
  }

  async function markList() {
    const ids = matches.filter((article) => !article.isRead).map(articleID);
    if (ids.length && await library.execute({ operation: 'readMany', ids, value: true })) {
      setRecent((previous) => new Set([...previous, ...ids]));
    }
  }

  useEffect(() => {
    function keyboard(event: KeyboardEvent) {
      if (dialog || event.altKey || event.ctrlKey || event.metaKey || event.isComposing ||
        (event.target as HTMLElement | null)?.closest('input,textarea,select,[contenteditable]')) return;
      const index = matches.findIndex((article) => articleID(article) === selected);
      switch (event.key.toLowerCase()) {
        case 'j': {
          const target = opened ? next : matches[0];
          if (target) void open(target);
          else if (opened && isSubscriptionScope) showToast('最後の記事です');
          break;
        }
        case 'k': if (matches[index < 0 ? matches.length - 1 : index - 1]) void open(matches[index < 0 ? matches.length - 1 : index - 1]); break;
        case 'm': if (opened) void toggleRead(opened); break;
        case 's': if (opened) toggleSaved(opened); break;
        case 'v': if (opened?.entry.link) window.open(opened.entry.link, '_blank', 'noopener,noreferrer'); break;
        case 'r': void refresh(); break;
        case '/': search.current?.focus(); break;
        case 'escape': changePage('list'); setSelected(null); break;
        default: return;
      }
      event.preventDefault();
    }
    window.addEventListener('keydown', keyboard);
    return () => window.removeEventListener('keydown', keyboard);
  });

  function resize(pane: Pane, value: number) {
    const width = paneWidth(pane, value);
    (pane === 'sidebar' ? setSidebarWidth : setListWidth)(width);
    try { localStorage.setItem('folio-width-' + pane, String(width)); } catch { /* resizing still works */ }
  }

  function renderFeed(feed: Feed) {
    const item: Scope = { kind: 'feed', value: feed.id };
    return <NavRow key={feed.id} label={feed.title} active={scopeEquals(item, activeScope)} count={unread.get(feed.id)}
      action={() => select(item)} icon={<FeedMark feed={feed} />} />;
  }

  function renderArticle(article: Article, isPreview = false) {
    return <article>
      <div className="reader-toolbar">
        <button className="mobile-only text-button back" onClick={() => changePage('list')}>‹ 記事一覧に戻る</button>
        <button className="subtle" disabled={library.busy} onClick={() => void toggleRead(article)}>{article.isRead ? '未読にする' : '既読にする'}</button>
        <button className="subtle" disabled={library.busy} onClick={() => toggleSaved(article)}>{article.isSaved ? '保存を解除' : '♡ 保存'}</button>
      </div>
      <div className="reader-meta"><FeedMark feed={feeds.get(article.subscriptionID)} />{feeds.get(article.subscriptionID)?.title}
        <time>{fullDate.format(articleDate(article))}</time></div>
      <h1>{article.entry.title}</h1>
      {article.entry.author && <p className="byline">{article.entry.author}</p>}
      <ArticleCopy key={articleID(article)} entry={article.entry} previewID={isPreview ? undefined : articleID(article)} />
      {article.entry.link && <a className="original-link" href={article.entry.link} target="_blank" rel="noopener noreferrer">元の記事を開く ↗</a>}
    </article>;
  }

  const layout = { '--sidebar-size': sidebarWidth + 'px', '--list-size': listWidth + 'px' } as CSSProperties;
  return <main ref={workspace} className="workspace" data-page={page} style={layout}>
    <nav className="sidebar pane" data-screen="feeds" inert={isMobile && page !== 'feeds'} aria-label="購読先">
      <header className="brand"><FolioMark /><div><strong>Folio</strong><span>RSS リーダー</span></div></header>
      <div className="sidebar-actions">
        <button className="primary" onClick={() => setDialog({ kind: 'feed' })}>＋　フィードを追加</button>
        <button className="icon-button" aria-label="フィードを更新" onClick={() => void refresh()} disabled={library.busy}>↻</button>
      </div>
      <div className="sidebar-scroll">
        <h2>ライブラリ</h2>
        {scopes.map(([kind, icon]) => <NavRow key={kind}
          label={names[kind]} active={activeScope.kind === kind} icon={<span className="nav-icon" aria-hidden="true">{icon}</span>}
          count={kind === 'unread' ? totalUnread : kind === 'saved' ? saved : undefined}
          action={() => select({ kind })} />)}
        <div className="feeds-heading"><h2>購読フィード</h2><button className="icon-button" title="フォルダを追加"
          aria-label="フォルダを追加" onClick={() => setDialog({ kind: 'folder' })}>＋</button></div>
        {snapshot.folders.map((folder) => {
          const isOpen = !collapsed.includes(folder);
          const members = snapshot.subscriptions.filter((feed) => feed.category === folder);
          const toggle = () => setCollapsed((items) => isOpen ? [...items, folder] : items.filter((name) => name !== folder));
          const destination: Scope = { kind: 'folder', value: folder };
          const count = members.reduce((sum, feed) => sum + (unread.get(feed.id) ?? 0), 0);
          return <div key={folder}>
            <div className="folder-row">
              <button className="disclosure" aria-label={folder + (isOpen ? 'を折りたたむ' : 'を展開')} aria-expanded={isOpen}
                onClick={toggle}>{isOpen ? '⌄' : '›'}</button>
              <NavRow label={folder} count={count || undefined} active={scopeEquals(destination, activeScope)} icon={<span className="nav-icon" aria-hidden="true">▱</span>}
                action={() => { if (scopeEquals(destination, activeScope)) toggle(); select(destination); }} />
            </div>
            {isOpen && <div className="folder-members">{members.map(renderFeed)}</div>}
          </div>;
        })}
        {snapshot.subscriptions.filter((feed) => !feed.category).map(renderFeed)}
      </div>
      <footer className="sidebar-footer">
        <button className="text-button" onClick={() => setDialog({ kind: 'manage' })}>購読を管理</button>
        <button className="mobile-only text-button" onClick={() => changePage('list')}>記事一覧へ</button>
      </footer>
    </nav>
    <Divider pane="sidebar" width={sidebarWidth} change={(value) => resize('sidebar', value)} />

    <section className="items pane" data-screen="list" inert={isMobile && page !== 'list'} aria-labelledby="scope-title">
      <header className="list-header">
        <button className="mobile-only text-button back" onClick={() => changePage('feeds')}>‹ 購読先</button>
        <div className="title-row"><h1 id="scope-title">{title}</h1><span>{matches.length} 件</span></div>
        <div className="list-controls">
          <label className="search"><span aria-hidden="true">⌕</span>
            <input ref={search} placeholder="記事を検索" aria-label="記事を検索" value={query} onChange={(event) => setQuery(event.target.value)} />
          </label>
          <select value={oldest ? 'oldest' : 'latest'} aria-label="並び順" onChange={(event) => setOldest(event.target.value === 'oldest')}>
            <option value="latest">新しい順</option><option value="oldest">古い順</option>
          </select>
        </div>
        {library.message && <p className="message" role="status">{library.message}</p>}
      </header>
      <div className="list-scroll">
        {matches.map((article) => {
          const feed = feeds.get(article.subscriptionID);
          const id = articleID(article);
          return <button key={id} className={'article-row' + (article.isRead ? ' read' : '') + (selected === id ? ' active' : '')}
            aria-current={selected === id ? 'true' : undefined} onClick={() => void open(article)}>
            <span className="article-meta"><FeedMark feed={feed} /><span>{feed?.title}</span>
              <time>{shortDate.format(listDate(article))}</time></span>
            <strong>{article.entry.title}</strong>
            {article.entry.summary && <span className="teaser">{article.entry.summary.replace(/\s+/g, ' ')}</span>}
            {!article.isRead && <span className="unread-dot" aria-label="未読" />}
          </button>;
        })}
        {!matches.length && <p className="list-empty">{query ? '記事が見つかりません' : '表示する記事がありません'}</p>}
      </div>
      <footer className="list-footer">
        <button className="text-button" disabled={library.busy || Boolean(query.trim()) || !matches.some((article) => !article.isRead)}
          onClick={() => void markList()}>✓　すべて既読にする</button>
      </footer>
    </section>
    <Divider pane="list" width={listWidth} change={(value) => resize('list', value)} />

    <section ref={readerPane} className="reader pane" data-screen="reader" inert={isMobile && page !== 'reader'} aria-label="記事本文">
      {opened ? renderArticle(opened) :
        <div className="reader-empty"><FolioMark /><strong>記事を選択</strong><span>一覧から読みたい記事を選んでください。</span></div>}
    </section>
    {isMobile && <>
      {preview && <div className="reader pane" data-screen="preview" inert aria-hidden="true">{renderArticle(preview, true)}</div>}
      <div className="page-fold" aria-hidden="true" hidden />
    </>}
    {toast && <div className="toast" role="status" aria-live="polite">{toast}</div>}
    {dialog && <LibraryDialog dialog={dialog} snapshot={snapshot} library={library} close={() => setDialog(null)}
      selectFeed={(value) => select({ kind: 'feed', value })} />}
  </main>;
}

function NavRow({ label, active, count, action, icon }: {
  label: string; active: boolean; count?: number; action: () => void; icon: ReactNode;
}) {
  return <button className="nav-row" aria-current={active ? 'true' : undefined} onClick={action}>
    {icon}<span className="nav-title">{label}</span>{count !== undefined && <span className="count">{count}</span>}
  </button>;
}
