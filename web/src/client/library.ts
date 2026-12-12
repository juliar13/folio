import { useCallback, useEffect, useRef, useState } from 'react';

export interface Feed {
  id: string;
  title: string;
  category: string;
  tint: string;
}

export interface Article {
  subscriptionID: string;
  receivedAt: number;
  originalListDate?: number | null;
  isRead: boolean;
  isSaved: boolean;
  entry: {
    id: string;
    title: string;
    summary: string;
    content: string;
    author?: string;
    link?: string;
    publishedAt?: number;
    imageURL?: string;
    contentBaseURL?: string;
  };
}

export interface Snapshot {
  folders: string[];
  subscriptions: Feed[];
  articles: Article[];
  lastRefresh?: number;
  ignoreUpdatedArticles?: boolean;
}

interface Update {
  revision: number;
  snapshot?: Snapshot;
  subscriptionID?: string;
  added?: number;
  skipped?: number;
  warning?: string;
}

type Status = 'loading' | 'signin' | 'ready' | 'offline';

export interface Command {
  operation: string;
  id?: string;
  articleID?: string;
  ids?: string[];
  value?: boolean;
  url?: string;
  folder?: string;
  name?: string;
  xml?: string;
}

export const articleID = (article: Article) => article.subscriptionID.toUpperCase() + '/' + article.entry.id;
export const articleDate = (article: Article) => article.entry.publishedAt ?? article.receivedAt;

class APIError extends Error {
  constructor(readonly status: number, message: string) { super(message); }
}

async function api<T>(path: string, body?: object, timeout = 4_000, signal?: AbortSignal): Promise<T> {
  const deadline = AbortSignal.timeout(timeout);
  const response = await fetch('/api/' + path, {
    method: body ? 'POST' : 'GET',
    headers: body ? { 'Content-Type': 'application/json' } : undefined,
    body: body ? JSON.stringify(body) : undefined,
    signal: signal ? AbortSignal.any([signal, deadline]) : deadline,
    cache: 'no-store'
  });
  if (!response.ok) {
    const error = await response.json().catch(() => null);
    throw new APIError(response.status, error?.error ?? '共通サーバーが操作を受け付けませんでした。');
  }
  return response.json();
}

export function loadArticlePreview(id: string, signal: AbortSignal) {
  return api<{ imageURL: string | null }>('article-image?' + new URLSearchParams({ id }), undefined, 6_000, signal);
}

export function useLibrary() {
  const [status, setStatus] = useState<Status>('loading');
  const [snapshot, setSnapshot] = useState<Snapshot | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const revision = useRef<number | null>(null);
  const epoch = useRef(0);
  const activeWrite = useRef(false);
  const checking = useRef(false);

  const failure = useCallback((error: unknown, requestEpoch: number) => {
    if (requestEpoch !== epoch.current) return;
    if (error instanceof APIError && error.status >= 400 && error.status < 500 && error.status !== 401 && error.status !== 403) {
      setMessage(error.message);
      return;
    }
    epoch.current += 1;
    revision.current = null;
    setSnapshot(null);
    setMessage('');
    setStatus(error instanceof APIError && error.status === 401 ? 'signin' : 'offline');
  }, []);

  const apply = useCallback((value: Update, requestEpoch: number) => {
    if (requestEpoch !== epoch.current || (revision.current !== null && value.revision < revision.current)) return false;
    revision.current = value.revision;
    if (value.snapshot) setSnapshot(value.snapshot);
    setStatus('ready');
    return true;
  }, []);

  const reconnect = useCallback(async () => {
    if (checking.current) return;
    const requestEpoch = epoch.current;
    checking.current = true;
    try {
      const suffix = revision.current === null ? '' : '?revision=' + revision.current;
      apply(await api<Update>('library' + suffix), requestEpoch);
    } catch (error) {
      failure(error, requestEpoch);
    } finally {
      checking.current = false;
    }
  }, [apply, failure]);

  useEffect(() => {
    void reconnect();
    const wake = () => { if (!document.hidden && status !== 'signin') void reconnect(); };
    const timer = window.setInterval(wake, 5_000);
    window.addEventListener('focus', wake);
    document.addEventListener('visibilitychange', wake);
    return () => {
      window.clearInterval(timer);
      window.removeEventListener('focus', wake);
      document.removeEventListener('visibilitychange', wake);
    };
  }, [reconnect, status]);

  async function signIn(token: string) {
    const requestEpoch = epoch.current;
    setMessage('');
    try {
      await api('session', { token });
      const response = await api<Update>('library');
      apply(response, requestEpoch);
    } catch (error) {
      if (error instanceof APIError && error.status === 401) setMessage(error.message);
      else failure(error, requestEpoch);
    }
  }

  async function execute(command: Command) {
    if (status !== 'ready' || activeWrite.current) return null;
    activeWrite.current = true;
    const requestEpoch = epoch.current;
    setBusy(true);
    setMessage('');
    try {
      const request = ['read', 'readMany', 'save'].includes(command.operation)
        ? { ...command, key: self.crypto?.randomUUID?.() ?? Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-') }
        : command;
      const response = await api<Update>('commands', request, command.operation === 'refresh' ? 120_000 : 15_000);
      if (requestEpoch !== epoch.current) return null;
      apply(response, requestEpoch);
      if (response.warning) setMessage(response.warning);
      return response;
    } catch (error) {
      failure(error, requestEpoch);
      return null;
    } finally {
      activeWrite.current = false;
      setBusy(false);
    }
  }

  return { status, snapshot, message, setMessage, busy, reconnect, signIn, execute };
}
