const vscode = require('vscode'), { execFile } = require('child_process'), crypto = require('crypto'), path = require('path'), fs = require('fs');
const api = require('./api'), T = require('./tools'), { Agent, attach, enclose, MODES } = require('./agent'), files = require('./anexos'), { Chats, FROM } = require('./chats');
const { Updates } = require('./atualiza'), START = ['enviar', 'abrir', 'nao'], setting = (k, d) => vscode.workspace.getConfiguration('macclusteria').get(k, d), APP = 'com.monitormac.app';
const id = () => crypto.randomBytes(6).toString('hex');

/** As conversas deste projeto, um arquivo para cada, só neste Mac. */
class Store {
  constructor(dir) { this.dir = dir; try { fs.mkdirSync(dir, { recursive: true, mode: 0o700 }); } catch {} }
  file(i) { return path.join(this.dir, `${String(i).replace(/[^a-f0-9]/g, '')}.json`); }
  load(i) { try { return JSON.parse(fs.readFileSync(this.file(i), 'utf8')); } catch { return null; } }
  save(c) { try { const f = this.file(c.id); fs.writeFileSync(f + '.novo', JSON.stringify(c), { mode: 0o600 }); fs.renameSync(f + '.novo', f); } catch (e) { console.error('MacClusterIA', e.message); } }
  remove(i) { try { fs.unlinkSync(this.file(i)); } catch {} }
  list() {
    let all = []; try { all = fs.readdirSync(this.dir).filter(f => /^[a-f0-9]+\.json$/.test(f)); } catch {}
    const out = all.map(f => { const c = this.load(f.slice(0, -5)); return c && { id: c.id, title: c.title, date: c.date }; }).filter(Boolean).sort((a, b) => b.date - a.date);
    out.slice(60).forEach(c => this.remove(c.id)); return out.slice(0, 60);
  }
}

class Chat {
  constructor(ctx) {
    this.ctx = ctx; this.views = new Set(); this.texts = new Map(); this.undo = new Map(); this.queue = []; this.busy = false; this.pace = ''; this.files = []; this.efforts = []; this.cluster = null;
    this.store = new Store(path.join((ctx.storageUri || ctx.globalStorageUri).fsPath, 'conversas'));
    this.agent = new Agent({ api, host: this.host() }); const m = ctx.workspaceState.get('modo'); this.agent.mode = MODES[m] ? m : 'perguntar'; this.agent.effort = ctx.workspaceState.get('esforco', ctx.workspaceState.get('pensar', false) ? 'high' : 'off'); if (!api.EFFORT[this.agent.effort]) this.agent.effort = 'off'; this.useFile = ctx.workspaceState.get('arquivo', true);
    this.others = new Chats({ roots: () => this.agent.project.roots, own: this.store.dir, skip: () => this.now?.id }); this.agent.chats = ctx.globalState.get('chats', true) !== false;
    this.agent.web = ctx.globalState.get('internet', true) !== false;
    const last = ctx.workspaceState.get('atual'), c = last && this.store.load(last); c ? this.take(c) : this.fresh();
  }

  // MARK: O que o agente enxerga do editor

  host() {
    const doc = abs => vscode.workspace.textDocuments.find(d => d.uri.scheme === 'file' && d.uri.fsPath === abs && !d.isClosed);
    return {
      roots: () => (vscode.workspace.workspaceFolders || []).filter(f => f.uri.scheme === 'file').map(f => f.uri.fsPath),
      trusted: () => vscode.workspace.isTrusted !== false,
      read: async abs => { const d = doc(abs); if (!d) return T.text(abs); const t = d.getText(); return d.isDirty || !fs.existsSync(abs) ? t : T.text(abs); },
      write: async (abs, text) => {
        const d = doc(abs);
        if (d) { const e = new vscode.WorkspaceEdit(); e.replace(d.uri, new vscode.Range(d.positionAt(0), d.positionAt(d.getText().length)), text); if (!await vscode.workspace.applyEdit(e)) throw new Error('o editor recusou a mudança'); if (d.getText() !== text) fs.writeFileSync(abs, text); else if (!await d.save()) throw new Error('não consegui gravar'); }
        else { await fs.promises.mkdir(path.dirname(abs), { recursive: true }); await fs.promises.writeFile(abs, text); }
      },
      remove: abs => vscode.workspace.fs.delete(vscode.Uri.file(abs), { useTrash: true }),
      errors: abs => {
        const roots = this.agent.project.roots, all = abs ? [[vscode.Uri.file(abs), vscode.languages.getDiagnostics(vscode.Uri.file(abs))]] : vscode.languages.getDiagnostics();
        return all.filter(([u]) => u.scheme === 'file' && roots.some(r => T.Project.inside(r, u.fsPath))).flatMap(([u, l]) => l.filter(x => x.severity <= 1).map(x => ({ path: u.fsPath, line: x.range.start.line + 1, error: x.severity === 0, text: x.message.split('\n')[0].slice(0, 300) })));
      },
      settle: async abs => { try { await vscode.workspace.openTextDocument(vscode.Uri.file(abs)); } catch { return; } await new Promise(ok => { const t = setTimeout(done, 1500), w = vscode.languages.onDidChangeDiagnostics(e => { if (e.uris.some(u => u.fsPath === abs)) setTimeout(done, 250); }); function done() { clearTimeout(t); w.dispose(); ok(); } }); },
      preview: (i, rel, before, after) => { const name = path.basename(rel); this.texts.set(`/${i}/antes/${name}`, before); this.texts.set(`/${i}/depois/${name}`, after); if (this.texts.size > 120) for (const k of [...this.texts.keys()].slice(0, 20)) this.texts.delete(k); },
      chats: async (a, most, halt) => {
        const app = q => this.agent.host.web('/contexto', { parte: 'conversas', procurar: q }).catch(() => ''); if (a.onde === 'ia_chat') { const t = await app(String(a.procurar || a.id || '')); return { out: t || 'O IA Chat não respondeu. Abra o MonitorMac.', sum: 'IA Chat' }; }
        const r = await this.others.tool(a, most, halt); if (a.onde || a.id) return r; const t = await app(String(a.procurar || '')); // no IA Chat não há projeto
        return t && !/^Nenhuma conversa/.test(t) ? { ...r, out: `${r.out.slice(0, most * 0.6 | 0)}\n\nNo IA Chat do MonitorMac:\n${t.slice(0, most * 0.35 | 0)}` } : r;
      },
      monitor: (parte, procurar) => this.agent.host.web('/contexto', { parte, procurar }),
      web: async (route, body) => {
        let r; try { r = await api.mac('POST', route, body, 45_000); } catch (e) { throw new T.ToolError(/desconhecido/.test(e.message) ? 'Para isso, atualize o MonitorMac para a versão 2.4.0.' : e.message); }
        if (!r) throw new T.ToolError('O MonitorMac está fechado.'); return String(r.texto || '');
      },
      emit: e => this.event(e), revive: () => this.revive(),
    };
  }

  event(e) {
    if (e.type === 'item') { const i = this.now.items.findIndex(x => x.id === e.item.id), item = i < 0 ? { ...e.item } : Object.assign(this.now.items[i], e.item); if (i < 0) this.now.items.push(item); if (item.kind === 'end' || item.state) this.save(); if (item.state === 'asking') this.alert(); }
    if (e.type === 'delta') { const x = this.now.items.find(x => x.id === e.id); if (x) x.text += e.text; }
    if (e.type === 'pace') this.pace = e.text;
    if (e.type === 'mode') { this.ctx.workspaceState.update('modo', e.mode); this.refresh(); }
    if (e.type === 'full') this.refresh();
    this.post(e);
  }
  /** Pedido esperando com a conversa escondida: avisa uma vez. */
  async alert() { if ([...this.views].some(v => v.visible) || this.alerted) return; this.alerted = true; if (await vscode.window.showInformationMessage('O MacClusterIA está esperando a sua autorização.', 'Ver') === 'Ver') this.open(); this.alerted = false; }

  // MARK: Arquivos enviados

  /** Começa a ler na hora; a pessoa vê o nome e o andamento em cima do texto. */
  add(name, from) {
    if (this.files.length >= 12) return vscode.window.showInformationMessage('Envie até 12 arquivos por vez.');
    const f = { id: id(), name: String(name).replace(/[\r\n\t]/g, ' ').slice(0, 120), state: 'lendo', info: 'lendo' }; this.files.push(f); this.refresh();
    const src = { ...from, dir: path.join(this.ctx.globalStorageUri.fsPath, 'anexos') }, mini = files.thumb(name, src).then(m => { if (m) { f.mini = m; this.refresh(); } });
    f.job = files.read(name, src).then(r => Object.assign(f, r, { state: 'pronto' }), e => Object.assign(f, { state: 'erro', info: e.message })).then(() => mini).then(() => this.refresh());
  }
  /** Junta outra conversa à pergunta, como um arquivo de texto. Vai o fim dela, que é o mais recente. */
  join(i) {
    const c = this.others.list({ all: true }).find(f => f.id === i); if (!c) return; if (this.files.length >= 12) return vscode.window.showInformationMessage('Envie até 12 arquivos por vez.');
    const f = { id: id(), name: `${c.title.replace(/[\/\\]/g, ' ').slice(0, 60)} (${FROM[c.from]}).txt`, state: 'lendo', info: 'lendo' }; this.files.push(f); this.refresh();
    f.job = this.others.read(c).then(m => { const t = Chats.text(m); if (!t) throw new Error('a conversa está vazia'); Object.assign(f, { text: t.length > 400_000 ? '[só o fim da conversa]\n' + t.slice(-400_000) : t, info: `conversa, ${m.length} mensagens`, state: 'pronto' }); }).catch(e => Object.assign(f, { state: 'erro', info: e.message })).then(() => this.refresh());
  }
  async choose() { const l = await vscode.window.showOpenDialog({ canSelectMany: true, openLabel: 'Enviar', title: 'Enviar arquivos para a conversa' }); for (const u of l || []) this.add(path.basename(u.fsPath), { file: u.fsPath }); }
  /** Nomes iguais ganham um número, para o modelo saber de qual está falando. */
  keep(f) { const all = this.agent.files, e = path.extname(f.name), b = f.name.slice(0, f.name.length - e.length); let n = f.name, i = 2; while (all.has(n) && all.get(n) !== f.text) n = `${b} (${i++})${e}`; all.delete(n); all.set(n, f.text); let sum = [...all.values()].reduce((a, t) => a + t.length, 0); for (const [k, t] of all) { if (sum <= 4_000_000 || k === n) break; all.delete(k); sum -= t.length; } return { ...f, name: n }; }

  // MARK: Conversas

  fresh() { this.now = { id: id(), title: '', date: Date.now(), items: [], wire: [], full: 0 }; this.agent.reset(); this.agent.files = new Map(); this.undo.clear(); }
  take(c) {
    this.agent.reset(c.wire || []); this.agent.full = c.full || 0; this.agent.files = new Map(Object.entries(c.files || {})); this.undo.clear(); this.now = c;
    for (const x of c.items) if ((x.kind === 'tool' || x.kind === 'ligar') && (x.state === 'asking' || x.state === 'running')) x.state = 'denied';
    const w = this.agent.wire, done = new Set(w.filter(m => m.role === 'tool').map(m => m.tool_call_id)); // o editor pode ter fechado no meio de um passo
    for (let i = 0; i < w.length; i++) for (const k of [...(w[i].tool_calls || [])].reverse()) if (!done.has(k.id)) w.splice(i + 1, 0, { role: 'tool', tool_call_id: k.id, content: 'Interrompido.' });
  }
  save() { if (!this.now.items.length) return; this.now.wire = this.agent.wire; this.now.full = this.agent.full; this.now.files = Object.fromEntries(this.agent.files); this.now.date = Date.now(); this.store.save(this.now); this.ctx.workspaceState.update('atual', this.now.id); }
  async leave() { if (this.busy) { this.quit = true; this.queue = []; this.agent.stop(); await this.job; } }
  async clear() { await this.leave(); this.fresh(); this.ctx.workspaceState.update('atual', undefined); this.all(); }
  async go(i) { if (i === this.now.id) return this.all(); const c = this.store.load(i); if (!c) return; await this.leave(); this.take(c); this.ctx.workspaceState.update('atual', i); this.all(); }

  // MARK: Tela

  attach(webview, holder) {
    const v = { webview, get visible() { return holder.visible; } }; this.views.add(v);
    webview.options = { enableScripts: true, localResourceRoots: [vscode.Uri.joinPath(this.ctx.extensionUri, 'media')] };
    const uri = f => webview.asWebviewUri(vscode.Uri.joinPath(this.ctx.extensionUri, 'media', f)), nonce = crypto.randomBytes(16).toString('hex');
    webview.html = fs.readFileSync(path.join(__dirname, 'media', 'chat.html'), 'utf8').replaceAll('{{csp}}', `default-src 'none'; style-src ${webview.cspSource}; img-src ${webview.cspSource} data:; script-src 'nonce-${nonce}'`).replaceAll('{{nonce}}', nonce).replace('{{css}}', uri('chat.css')).replace('{{js}}', uri('chat.js'));
    this.look(); webview.onDidReceiveMessage(m => this.receive(m, v).catch(e => vscode.window.showErrorMessage('MacClusterIA: ' + e.message)));
    holder.onDidDispose(() => this.views.delete(v));
  }
  resolveWebviewView(view) { this.side = view; this.attach(view.webview, view); view.onDidDispose(() => { this.side = null; }); view.onDidChangeVisibility(() => { this.refresh(); this.look(); }); }
  tab() { const p = vscode.window.createWebviewPanel('macclusteria.aba', 'MacClusterIA', vscode.ViewColumn.Beside, { enableScripts: true, retainContextWhenHidden: true }); p.iconPath = vscode.Uri.joinPath(this.ctx.extensionUri, 'media', 'icone.png'); this.attach(p.webview, p); }
  open() { return vscode.commands.executeCommand('macclusteria.chat.focus'); }
  post(m, only) { for (const v of only ? [only] : this.views) v.webview.postMessage(m); }
  all(only) { this.post({ type: 'conversa', id: this.now.id, title: this.now.title, items: this.now.items.map(x => x.kind === 'end' ? { ...x, undo: this.undo.has(x.id) } : x) }, only); this.refresh(only); }
  refresh(only) {
    const i = api.info(), e = this.editor(), p = this.agent.project;
    this.post({ type: 'estado', on: !!i, model: i && api.short(i.model), macs: i ? i.macs : [], mac: this.mac && { ...this.mac, modelos: this.mac.modelos.map(m => ({ ...m, nome: api.short(m.nome), inteiro: m.nome })) },  context: i && i.context, folder: p.roots.map(r => path.basename(r)).join(', '), trusted: this.agent.host.trusted(), mode: this.agent.mode, internet: this.agent.web, chats: this.agent.chats, todos: this.allMacs, efforts: this.efforts.map(e => ({ id: e.id, nome: api.EFFORT[e.id][0], sobre: api.EFFORT[e.id][1] })), effort: api.level(this.efforts, this.agent.effort)?.id, files: this.files.map(({ id, name, state, info, mini }) => ({ id, name, state, info, mini })), cluster: this.cluster, melhor: this.mac && this.best(this.mac)?.id, start: this.start, update: { ...this.updates?.state, auto: setting('atualizarSozinho', true), agora: this.ctx.extension?.packageJSON?.version }, useFile: this.useFile, file: e && e.name, lines: e && e.lines, busy: this.busy, full: this.agent.full, queue: this.queue.map(q => q.text) }, only);
  }

  // MARK: MonitorMac: modelos, ligar e desligar

  get start() { const s = setting('ligarSozinho', 'enviar'); return START.includes(s) ? s : 'enviar'; }
  /** O último que a pessoa usou aqui, o escolhido no MonitorMac ou o primeiro que cabe. */
  best(s) { const fit = s.modelos.filter(m => m.onde !== 'nao'), by = i => i && fit.find(m => m.id === i); return by(this.ctx.globalState.get('modelo')) || by(s.preferido) || fit[0] || null; }
  /** Antes de responder: se o modelo está desligado, liga e espera, contando o andamento na conversa. */
  async ready(again = false) {
    if (api.info()) return; if (!again && this.start === 'nao') throw new Error(api.OFF);
    const item = { id: id(), kind: 'ligar', state: 'running', name: 'o modelo', text: 'Falando com o MonitorMac' }, t0 = Date.now(), show = o => { if (Object.keys(o).some(k => o[k] !== item[k]) || !this.now.items.some(x => x.id === item.id)) this.event({ type: 'item', item: Object.assign(item, o) }); }, nap = () => new Promise(k => setTimeout(k, 600)); show({}); this.waking = true;
    try {
      let s = await this.wake();
      if (s.estado !== 'ligado' && s.estado !== 'ligando' && !this.quit && !again) { const b = this.best(s); if (!b) throw new Error(s.modelos.length ? 'Nenhum modelo cabe na memória com a conversa máxima atual. Escolha uma menor ou baixe um modelo menor.' : 'Nenhum modelo neste Mac. Baixe um no MonitorMac, em IA Config.'); s = await api.mac('POST', '/ligar', { id: b.id }); }
      for (;;) {
        if (!s) throw new Error('O MonitorMac fechou antes de ligar o modelo.'); this.mac = s; this.refresh(); const m = s.modelos.find(x => x.id === s.modelo); if (this.quit) return show({ state: 'denied', text: '' });
        if (s.estado === 'ligado' && api.info()) { show({ state: 'done', name: m ? api.short(m.nome) : item.name, text: `${Math.max(1, Math.round((Date.now() - t0) / 1000))} s` }); break; }
        if (s.estado === 'falhou') throw new Error(s.texto || 'O modelo não ligou.'); if (s.estado === 'desligado') throw new Error('O modelo foi desligado antes de terminar de ligar.');
        show({ name: m ? api.short(m.nome) : item.name, text: s.texto || '' }); await nap(); s = await api.mac('GET', '/estado').catch(() => s);
      }
    } catch (e) { show({ state: 'failed', text: '' }); throw e; } finally { this.waking = false; this.look(); }
    this.efforts = await api.levels();
  }

  /** A resposta caiu no meio. Se o MonitorMac está refazendo o cluster, espera e diz que dá para continuar. */
  async revive() {
    for (let i = 0; i < 8 && !this.quit; i++) {
      const s = await api.mac('GET', '/estado').catch(() => null); if (!s) return false; if (s.estado === 'ligando') { await this.ready(true); return !this.quit && !!api.info(); }
      if (s.estado !== 'ligado') return false; await new Promise(k => setTimeout(k, 500));
    }
    return !this.quit && !!api.info();
  }
  /** Pergunta o estado ao MonitorMac. Rápido enquanto liga, devagar no resto, nada com a conversa escondida. */
  async look() {
    clearTimeout(this.timer); if (this.gone) return; const old = JSON.stringify(this.mac || null);
    if ([...this.views].some(v => v.visible)) { try { this.mac = await api.mac('GET', '/estado'); } catch { /* tenta de novo */ }
      const e = await api.levels(); if (JSON.stringify(e) !== JSON.stringify(this.efforts)) { this.efforts = e; this.refresh(); }
      if (this.watching) { const c = this.mac && await api.mac('GET', '/macs').then(r => { this.allMacs = r?.todos; return r?.macs; }, () => 'antigo'); if (JSON.stringify(c) !== JSON.stringify(this.cluster)) { this.cluster = c; this.refresh(); } }
      if (!this.began && this.mac) { this.began = true; const b = this.start === 'abrir' && this.mac.estado === 'desligado' && this.best(this.mac); if (b) try { this.mac = await api.mac('POST', '/ligar', { id: b.id }); } catch { /* a pessoa ainda pode ligar à mão */ } }
      if (JSON.stringify(this.mac || null) !== old) this.refresh(); }
    clearTimeout(this.timer); if (!this.gone) this.timer = setTimeout(() => this.look(), this.mac?.estado === 'ligando' ? 1000 : this.watching ? 3000 : 5000);
  }
  /** Abre o MonitorMac sem tirar o editor da frente e espera ele responder. */
  async wake() {
    for (let i = 0; i < 40; i++) { try { const s = await api.mac('GET', '/estado'); if (s) return s; } catch { /* ainda abrindo */ } if (!i) await new Promise((ok, no) => execFile('/usr/bin/open', ['-g', '-b', APP], e => e ? no(new Error('não achei o MonitorMac neste Mac')) : ok())); await new Promise(k => setTimeout(k, 500)); }
    throw new Error('o MonitorMac não respondeu. Confira se ele está atualizado');
  }
  async power(route, body) {
    if (this.busy && !(this.waking && route === '/desligar')) return vscode.window.showInformationMessage('Espere a resposta terminar, ou pare antes de trocar o modelo.');
    if (body.id) this.ctx.globalState.update('modelo', body.id); await this.wake(); this.mac = await api.mac('POST', route, body); this.refresh(); this.look();
  }

  /** O arquivo aberto e a seleção. A conversa em aba não conta como arquivo. */
  editor() {
    const e = vscode.window.activeTextEditor || vscode.window.visibleTextEditors.find(x => x.document.uri.scheme === 'file'); if (!e || e.document.uri.scheme !== 'file') return null;
    const abs = e.document.uri.fsPath, p = this.agent.project, name = p.roots.some(r => T.Project.inside(r, abs)) ? p.rel(abs) : path.basename(abs), s = e.selection;
    return { e, name, lines: s.isEmpty ? null : [s.start.line + 1, s.end.line + (s.end.character === 0 && s.end.line > s.start.line ? 0 : 1)] };
  }

  async receive(m, v) {
    const p = this.agent.project;
    switch (m.type) {
      case 'pronto': return this.all(v);
      case 'enviar': return this.send(String(m.text || ''));
      case 'parar': this.quit = true; this.queue = []; this.agent.stop(); return this.refresh();
      case 'responder': return this.agent.decide(m.id, { ok: !!m.ok, always: !!m.always, note: m.note ? String(m.note).slice(0, 2000) : '' });
      case 'modo': return this.mode(m.mode);
      case 'chats': this.agent.chats = !this.agent.chats; this.ctx.globalState.update('chats', this.agent.chats); return this.refresh();
      case 'outros': return this.post({ type: 'outros', todos: !!m.todos, list: this.others.list({ all: !!m.todos }).slice(0, 150).map(f => ({ id: f.id, title: f.title, date: f.date, onde: FROM[f.from], projeto: f.here || !f.folder ? '' : path.basename(f.folder), viva: Date.now() - f.date < 600_000 })) }, v);
      case 'juntar': return this.join(String(m.id));
      case 'internet': this.agent.web = !this.agent.web; this.ctx.globalState.update('internet', this.agent.web); return this.refresh();
      case 'macs': try { const r = await api.mac('POST', '/macs', { todos: !!m.todos, ...(Array.isArray(m.usar) ? { usar: m.usar.map(String) } : {}) }); if (r) { this.cluster = r.macs; this.allMacs = r.todos; } } catch (e) { vscode.window.showInformationMessage(`Não deu para mudar os Macs: ${e.message}.`); } return this.refresh();
      case 'religar': return this.power('/ligar', { id: String(m.id || ''), religar: true });
      case 'esforco': if (api.EFFORT[m.id]) { this.agent.effort = m.id; this.ctx.workspaceState.update('esforco', m.id); } return this.refresh();
      case 'anexar': return this.choose();
      case 'soltar': return this.add(path.basename(String(m.nome || 'arquivo')), m.grande ? { bytes: { length: Infinity } } : { bytes: Buffer.from(String(m.b64 || ''), 'base64') });
      case 'soltarCaminhos': for (const u of [].concat(m.uris || []).slice(0, 12)) { const x = vscode.Uri.parse(String(u)); if (x.scheme === 'file') this.add(path.basename(x.fsPath), { file: x.fsPath }); } return;
      case 'tirar': this.files = this.files.filter(f => f.id !== m.id); return this.refresh();
      case 'cluster': this.watching = !!m.on; return m.on ? this.look() : undefined;
      case 'mostrar': return void execFile('/usr/bin/open', ['-b', APP]);
      case 'procurar': return this.updates?.check({ asked: true });
      case 'atualizar': return this.updates?.check({ install: true });
      case 'recarregar': return vscode.commands.executeCommand('workbench.action.reloadWindow');
      case 'ajuste': { const ok = m.k === 'atualizarSozinho' ? typeof m.v === 'boolean' : m.k === 'ligarSozinho' && START.includes(m.v); if (!ok) return; await vscode.workspace.getConfiguration('macclusteria').update(m.k, m.v, vscode.ConfigurationTarget.Global); this.refresh(); if (m.k === 'atualizarSozinho' && m.v) this.updates?.check(); return; }
      case 'usarArquivo': this.useFile = !this.useFile; this.ctx.workspaceState.update('arquivo', this.useFile); return this.refresh();
      case 'nova': return this.clear();
      case 'historico': return this.post({ type: 'historico', list: this.store.list(), now: this.now.id }, v);
      case 'ir': return this.go(m.id);
      case 'apagar': if (m.id === this.now.id) await this.clear(); this.store.remove(m.id); return this.post({ type: 'historico', list: this.store.list(), now: this.now.id }, v);
      case 'copiar': return vscode.env.clipboard.writeText(String(m.text));
      case 'inserir': return this.insert(String(m.text));
      case 'buscar': { const q = String(m.q || ''), hit = p.roots.length ? (q ? (await T.find(p, q.replace(/[*?]/g, ''), this.agent.host.trusted()).catch(() => ({ hit: [] }))).hit : [...new Set(vscode.workspace.textDocuments.filter(d => d.uri.scheme === 'file' && p.roots.some(r => T.Project.inside(r, d.uri.fsPath))).map(d => p.rel(d.uri.fsPath))), ...(await p.files(this.agent.host.trusted())).slice(0, 12).map(f => p.rel(f))]) : []; return this.post({ type: 'achados', q, list: [...new Set(hit)].slice(0, 12) }, v); }
      case 'arquivo': { const abs = p.resolve(String(m.path)); if (!fs.existsSync(abs) || fs.statSync(abs).isDirectory()) return; const d = await vscode.workspace.openTextDocument(vscode.Uri.file(abs)), at = Math.max(0, Math.min(d.lineCount, m.line | 0 || 1) - 1), r = new vscode.Range(at, 0, at, 0); return vscode.window.showTextDocument(d, { selection: r, preview: true, viewColumn: this.column() }); }
      case 'diff': { const k = [...this.texts.keys()].find(k => k.startsWith(`/${m.id}/antes/`)); if (!k) return vscode.window.showInformationMessage('Esta comparação é de uma sessão anterior do editor.'); const u = x => vscode.Uri.from({ scheme: 'macclusteria', path: x }); return vscode.commands.executeCommand('vscode.diff', u(k), u(k.replace('/antes/', '/depois/')), `${path.basename(k)}: antes e depois`, { preview: true, viewColumn: this.column() }); }
      case 'desfazer': { const c = this.undo.get(m.id); if (!c || this.busy) return; this.undo.delete(m.id); const r = await this.agent.undo(c); const x = this.now.items.find(x => x.id === m.id); this.event({ type: 'item', item: { ...x, undo: false, undone: r.kept.length ? `Desfeito, menos ${r.kept.join(', ')}, que mudou depois` : 'Mudanças desfeitas' } }); return; }
      case 'pasta': return vscode.commands.executeCommand('workbench.action.files.openFolder');
      case 'confiar': return vscode.commands.executeCommand('workbench.trust.manage');
      case 'monitor': this.mac = await this.wake(); this.refresh(); return this.look();
      case 'olhar': return this.look();
      case 'ligar': return this.power('/ligar', { id: String(m.id || ''), contexto: m.contexto | 0 || undefined });
      case 'desligar': return this.power('/desligar', {});
      case 'aba': return this.tab();
      case 'site': if (/^https?:\/\//i.test(m.url)) return vscode.env.openExternal(vscode.Uri.parse(m.url));
    }
  }
  /** No Full nada espera autorização. Na primeira vez em cada projeto, confirma. */
  async mode(k) {
    if (!MODES[k]) return this.refresh();
    if (k === 'full' && !this.ctx.workspaceState.get('fullAceito')) {
      const go = 'Ativar o Full', r = await vscode.window.showWarningMessage('Ativar o modo Full neste projeto?', { modal: true, detail: 'A IA edita arquivos e roda comandos sem perguntar, com as mesmas permissões que você tem no Terminal. Um erro dela pode apagar coisas também fora do projeto, e Desfazer só volta os arquivos que ela editou. Use com o projeto salvo no Git.' }, go);
      if (r !== go) return this.refresh(); this.ctx.workspaceState.update('fullAceito', true);
    }
    this.agent.mode = k; this.ctx.workspaceState.update('modo', k); const w = this.agent.waiting, x = w && this.now.items.find(i => i.id === w);
    if (k === 'full' && x && !(x.warn && x.name === 'rodar_comando')) this.agent.decide(w, { ok: true }); // o pedido que já estava na tela
    return this.refresh();
  }
  column() { const t = vscode.window.tabGroups?.activeTabGroup; return t?.activeTab?.input?.viewType?.includes('macclusteria') ? vscode.ViewColumn.One : undefined; }
  async insert(text) { const f = this.editor(); if (!f) return vscode.window.showInformationMessage('Abra um arquivo para inserir o código.'); await f.e.edit(b => b.replace(f.e.selection, text)); vscode.window.showTextDocument(f.e.document, f.e.viewColumn); }

  // MARK: Tarefas

  /** Pergunta nova. Com uma tarefa em andamento, entra na fila. `file`: leva o arquivo aberto mesmo com a opção desligada. */
  async send(text, { file = false } = {}) {
    const sent = this.files.filter(f => f.state !== 'erro'); text = text.trim() || (sent.length ? 'Veja o que enviei.' : ''); if (!text) return; this.files = []; const q = { text, files: sent, src: this.useFile || file ? this.source() : null };
    if (this.busy) { this.queue.push(q); return this.refresh(); }
    this.busy = true; this.quit = false; this.job = this.work(q); await this.job;
  }
  source() {
    const f = this.editor(); if (!f) return null; const most = Math.min(20_000, (api.info()?.context || 8192) * 0.6 | 0);
    return { name: f.name, lines: f.lines, text: f.lines ? f.e.document.getText(f.e.selection).slice(0, most) : null, inside: this.agent.project.roots.length > 0 };
  }
  async work(q) {
    try {
      while (q) {
        const item = { id: id(), kind: 'user', text: q.text, file: q.src && (q.src.lines ? `${q.src.name}:${q.src.lines.join('-')}` : q.src.name) }; if (q.files.length) item.files = q.files.map(f => ({ name: f.name, info: f.state === 'pronto' ? f.info : '', mini: f.mini })); if (!this.now.title) { this.now.title = q.text.replace(/\s+/g, ' ').slice(0, 70); }
        this.pace = ''; this.event({ type: 'item', item }); this.post({ type: 'titulo', title: this.now.title }); this.refresh();
        try { await this.ready(); } catch (e) { this.event({ type: 'item', item: { id: id(), kind: 'end', bad: true, files: [], note: e.message } }); this.save(); this.files.unshift(...q.files); this.post({ type: 'devolver', text: [q, ...this.queue].map(x => x.text).join('\n\n') }); break; }
        await Promise.all(q.files.map(f => f.job)); if (q.files.length) { q.files = q.files.map(f => f.state === 'pronto' ? this.keep(f) : f); this.event({ type: 'item', item: { ...item, files: q.files.map(f => ({ name: f.name, info: f.info, mini: f.mini, bad: f.state === 'erro' })) } }); }
        if (this.quit) { this.event({ type: 'item', item: { id: id(), kind: 'end', files: [], note: 'Interrompido' } }); this.save(); break; }
        let { content } = await attach(q.text, this.agent.project, this.agent.host.read, Math.min(40_000, (api.info()?.context || 8192) * 0.8 | 0));
        if (q.src) content += q.src.lines ? `\n\nTrecho selecionado em ${q.src.name}, linhas ${q.src.lines.join(' a ')}:\n\`\`\`\n${q.src.text}\n\`\`\`` : q.src.inside ? `\n\n(Arquivo aberto no editor: ${q.src.name})` : '';
        const good = q.files.filter(f => f.state === 'pronto'), lost = q.files.filter(f => f.state === 'erro'); if (good.length) content += enclose(good, Math.min(120_000, (api.info()?.context || 8192) * 1.1 | 0)); if (lost.length) content += `\n\n(Não deu para ler: ${lost.map(f => `${f.name}, ${f.info}`).join('; ')})`;
        const r = await this.agent.run(content); if (r.changes.size) { const end = this.now.items.at(-1); this.undo.set(end.id, r.changes); this.post({ type: 'item', item: { ...end, undo: true } }); }
        this.save(); q = this.agent.halted ? null : this.queue.shift();
      }
    } finally { this.busy = false; this.queue = []; this.refresh(); }
  }
}

/** Procura versões no GitHub. Sozinho, se a pessoa deixou; senão, só quando ela clica. */
function updater(ctx, net) {
  return new Updates({ now: ctx.extension?.packageJSON?.version || '0.0.0', dir: path.join(ctx.globalStorageUri.fsPath, 'atualizacao'), auto: () => setting('atualizarSozinho', true), net,
    memory: { get: (k, d) => ctx.globalState.get(k, d), set: (k, v) => ctx.globalState.update(k, v) }, install: f => vscode.commands.executeCommand('workbench.extensions.installExtension', vscode.Uri.file(f)) });
}

function activate(ctx) {
  const chat = new Chat(ctx), bar = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 90); bar.command = 'macclusteria.abrir';
  const status = () => { const i = api.info(); bar.text = i ? '$(sparkle) MacClusterIA' : '$(circle-slash) MacClusterIA'; bar.tooltip = i ? `${api.short(i.model)} em ${i.macs.length} ${i.macs.length === 1 ? 'Mac' : 'Macs'}` : 'Modelo desligado. Clique para escolher e ligar.'; bar.show(); chat.refresh(); chat.look(); };
  let soon; const later = () => { clearTimeout(soon); soon = setTimeout(() => chat.refresh(), 120); };
  chat.updates = updater(ctx); chat.updates.changed = () => chat.refresh();
  const check = async () => { const v = await chat.updates.check(); if (v && await vscode.window.showInformationMessage(`O MacClusterIA foi atualizado para a versão ${v}. Recarregue a janela para usar.`, 'Recarregar') === 'Recarregar') vscode.commands.executeCommand('workbench.action.reloadWindow'); }, daily = setInterval(check, 6 * 3600_000); setTimeout(check, 8000).unref?.(); daily.unref?.();
  fs.watchFile(api.FILE, { interval: 3000 }, status);
  const cmd = (n, f) => vscode.commands.registerCommand('macclusteria.' + n, f), about = async text => { await chat.open(); chat.send(text, { file: true }); };
  ctx.subscriptions.push(bar, { dispose: () => { fs.unwatchFile(api.FILE, status); chat.gone = true; clearTimeout(chat.timer); clearInterval(daily); chat.agent.stop(); } },
    vscode.workspace.registerTextDocumentContentProvider('macclusteria', { provideTextDocumentContent: u => chat.texts.get(u.path) || '' }),
    vscode.window.registerWebviewViewProvider('macclusteria.chat', chat, { webviewOptions: { retainContextWhenHidden: true } }),
    vscode.window.onDidChangeActiveTextEditor(later), vscode.window.onDidChangeTextEditorSelection(later), vscode.workspace.onDidChangeWorkspaceFolders(() => { chat.agent.intro = null; later(); }), vscode.workspace.onDidGrantWorkspaceTrust(later),
    vscode.workspace.onDidChangeConfiguration(e => { if (e.affectsConfiguration('macclusteria')) chat.refresh(); }), cmd('abrir', () => chat.open()), cmd('enviar', async () => { await chat.open(); return chat.choose(); }), cmd('procurar', async () => { await chat.updates.check({ asked: true }); const u = chat.updates.state; const go = { nova: 'Atualizar', pronta: 'Recarregar' }[u.estado], r = await vscode.window.showInformationMessage({ dia: 'O MacClusterIA está em dia.', nova: `Saiu a versão ${u.versao} do MacClusterIA.`, pronta: `Versão ${u.versao} instalada. Recarregue a janela para usar.` }[u.estado] || `Não consegui procurar: ${u.erro}.`, ...(go ? [go] : [])); if (r && r === go) await (u.estado === 'nova' ? chat.updates.check({ install: true }) : vscode.commands.executeCommand('workbench.action.reloadWindow')); }), cmd('aba', () => chat.tab()), cmd('nova', () => chat.clear()),
    cmd('explicar', () => about('Explique este trecho de forma simples.')), cmd('corrigir', () => about('Procure erros neste trecho. Para cada um, diga o problema e, se for mesmo um erro, corrija no arquivo.')),
    cmd('alterar', async () => { const want = await vscode.window.showInputBox({ title: 'MacClusterIA', prompt: 'O que mudar neste trecho?', placeHolder: 'Ex.: trate o caso de lista vazia' }); if (want) return about(`Altere este trecho no arquivo: ${want}`); }));
  status(); return { chat };
}
module.exports = { updater, activate, deactivate() {} };
