// Atualização pelos releases do GitHub: baixa o .vsix, confere o SHA-256 publicado e entrega para o editor instalar.
const fs = require('fs'), path = require('path'), crypto = require('crypto');
const REPO = 'dubetezek-stack/MonitorMac', NAME = /^MacClusterIA-(\d+\.\d+\.\d+)\.vsix$/, MOST = 30_000_000;

const newer = (a, b) => { const x = a.split('.').map(Number), y = b.split('.').map(Number); for (let i = 0; i < 3; i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0); return false; };

/** O .vsix do último release, se for mais novo que `now`. */
async function latest(now, get = fetch) {
  const r = await get(`https://api.github.com/repos/${REPO}/releases/latest`, { headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'MacClusterIA' }, signal: AbortSignal.timeout(15_000) });
  if (!r.ok) throw new Error(`o GitHub respondeu ${r.status}`);
  for (const a of (await r.json()).assets || []) {
    const v = NAME.exec(a.name)?.[1], sum = /^sha256:([a-f0-9]{64})$/i.exec(a.digest || '')?.[1];
    if (v && sum && newer(v, now) && String(a.browser_download_url).startsWith(`https://github.com/${REPO}/releases/download/`)) return { version: v, url: a.browser_download_url, sum: sum.toLowerCase(), name: a.name };
  }
  return null;
}

/** Baixa para `dir` e devolve o caminho. Arquivo diferente do publicado não chega ao disco. */
async function download(u, dir, get = fetch) {
  const r = await get(u.url, { headers: { 'User-Agent': 'MacClusterIA' }, signal: AbortSignal.timeout(120_000) }); if (!r.ok) throw new Error(`o GitHub respondeu ${r.status}`);
  if (Number(r.headers?.get?.('content-length') || 0) > MOST) throw new Error('arquivo grande demais');
  const b = Buffer.from(await r.arrayBuffer()); if (b.length > MOST) throw new Error('arquivo grande demais');
  if (crypto.createHash('sha256').update(b).digest('hex') !== u.sum) throw new Error('o arquivo não confere com o publicado');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 }); const f = path.join(dir, u.name); fs.writeFileSync(f, b, { mode: 0o600 }); return f;
}

/** Cuida das versões e conta para a tela o que está acontecendo. */
class Updates {
  /** now: versão rodando. auto(): a pessoa quer que instale sozinho. memory: get/set que ficam entre sessões. install(arquivo). */
  constructor({ now, dir, auto, memory, install, changed = () => {}, net = fetch }) { Object.assign(this, { now, dir, auto, memory, install, changed, net }); this.state = { estado: '', quando: memory.get('visto', 0) }; const i = this.installed; if (i !== now) this.state = { ...this.state, estado: 'pronta', versao: i }; }
  /** A mais nova que já foi instalada, talvez por outra janela, mesmo que esta ainda rode a anterior. */
  get installed() { const i = this.memory.get('instalada', this.now); return newer(i, this.now) ? i : this.now; }
  set(s) { this.state = { quando: this.state.quando, ...s }; this.changed(); }
  /** asked: a pessoa clicou em procurar. install: clicou em atualizar. Devolve a versão instalada agora, se houve. */
  check(o = {}) { return this.job ||= this.go(o).finally(() => { this.job = null; }); }
  async go({ asked = false, install = false }) {
    if (!asked && !install && !this.auto()) return null; const had = this.installed;
    try {
      this.set({ estado: 'procurando' }); const u = await latest(had, this.net), quando = Date.now(); await this.memory.set('visto', quando); this.state.quando = quando;
      if (!u) { this.set(had !== this.now ? { estado: 'pronta', versao: had } : { estado: 'dia' }); return null; }
      if (!this.auto() && !install) { this.set({ estado: 'nova', versao: u.version }); return null; }
      this.set({ estado: 'baixando', versao: u.version }); const f = await download(u, this.dir, this.net);
      try { await this.install(f); await this.memory.set('instalada', u.version); } finally { fs.rmSync(f, { force: true }); }
      this.set({ estado: 'pronta', versao: u.version }); return u.version;
    } catch (e) { this.set({ estado: 'erro', erro: e.name === 'TimeoutError' || /fetch failed/.test(e.message) ? 'o GitHub não respondeu. Confira a internet' : e.message }); return null; }
  }
}
module.exports = { latest, download, newer, Updates };
