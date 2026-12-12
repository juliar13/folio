import { createElement, useEffect, useState, type ReactNode } from 'react';
import { loadArticlePreview, type Article } from './library';

const elements = new Set([
  'a', 'b', 'blockquote', 'br', 'caption', 'code', 'dd', 'del', 'div', 'dl', 'dt', 'em', 'figcaption', 'figure',
  'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr', 'i', 'img', 'ins', 'li', 'mark', 'ol', 'p', 'pre', 'ruby',
  'rp', 'rt', 's', 'small', 'span', 'strong', 'sub', 'sup', 'table', 'tbody', 'td', 'th', 'thead', 'tfoot',
  'tr', 'u', 'ul',
]);
const inactive = 'head,script,style,iframe,object,template,svg,noscript,audio,video,math';
const blocks = 'p,div,pre,blockquote,figure,figcaption,li,h1,h2,h3,h4,h5,h6,br,td,th';
const markup = /<[a-z][\w:-]*(?:[\s/>])/i;

function parse(content: string) {
  const template = document.createElement('template');
  template.innerHTML = content;
  template.content.querySelectorAll(inactive).forEach((element) => element.remove());
  return template.content;
}

export function articleText(content: string) {
  const fragment = parse(content);
  fragment.querySelectorAll(blocks).forEach((element) => element.after(' '));
  return fragment.textContent ?? '';
}

function webAddress(value: string | null | undefined, base?: string) {
  if (!value?.trim()) return undefined;
  try {
    const url = new URL(value, base);
    if (['http:', 'https:'].includes(url.protocol) && !url.username && !url.password) return url.href;
  } catch {
    return undefined;
  }
}

export function ArticleCopy({ entry, previewID }: { entry: Article['entry']; previewID?: string }) {
  const base = entry.contentBaseURL ?? entry.link;
  const feedCover = webAddress(entry.imageURL);
  const images = new Set<string>();

  function render(node: Node, key: string): ReactNode {
    if (node instanceof Text) return node.data;
    if (!(node instanceof Element)) return null;
    const tag = node.localName;
    if (tag === 'img') {
      if (node.getAttribute('width') === '1' && node.getAttribute('height') === '1') return null;
      const url = ['data-src', 'data-lazy-src', 'src'].map((attribute) => webAddress(node.getAttribute(attribute), base)).find(Boolean);
      if (!url) return null;
      images.add(url);
      return <img key={key} src={url} alt={node.getAttribute('alt') ?? ''} />;
    }
    if (tag === 'br' || tag === 'hr') return createElement(tag, { key });
    const children = Array.from(node.childNodes, (child, index) => render(child, key + '.' + index));
    if (tag === 'a') {
      const url = webAddress(node.getAttribute('href'), base);
      if (url) return <a key={key} href={url} target="_blank" rel="noopener noreferrer">{children}</a>;
      return children;
    }
    return elements.has(tag) ? createElement(tag, { key }, children) : children;
  }

  const rich = markup.test(entry.content);
  const fragment = parse(entry.content);
  const content = rich
    ? Array.from(fragment.childNodes, (node, index) => render(node, String(index)))
    : fragment.textContent;
  const previewPage = previewID && !feedCover && !images.size ? webAddress(entry.link) : undefined;
  const [preview, setPreview] = useState<{ page: string; image: string }>();
  useEffect(() => {
    if (!previewPage || !previewID) return;
    const controller = new AbortController();
    void loadArticlePreview(previewID, controller.signal).then(({ imageURL }) => {
      const image = webAddress(imageURL);
      if (image && !controller.signal.aborted) setPreview({ page: previewPage, image });
    }).catch(() => { /* The feed excerpt is already displayed. */ });
    return () => controller.abort();
  }, [previewID, previewPage]);
  const cover = feedCover ?? (previewPage && preview?.page === previewPage ? preview.image : undefined);

  return <div className={'article-copy' + (rich ? ' rich' : '')}>
    {cover && !images.has(cover) && <img src={cover} alt="記事のカバー画像" />}
    {images.size > 0 || fragment.textContent?.trim() ? content : entry.summary}
  </div>;
}
