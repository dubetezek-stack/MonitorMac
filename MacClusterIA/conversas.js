// A lista de conversas da barra lateral e as abas: cada conversa abre na sua, com o seu próprio agente.
const vscode = require('vscode'), crypto = require('crypto'), path = require('path'), fs = require('fs');
const { Chats, FROM } = require('./chats');
const TAB = 'macclusteria.aba', IDLE = 6;

/** As conversas deste projeto, um arquivo para cada, só neste Mac. */
class Store {
  constructor(dir) { this.dir = dir; this.known = new Map(); try { fs.mkdirSync(dir, { recursive: true, mode: 0o700 }); } catch {} }
  file(i) { return path.join(this.dir, `${String(i).replace(/[^a-f0-9]/g, '')}.json`); }
  load(i) { try { return JSON.parse(fs.readFileSync(this.file(i), 'utf8')); } catch { return null; } }
  save(c) { try { const f = this.file(c.id); fs.writeFileSync(f + '.novo', JSON.stringify(c), { mode: 0o600 }); fs.renameSync(f + '.novo', f); } catch (e) { console.error('MacClusterIA', e.message); } }
  remove(i) { try { fs.unlinkSync(this.file(i)); } catch {} }
  /** Só abre de novo o arquivo que mudou. Passou de 60, as mais antigas saem, menos as de `keep`. */
  list(keep = new Set()) {
    let all = []; try { all = fs.readdirSync(this.dir).filter(f => /^[a-f0-9]+\.json$/.test(f)); } catch {}
    const seen = new Map(), out = [];
    for (const f of all) {
      let s; try { s = fs.statSync(path.join(this.dir, f)); } catch { continue; } const mark = `${s.mtimeMs} ${s.size}`, old = this.known.get(f); let about = old?.mark === mark ? old.about : null;
      if (!about) { const c = this.load(f.slice(0, -5)); if (!c) continue; about = { id: c.id, title: c.title, date: c.date }; } seen.set(f, { mark, about }); out.push(about);
    }
    this.known = seen; out.sort((a, b) => b.date - a.date); out.slice(60).filter(c => !keep.has(c.id)).forEach(c => this.remove(c.id)); return out.slice(0, 60);
  }
}

/** A página de uma tela da pasta media, já com as travas de segurança. */
function page(ctx, webview, name) {
  webview.options = { enableScripts: true, localResourceRoots: [vscode.Uri.joinPath(ctx.extensionUri, 'media')] };
  const uri = f => webview.asWebviewUri(vscode.Uri.joinPath(ctx.extensionUri, 'media', f)), nonce = crypto.randomBytes(16).toString('hex');
  webview.html = fs.readFileSync(path.join(__dirname, 'media', name + '.html'), 'utf8').replaceAll('{{csp}}', `default-src 'none'; style-src ${webview.cspSource}; img-src ${webview.cspSource} data:; script-src 'nonce-${nonce}'`).replaceAll('{{nonce}}', nonce).replace('{{css}}', uri('chat.css')).replace('{{js}}', uri(name + '.js'));
}

class Hub {
  /** make(hub, conversa salva ou null): cria a conversa viva, um Chat. */
  constructor(ctx, make) {
    this.ctx = ctx; this.make = make; this.chats = new Set(); this.texts = new Map(); this.last = null; this.view = null;
    this.store = new Store(path.join((ctx.storageUri || ctx.globalStorageUri).fsPath, 'conversas'));
    this.roots = () => (vscode.workspace.workspaceFolders || []).filter(f => f.uri.scheme === 'file').map(f => f.uri.fsPath);
    this.others = new Chats({ roots: this.roots, own: this.store.dir }); this.note();
  }
  each(f) { for (const c of this.chats) f(c); }
  get busy() { return [...this.chats].some(c => c.busy); }

  // MARK: Abas

  add(saved = null) {
    const c = this.make(this, saved); this.chats.add(c);
    const idle = [...this.chats].filter(x => x !== c && !x.panel && !x.busy); idle.slice(0, Math.max(0, idle.length - IDLE)).forEach(x => this.drop(x)); return c; // as últimas fechadas ficam, para Desfazer ainda valer
  }
  drop(c) { c.end(); this.chats.delete(c); if (this.last === c) this.last = null; }
  /** A conversa viva com este id, ou a guardada. */
  find(i) { const live = [...this.chats].find(c => c.now.id === i); if (live) return live; const s = i && this.store.load(i); return s ? this.add(s) : null; }
  /** A que a pessoa usou por último neste projeto. */
  current() { return this.last || this.find(this.ctx.workspaceState.get('atual')) || this.add(); }
  show(c) {
    this.last = c; if (c.panel) { c.panel.reveal(); return c; }
    const near = [...this.chats].find(x => x.panel)?.panel.viewColumn;
    this.hold(c, vscode.window.createWebviewPanel(TAB, c.name, near || vscode.ViewColumn.Active, { enableScripts: true, retainContextWhenHidden: true })); return c;
  }
  hold(c, panel) {
    c.panel = panel; panel.title = c.name; panel.iconPath = vscode.Uri.joinPath(this.ctx.extensionUri, 'media', 'icone.png'); c.attach(panel.webview, panel);
    panel.onDidChangeViewState(() => { if (panel.active) this.last = c; c.refresh(); c.look(); this.touch(); }); panel.onDidDispose(() => { c.panel = null; c.watching = false; if (c.agent.waiting) c.alert(); this.touch(); }); this.touch();
  }
  /** Conversa nova. Se já existe uma vazia aberta, volta para ela. */
  fresh() { return this.show([...this.chats].find(c => c.panel && c.empty) || this.add()); }
  open(i) { const c = this.find(i); return c ? this.show(c) : this.touch(); }
  /** O editor reabriu e devolve as abas que estavam lá. */
  async deserializeWebviewPanel(panel, state) { const c = this.find(state?.id); if (c?.panel) return panel.dispose(); this.hold(c || this.add(), panel); }
  async remove(i) {
    const live = [...this.chats].find(c => c.now.id === i), title = live?.name || this.store.load(i)?.title || 'Sem título', yes = 'Apagar';
    if (await vscode.window.showWarningMessage(`Apagar a conversa “${title}”?`, { modal: true, detail: live?.busy ? 'Ela está trabalhando agora e vai parar. Não dá para recuperar depois.' : 'Não dá para recuperar depois.' }, yes) !== yes) return;
    if (live) { live.gone = true; await live.leave(); live.panel?.dispose(); this.drop(live); } this.store.remove(i); if (this.ctx.workspaceState.get('atual') === i) this.ctx.workspaceState.update('atual', undefined); this.touch();
  }
  async rename(i) {
    const c = this.find(i); if (!c) return; const t = await vscode.window.showInputBox({ title: 'Nome da conversa', value: c.now.title }); if (!t?.trim()) return;
    c.now.title = t.trim().slice(0, 90); c.save(true); c.titled(); this.touch();
  }

  // MARK: O arquivo que a pessoa estava vendo. Com a conversa em uma aba, ele pode estar escondido atrás dela.

  note() { const e = vscode.window.activeTextEditor; if (e?.document.uri.scheme === 'file') this.seen = e; }
  get editor() {
    const e = vscode.window.activeTextEditor || vscode.window.visibleTextEditors.find(x => x.document.uri.scheme === 'file'); if (e) return e; const s = this.seen; if (!s || s.document.isClosed) return null;
    const tabs = vscode.window.tabGroups?.all; return !tabs || tabs.some(g => g.tabs.some(t => t.input?.uri?.fsPath === s.document.uri.fsPath)) ? s : null;
  }
  /** Onde abrir um arquivo sem cobrir a conversa. */
  column(c) { const mine = c?.panel?.viewColumn; if (!mine) return undefined; const other = (vscode.window.tabGroups?.all || []).map(g => g.viewColumn).find(v => v !== mine); return other || vscode.ViewColumn.Beside; }

  // MARK: Lista da barra lateral

  resolveWebviewView(view) {
    this.view = view; page(this.ctx, view.webview, 'lista'); view.webview.onDidReceiveMessage(m => this.receive(m).catch(e => vscode.window.showErrorMessage('MacClusterIA: ' + e.message)));
    view.onDidDispose(() => { this.view = null; }); view.onDidChangeVisibility(() => this.touch());
  }
  touch() { clearTimeout(this.soon); this.soon = setTimeout(() => this.push(), 80); }
  rows() {
    const live = new Map([...this.chats].map(c => [c.now.id, c])), saved = this.store.list(new Set(live.keys()));
    return saved.map(s => { const c = live.get(s.id); return { ...s, title: c?.now.title || s.title, aberta: !!c?.panel, agora: !!c?.panel?.active, estado: c?.agent.waiting ? 'espera' : c?.busy ? 'trabalhando' : '' }; });
  }
  push() { if (this.view?.visible) this.view.webview.postMessage({ type: 'lista', list: this.rows(), folder: this.roots().map(r => path.basename(r)).join(', ') }); }
  async receive(m) {
    switch (m.type) {
      case 'pronto': return this.push();
      case 'nova': return void this.fresh();
      case 'ir': return void this.open(String(m.id));
      case 'apagar': return this.remove(String(m.id));
      case 'nome': return this.rename(String(m.id));
      case 'outros': return void this.view?.webview.postMessage({ type: 'outros', todos: !!m.todos, list: this.others.list({ all: !!m.todos }).filter(f => !(f.from === 'macclusteria' && f.here)).slice(0, 200).map(f => ({ id: f.id, title: f.title, date: f.date, onde: FROM[f.from], projeto: f.here || !f.folder ? '' : path.basename(f.folder), viva: Date.now() - f.date < 600_000 })) });
      case 'juntar': return void this.show(this.current()).join(String(m.id));
    }
  }
  end() { clearTimeout(this.soon); this.each(c => c.end()); }
}
module.exports = { Hub, Store, page, TAB };
