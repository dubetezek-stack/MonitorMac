// A lista de conversas da barra lateral e as abas: cada conversa abre na sua, com o seu próprio agente.
const vscode = require('vscode'), crypto = require('crypto'), path = require('path'), fs = require('fs');
const { Chats, FROM } = require('./chats'), { Aparelhos, messages, items, wire, uuid, SHAPE } = require('./aparelhos');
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
      if (!about) { const c = this.load(f.slice(0, -5)); if (!c) continue; about = { id: c.id, title: c.title, date: c.date, rev: c.rev || 1 }; } seen.set(f, { mark, about }); out.push(about);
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
  /** make(hub, conversa salva ou null, id de uma que mora em outro aparelho): cria a conversa viva, um Chat. */
  constructor(ctx, make, api) {
    this.ctx = ctx; this.make = make; this.chats = new Set(); this.texts = new Map(); this.last = null; this.view = null;
    this.store = new Store(path.join((ctx.storageUri || ctx.globalStorageUri).fsPath, 'conversas'));
    this.roots = () => (vscode.workspace.workspaceFolders || []).filter(f => f.uri.scheme === 'file').map(f => f.uri.fsPath);
    this.others = new Chats({ roots: this.roots, own: this.store.dir }); this.note();
    this.net = new Aparelhos({ api, dir: this.store.dir, name: () => this.place, own: { list: () => this.saved(), load: i => this.live(i)?.now || this.store.load(i), act: a => this.act(a), taken: c => this.taken(c), dropped: i => this.lose(i), changed: k => this.moved(k) } });
  }
  live(i) { return [...this.chats].find(c => c.now.id === i); }
  saved() { return this.store.list(new Set([...this.chats].map(c => c.now.id))); }
  /** Como esta janela aparece nos outros aparelhos. */
  get place() { const app = String(vscode.env?.appName || 'Editor').replace(/ IDE$/, '').replace('Visual Studio Code', 'VS Code'); return `${app}: ${this.roots().map(r => path.basename(r)).join(', ') || 'sem pasta'}`; }
  each(f) { for (const c of this.chats) f(c); }
  get busy() { return [...this.chats].some(c => c.busy); }

  // MARK: Abas

  add(saved = null, far = null) {
    const c = this.make(this, saved, far); this.chats.add(c);
    const idle = [...this.chats].filter(x => x !== c && !x.panel && !x.busy); idle.slice(0, Math.max(0, idle.length - IDLE)).forEach(x => this.drop(x)); return c; // as últimas fechadas ficam, para Desfazer ainda valer
  }
  drop(c) { c.end(); this.chats.delete(c); if (this.last === c) this.last = null; }
  /** A conversa viva com este id, a guardada, ou a que mora em outro aparelho. */
  find(i) { const live = this.live(i); if (live) return live; const s = i && this.store.load(i); return s ? this.add(s) : SHAPE.test(i) ? this.add(null, i) : null; }
  /** A que a pessoa usou por último neste projeto. */
  current() { return (this.last?.away ? null : this.last) || this.find(this.ctx.workspaceState.get('atual')) || this.add(); }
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
    const live = this.live(i), far = this.net.far.get(i), title = live?.name || this.store.load(i)?.title || far?.title || 'Sem título', yes = 'Apagar', all = far || this.net.running ? ' Ela some também do MonitorMac e do iPhone.' : '';
    if (await vscode.window.showWarningMessage(`Apagar a conversa “${title}”?`, { modal: true, detail: (live?.busy ? 'Ela está trabalhando agora e vai parar. Não dá para recuperar depois.' : 'Não dá para recuperar depois.') + all }, yes) !== yes) return;
    this.net.forget(i); await this.lose(i);
  }
  /** Apagada aqui ou em outro aparelho. */
  async lose(i) {
    const live = this.live(i); if (live) { live.gone = true; await live.leave(); live.panel?.dispose(); this.drop(live); } this.store.remove(i); if (this.ctx.workspaceState.get('atual') === i) this.ctx.workspaceState.update('atual', undefined); this.touch();
  }
  async rename(i) {
    const c = this.find(i); if (!c) return; const t = await vscode.window.showInputBox({ title: 'Nome da conversa', value: c.now.title }); if (!t?.trim()) return;
    c.now.title = t.trim().slice(0, 90); c.save(true); c.titled(); this.tell(c); this.touch();
  }

  // MARK: Os outros aparelhos

  get sharing() { return this.ctx.globalState.get('aparelhos', true) !== false; }
  share(on) { if (on !== undefined) this.ctx.globalState.update('aparelhos', on); (on ?? this.sharing) ? this.net.start() : this.net.stop(); this.each(c => c.refresh()); this.touch(); }
  tell(c) { if (!c.away) this.net.tell(c.now); }
  stir(c) { if (!c.away) this.net.stir(c.now.id, () => this.chats.has(c) ? { items: c.now.items, busy: c.busy, waking: c.waking, asking: c.agent.waiting, pace: c.pace, status: c.waking ? 'Ligando o modelo' : '' } : null); }
  /** Algo mudou nas conversas dos outros aparelhos. */
  moved(k) { for (const c of this.chats) if (c.away && (!k || c.now.id === k)) c.sync(); this.touch(); }
  adopt(c) { return { id: uuid(c.id), title: (c.name || c.messages[0]?.text || '').replace(/\s+/g, ' ').slice(0, 70), born: Date.now(), date: Date.now(), items: items(c.messages), wire: wire(c.messages), full: 0, files: {}, rev: (c.rev || 0) + 1 }; }
  /** Pedido do MonitorMac ou de outro aparelho para uma conversa deste projeto. */
  async act(a) {
    let about = this.net.mine(a.conv); if (!about && this.net.far.get(a.conv)?.home === this.net.me) { const s = this.adopt(await this.net.fetch(a.conv)); this.store.save(s); about = s; } // antiga, já tinha saído da lista daqui
    const c = about && this.find(about.id); if (!c || c.away) throw new Error('Essa conversa não está mais no editor');
    if (a.kind === 'send') { const text = String(a.text || '').trim(); if (!text) return; if (c.busy) throw new Error('Espere a resposta terminar'); c.send(text, { far: { right: a.hop ? a.right || 0 : null, who: a.who || 'MonitorMac', voice: !!a.voice }, files: a.attached ? [{ id: uuid(a.id), name: String(a.file || 'arquivo.txt').slice(0, 120), state: 'pronto', info: 'enviado junto', text: String(a.attached) }] : [] }).catch(e => console.error('MacClusterIA', e.message)); }
    else if (a.kind === 'stop') c.halt();
    else if (a.kind === 'decide') { if (!c.agent.waiting || c.agent.waiting !== a.step) throw new Error('Esse pedido não está mais esperando'); c.agent.decide(a.step, { ok: a.ok === true }); }
    else throw new Error('No editor, escreva a pergunta de novo');
  }
  /** Uma conversa daqui continuou em outro aparelho com esta janela fechada: junta o que é novo. O que só existe aqui vira outra conversa. */
  async taken(c) {
    const about = this.net.mine(uuid(c.id)); if (!about) return; const live = this.live(about.id); if (live?.busy) await live.leave();
    const old = live?.now || this.store.load(about.id), here = new Set(messages(old.items).map(m => m.id)), there = new Set(c.messages.map(m => uuid(m.id))), extra = c.messages.filter(m => !here.has(uuid(m.id)));
    const split = [...here].some(i => !there.has(i)), next = split ? { ...this.adopt(c), id: old.id } : { ...old, items: [...old.items, ...items(extra)], wire: [...(live ? live.agent.wire : old.wire || []), ...wire(extra)], date: Date.now(), rev: (c.rev || 0) + 1 };
    if (split) { const copy = { ...old, id: crypto.randomUUID(), rev: 1 }; this.store.save(copy); this.net.tell(copy); }
    this.store.save(next); if (live) { live.take(next); live.all(); live.titled(); } this.net.tell(next); this.touch();
  }
  /** Traz uma conversa do app para este projeto: daqui em diante é o agente do editor que responde, com os arquivos da pasta. */
  async bring(i) {
    const f = this.net.far.get(i), l = this.net.live.get(i); if (!f) return; if (l?.writing || l?.queued) return vscode.window.showInformationMessage('Espere a resposta terminar antes de trazer a conversa.');
    const s = this.adopt(await this.net.fetch(i)), old = this.live(i); this.store.save(s); this.net.far.delete(i); this.net.live.delete(i); this.net.tell(s); old?.panel?.dispose(); if (old) this.drop(old); return this.show(this.add(s));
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
    const live = new Map([...this.chats].map(c => [c.now.id, c])), saved = this.saved();
    return saved.map(s => { const c = live.get(s.id); return { ...s, title: c?.now.title || s.title, aberta: !!c?.panel, agora: !!c?.panel?.active, estado: c?.agent.waiting ? 'espera' : c?.busy ? 'trabalhando' : '' }; });
  }
  /** As conversas do app, do iPhone e de outras janelas. */
  distant() { return this.net.list().slice(0, 300).map(f => { const c = this.live(f.id), l = this.net.live.get(f.id); return { id: f.id, title: f.title, date: f.date, onde: f.place, fora: !this.net.reaches(f), aberta: !!c?.panel, agora: !!c?.panel?.active, estado: l?.asking ? 'espera' : l?.writing || l?.queued ? 'trabalhando' : '' }; }); }
  push() { if (this.view?.visible) this.view.webview.postMessage({ type: 'lista', list: this.rows(), longe: this.distant(), app: !this.sharing ? 'desligado' : this.net.online ? 'no ar' : this.net.old ? 'antigo' : 'fechado', folder: this.roots().map(r => path.basename(r)).join(', ') }); }
  async receive(m) {
    switch (m.type) {
      case 'pronto': return this.push();
      case 'nova': return void this.fresh();
      case 'ir': return void this.open(String(m.id));
      case 'apagar': return this.remove(String(m.id));
      case 'compartilhar': return this.share(true);
      case 'nome': return this.rename(String(m.id));
      case 'outros': return void this.view?.webview.postMessage({ type: 'outros', todos: !!m.todos, list: this.others.list({ all: !!m.todos }).filter(f => !(f.from === 'macclusteria' && f.here)).slice(0, 200).map(f => ({ id: f.id, title: f.title, date: f.date, onde: FROM[f.from], projeto: f.here || !f.folder ? '' : path.basename(f.folder), viva: Date.now() - f.date < 600_000 })) });
      case 'juntar': return void this.show(this.current()).join(String(m.id));
    }
  }
  end() { clearTimeout(this.soon); this.net.stop(); this.each(c => c.end()); }
}
module.exports = { Hub, Store, page, TAB };
