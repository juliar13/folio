import { useEffect, useRef, useState, type FormEvent } from 'react';
import { type Feed, type Snapshot, type useLibrary } from './library';

export type Dialog = { kind: 'feed' | 'folder' | 'manage' };
type Library = ReturnType<typeof useLibrary>;

export function LibraryDialog({ dialog, snapshot, library, close, selectFeed }: {
  dialog: Dialog; snapshot: Snapshot; library: Library; close: () => void; selectFeed: (id: string) => void;
}) {
  const modal = useRef<HTMLDialogElement>(null);
  const [url, setURL] = useState('');
  const [name, setName] = useState('');
  const title = dialog.kind === 'feed' ? 'フィードを追加' : dialog.kind === 'folder' ? 'フォルダを追加' : '購読を管理';
  useEffect(() => { modal.current?.showModal(); }, []);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const result = dialog.kind === 'feed'
      ? await library.execute({ operation: 'add', url: url.trim(), folder: name.trim() })
      : await library.execute({ operation: 'createFolder', name });
    if (!result) return;
    if (result.subscriptionID) selectFeed(result.subscriptionID);
    close();
  }

  return <dialog ref={modal} onCancel={close} aria-labelledby="dialog-title">
    <div className="dialog-contents">
      <h2 id="dialog-title">{title}</h2>
      {dialog.kind === 'manage' ? <ManageSubscriptions snapshot={snapshot} library={library} close={close} /> :
        <form onSubmit={(event) => void submit(event)}>
          {dialog.kind === 'feed' && <label>フィードの URL
            <input autoFocus placeholder="https://example.com/feed.xml" value={url} onChange={(event) => setURL(event.target.value)} required />
          </label>}
          <label>{dialog.kind === 'feed' ? 'フォルダ（任意）' : 'フォルダ名'}
            <input list="folder-names" value={name} maxLength={120} onChange={(event) => setName(event.target.value)} required={dialog.kind === 'folder'} />
            <datalist id="folder-names">{snapshot.folders.map((folder) => <option key={folder} value={folder} />)}</datalist>
          </label>
          {library.message && <p className="message" role="alert">{library.message}</p>}
          <div className="dialog-actions">
            <button type="button" className="subtle" onClick={close}>キャンセル</button>
            <button type="submit" className="primary" disabled={library.busy}>
              {dialog.kind === 'feed' ? '購読する' : '追加する'}
            </button>
          </div>
        </form>}
    </div>
  </dialog>;
}

function ManageSubscriptions({ snapshot, library, close }: { snapshot: Snapshot; library: Library; close: () => void }) {
  const [editingFolder, setEditingFolder] = useState<string | null>(null);
  const [name, setName] = useState('');
  const [notice, setNotice] = useState('');
  const file = useRef<HTMLInputElement>(null);
  const move = (feed: Feed, folder: string) => void library.execute({ operation: 'moveFeed', id: feed.id, folder });

  async function importOPML(source: File) {
    if (source.size > 4 * 1024 * 1024) {
      setNotice('4 MB 以下の OPML ファイルを選んでください。');
      return;
    }
    const bytes = new Uint8Array(await source.arrayBuffer());
    const encoding = bytes[0] === 0xff && bytes[1] === 0xfe ? 'utf-16le'
      : bytes[0] === 0xfe && bytes[1] === 0xff ? 'utf-16be' : 'utf-8';
    const result = await library.execute({ operation: 'import', xml: new TextDecoder(encoding).decode(bytes) });
    if (!result) return;
    setNotice('フィードを ' + (result.added ?? 0) + ' 件登録しました。スキップ ' + (result.skipped ?? 0) + ' 件。');
    if (result.added) await library.execute({ operation: 'refresh' });
  }

  async function rename(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (editingFolder && await library.execute({ operation: 'renameFolder', folder: editingFolder, name })) setEditingFolder(null);
  }

  return <>
    <div className="manage-tools">
      <button className="subtle" disabled={library.busy} onClick={() => file.current?.click()}>OPML を読み込む</button>
      <a className="subtle" href="/api/library.opml" download="Folio.opml">OPML に書き出す</a>
      <input type="file" accept=".xml,.opml" ref={file} hidden onChange={(event) => {
        const source = event.target.files?.[0];
        event.target.value = '';
        if (source) void importOPML(source);
      }} />
    </div>
    {notice && <p role="status">{notice}</p>}
    {library.message && <p className="message" role="alert">{library.message}</p>}
    {snapshot.folders.length > 0 && <h3>フォルダ</h3>}
    {snapshot.folders.map((folder) => <div key={folder} className="manage-row">
      {editingFolder === folder
        ? <form className="rename-form" onSubmit={(event) => void rename(event)}>
          <input aria-label="新しいフォルダ名" autoFocus maxLength={120} required value={name} onChange={(event) => setName(event.target.value)} />
          <button type="submit" className="subtle" disabled={library.busy}>保存</button>
        </form>
        : <><span>{folder}</span><button className="text-button" onClick={() => { setEditingFolder(folder); setName(folder); }}>名前を変更</button></>}
      <button className="text-button" disabled={library.busy} onClick={() => {
        if (window.confirm('「' + folder + '」を削除しますか？ フィードはフォルダなしに移動します。')) {
          void library.execute({ operation: 'deleteFolder', folder });
        }
      }}>削除</button>
    </div>)}
    <h3>購読フィード</h3>
    {!snapshot.subscriptions.length && <p className="muted">購読中のフィードがありません</p>}
    {snapshot.subscriptions.map((feed) => <div key={feed.id} className="manage-row">
      <span>{feed.title}</span><select value={feed.category} disabled={library.busy}
        aria-label={feed.title + 'のフォルダ'} onChange={(event) => move(feed, event.target.value)}>
        <option value="">フォルダなし</option>
        {snapshot.folders.map((folder) => <option key={folder} value={folder}>{folder}</option>)}
      </select>
      <button className="text-button" disabled={library.busy} onClick={() => {
        if (window.confirm('「' + feed.title + '」の購読を解除しますか？')) {
          void library.execute({ operation: 'deleteFeed', id: feed.id });
        }
      }}>購読を解除</button>
    </div>)}
    <div className="dialog-actions"><button className="primary" onClick={close}>閉じる</button></div>
  </>;
}
