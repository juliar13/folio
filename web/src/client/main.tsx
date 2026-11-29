import { useState } from 'react';
import { createRoot } from 'react-dom/client';
import { useLibrary } from './library';
import { FolioMark, Reader } from './reader';
import './styles.css';

function App() {
  const library = useLibrary();
  const [token, setToken] = useState('');
  if (library.status === 'ready' && library.snapshot) {
    return <Reader snapshot={library.snapshot} library={library} />;
  }

  return <main className="connection">
    <div className="connection-box">
      <FolioMark />
      {library.status === 'signin' && <>
        <h1>Folio に接続</h1>
        <form onSubmit={(event) => {
          event.preventDefault();
          void library.signIn(token.trim());
        }}>
          <label>接続キー <input type="password" autoComplete="current-password" value={token}
            onChange={(event) => setToken(event.target.value)} required /></label>
          <button className="primary" type="submit">接続する</button>
        </form>
      </>}
      {library.status === 'loading' && <p role="status">共通サーバーに接続中…</p>}
      {library.status === 'offline' && <>
        <h1>共通サーバーに接続できません</h1>
        <p>Mac のサーバーと自宅 LAN の接続を確認してください。</p>
        <button className="primary" onClick={() => void library.reconnect()}>再接続</button>
      </>}
      {library.message && <p className="message" role="alert">{library.message}</p>}
    </div>
  </main>;
}

createRoot(document.getElementById('root')!).render(<App />);
