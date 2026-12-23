import { useEffectEvent, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { flushSync } from 'react-dom';
import { articleID, type Article } from './library';
import { pageFold } from './page-fold';

export type Page = 'feeds' | 'list' | 'reader';

const mobileViewport = window.matchMedia('(max-width: 779px)');
const reducedMotion = '(prefers-reduced-motion: reduce)';
const edgeMargin = 20;
const gestureSlop = 12;

function subscribeToViewport(update: () => void) {
  mobileViewport.addEventListener('change', update);
  return () => mobileViewport.removeEventListener('change', update);
}

function adjacentPage(page: Page, forward: boolean, hasArticle: boolean): Page | null {
  if (forward) {
    if (page === 'feeds') return 'list';
    return page === 'list' && hasArticle ? 'reader' : null;
  }
  return page === 'list' ? 'feeds' : null;
}

type Destination = { page: Page } | { article: Article };

type Swipe = {
  id: number;
  x: number;
  y: number;
  width: number;
  height: number;
  direction?: 1 | -1;
  destination?: Destination;
};

type Turn = { sheet: HTMLElement; underlay: HTMLElement; progress: number };
type Navigation = {
  page: Page;
  opened: Article | undefined;
  previous: Article | undefined;
  next: Article | undefined;
  dialogOpen: boolean;
  changePage: (page: Page) => void;
  openArticle: (article: Article, signal: AbortSignal) => Promise<boolean>;
  onReachEnd?: () => void;
};

export function useMobilePageTurn({
  page, opened, previous, next, dialogOpen, changePage, openArticle, onReachEnd
}: Navigation) {
  const workspace = useRef<HTMLElement>(null);
  const [preview, setPreview] = useState<Article | null>(null);
  const isMobile = useSyncExternalStore(subscribeToViewport, () => mobileViewport.matches);
  const openedID = opened ? articleID(opened) : null;

  const destinationFor = useEffectEvent((forward: boolean): Destination | undefined => {
    if (page === 'reader') {
      const article = forward ? next : previous;
      return article ? { article } : undefined;
    }
    const destination = adjacentPage(page, forward, Boolean(opened));
    return destination ? { page: destination } : undefined;
  });
  const navigate = useEffectEvent(async (destination: Destination, signal: AbortSignal) => {
    if ('article' in destination) return openArticle(destination.article, signal);
    changePage(destination.page);
    return true;
  });
  const reachEnd = useEffectEvent(() => { onReachEnd?.(); });

  useLayoutEffect(() => {
    if (!workspace.current || !isMobile || dialogOpen) return;
    const root = workspace.current;
    const fold = root.querySelector<HTMLElement>('.page-fold')!;
    const navigation = new AbortController();
    let swipe: Swipe | null = null;
    let turn: Turn | null = null;
    let settling = false;
    let frame = 0;

    function clearTurn() {
      cancelAnimationFrame(frame);
      settling = false;
      if (!turn) return;
      turn.sheet.style.removeProperty('clip-path');
      delete turn.sheet.dataset.turn;
      delete turn.underlay.dataset.turn;
      fold.hidden = true;
      fold.removeAttribute('style');
      if (page === 'reader') setPreview(null);
      turn = null;
    }

    function draw(turn: Turn, width: number, height: number, progress: number) {
      turn.progress = progress;
      const shape = pageFold(width, height, progress);
      turn.sheet.style.clipPath = shape.sheet;
      fold.style.setProperty('--fold-shape', shape.back);
      fold.style.setProperty('--fold-edge', shape.edge);
      fold.style.setProperty('--fold-direction', shape.direction);
      fold.hidden = false;
    }

    function animate(turn: Turn, swipe: Swipe, to: number, duration: number, finish: () => void) {
      const from = turn.progress;
      const start = performance.now();
      function advance(now: number) {
        const elapsed = Math.min(1, (now - start) / duration);
        const progress = 1 - (1 - elapsed) ** 3;
        draw(turn, swipe.width, swipe.height, from + (to - from) * progress);
        if (elapsed === 1) finish();
        else frame = requestAnimationFrame(advance);
      }
      frame = requestAnimationFrame(advance);
    }

    function start(event: TouchEvent) {
      if (event.touches.length !== 1) {
        if (swipe) {
          swipe = null;
          clearTurn();
        }
        return;
      }
      if (settling || (event.target as Element).closest('input, select, textarea, [contenteditable]') ||
        window.getSelection()?.isCollapsed === false) return;
      const { identifier, clientX, clientY } = event.touches[0];
      const width = root.clientWidth;
      if (clientX < edgeMargin || clientX > width - edgeMargin) return;
      swipe = { id: identifier, x: clientX, y: clientY, width, height: root.clientHeight };
    }

    function move(event: TouchEvent) {
      if (!swipe || event.touches.length !== 1) return;
      const touch = event.touches[0];
      if (touch.identifier !== swipe.id) return;
      const dx = swipe.x - touch.clientX;
      const dy = swipe.y - touch.clientY;
      if (!swipe.direction) {
        if (Math.max(Math.abs(dx), Math.abs(dy)) < gestureSlop) return;
        if (Math.abs(dx) < 1.25 * Math.abs(dy)) {
          swipe = null;
          return;
        }
        const forward = dx > 0;
        swipe.direction = forward ? 1 : -1;
        const destination = destinationFor(forward);
        swipe.destination = destination;
        if (destination && !window.matchMedia(reducedMotion).matches) {
          const screen = 'article' in destination ? 'preview' : destination.page;
          if ('article' in destination) {
            const article = destination.article;
            flushSync(() => setPreview(article));
          }
          const from = root.querySelector<HTMLElement>(`[data-screen="${page}"]`)!;
          const to = root.querySelector<HTMLElement>(`[data-screen="${screen}"]`)!;
          turn = { sheet: forward ? from : to, underlay: forward ? to : from, progress: 0 };
          turn.sheet.dataset.turn = 'sheet';
          turn.underlay.dataset.turn = 'underlay';
        }
      }
      if (event.cancelable) event.preventDefault();
      if (turn) {
        const distance = dx * swipe.direction;
        const progress = Math.min(1, Math.max(0, distance / swipe.width));
        draw(turn, swipe.width, swipe.height, swipe.direction === 1 ? progress : 1 - progress);
      }
    }

    function end(event: TouchEvent) {
      const completed = swipe;
      if (!completed) return;
      const touch = Array.from(event.changedTouches).find(({ identifier }) => identifier === completed.id);
      if (!touch) return;
      const { direction, destination, width, x } = completed;
      swipe = null;
      if (!direction) return;
      if (event.cancelable) event.preventDefault();
      const distance = (x - touch.clientX) * direction;
      const commit = event.type === 'touchend' && distance >= Math.min(90, width * .22);
      const finish = () => {
        if (commit && destination) {
          void navigate(destination, navigation.signal).then((moved) => {
            if (!moved) clearTurn();
          });
        } else {
          if (commit && page === 'reader' && direction === 1) reachEnd();
          clearTurn();
        }
      };
      settling = true;
      const target = (direction === 1) === commit ? 1 : 0;
      if (!turn || target === turn.progress) finish();
      else animate(turn, completed, target, commit ? 260 : 180, finish);
    }

    root.addEventListener('touchstart', start, { passive: true });
    root.addEventListener('touchmove', move, { passive: false });
    root.addEventListener('touchend', end, { passive: false });
    root.addEventListener('touchcancel', end);
    return () => {
      navigation.abort();
      root.removeEventListener('touchstart', start);
      root.removeEventListener('touchmove', move);
      root.removeEventListener('touchend', end);
      root.removeEventListener('touchcancel', end);
      clearTurn();
    };
  }, [dialogOpen, isMobile, openedID, page]);

  return { isMobile, workspace, preview };
}
