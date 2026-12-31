const vscode = require('vscode'), crypto = require('crypto'), path = require('path'), fs = require('fs');
const api = require('./api');

class Chat {
  constructor(ctx) { this.ctx = ctx; this.messages = ctx.workspaceState.get('conversa', []); this.running = null; this.waiting = null; }

  resolveWebviewView(view) {
    this.view = view;
    view.webview.options = { enableScripts: true, localResourceRoots: [vscode.Uri.joinPath(this.ctx.extensionUri, 'media')] };
    const uri = f => view.webview.asWebviewUri(vscode.Uri.joinPath(this.ctx.extensionUri, 'media', f)), nonce = crypto.randomBytes(16).toString('hex');
    view.webview.html = `<!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src ${view.webview.cspSource}; script-src 'nonce-${nonce}'"><link rel="stylesheet" href="${uri('chat.css')}"></head><body>
<header id="estado" role="status"></header><main id="lista" aria-live="polite"></main>
<form id="form"><label class="linha"><input type="checkbox" id="arquivo"> <span id="nome">Usar o arquivo aberto</span></label><label class="linha"><input type="checkbox" id="pensar"> Pensar antes de responder</label>
<div class="caixa"><textarea id="texto" rows="3" placeholder="Pergunte alguma coisa" aria-label="Mensagem"></textarea><button id="enviar" type="submit">Enviar</button></div></form>
<script nonce="${nonce}" src="${uri('chat.js')}"></script></body></html>`;
    view.webview.onDidReceiveMessage(m => this.receive(m));
    view.onDidDispose(() => { this.view = null; });
    view.onDidChangeVisibility(() => this.refresh());
  }

  post(m) { if (this.view) this.view.webview.postMessage(m); }
  refresh() {
    const i = api.info(), e = vscode.window.activeTextEditor;
    this.post({ type: 'estado', on: !!i, model: i && i.model, macs: i && i.macs, file: e && path.basename(e.document.fileName), selection: !!(e && !e.selection.isEmpty) });
  }
  save() { this.ctx.workspaceState.update('conversa', this.messages.slice(-60)); }

  async receive(m) {
    if (m.type === 'pronto') { this.post({ type: 'tudo', messages: this.messages.map(({ role, show, content }) => ({ role, text: show || content })) }); this.refresh(); if (this.waiting) { const w = this.waiting; this.waiting = null; this.ask(...w); } }
    if (m.type === 'enviar') this.ask(m.text, { file: m.file, think: m.think });
    if (m.type === 'parar' && this.running) this.running.stop();
    if (m.type === 'copiar') vscode.env.clipboard.writeText(m.text);
    if (m.type === 'inserir') this.insert(m.text);
    if (m.type === 'abrir') vscode.env.openExternal(vscode.Uri.file('/Applications/MonitorMac.app'));
  }

  async insert(text) {
    const e = vscode.window.activeTextEditor || vscode.window.visibleTextEditors[0];
    if (!e) return vscode.window.showInformationMessage('Abra um arquivo para inserir o código.');
    await e.edit(b => b.replace(e.selection, text)); vscode.window.showTextDocument(e.document, e.viewColumn);
  }

  /** Trecho do editor que acompanha a pergunta: a seleção ou o arquivo. */
  static source(limit) {
    const e = vscode.window.activeTextEditor || vscode.window.visibleTextEditors[0]; if (!e) return null;
    const all = e.selection.isEmpty, text = e.document.getText(all ? undefined : e.selection);
    return { name: path.basename(e.document.fileName), lang: e.document.languageId, text: text.slice(0, limit), cut: text.length > limit };
  }

  async open() { await vscode.commands.executeCommand('macclusteria.chat.focus'); }
  async start(text, o) { if (this.view) { await this.open(); this.ask(text, o); } else { this.waiting = [text, o]; await this.open(); } }
  clear() { if (this.running) this.running.stop(); this.messages = []; this.save(); this.post({ type: 'tudo', messages: [] }); }

  async ask(text, { file = false, think = false } = {}) {
    if (this.running || !text.trim()) return;
    const i = api.info(), src = file ? Chat.source((i ? i.context : 8192) * 1.5) : null;
    const content = src ? `${text}\n\nArquivo ${src.name}${src.cut ? ' (só o começo)' : ''}:\n\`\`\`${src.lang}\n${src.text}\n\`\`\`` : text, show = src ? `${text}\n(com ${src.name})` : text;
    this.messages.push({ role: 'user', content, show }); this.post({ type: 'nova', role: 'user', text: show }); this.post({ type: 'nova', role: 'assistant', text: '' });
    this.running = api.chat(this.messages.map(({ role, content }) => ({ role, content })), { think, onText: t => this.post({ type: 'mais', text: t }), onThought: t => this.post({ type: 'ideia', text: t }), onPace: t => this.post({ type: 'ritmo', text: t }) });
    try {
      const r = await this.running.promise;
      if (r.text) this.messages.push({ role: 'assistant', content: r.text }); else this.messages.pop();
      this.post({ type: 'fim', note: [r.stopped && 'Interrompido', api.pace(r)].filter(Boolean).join('. ') });
    } catch (e) { this.messages.pop(); this.post({ type: 'fim', note: e.message, bad: true }); }
    this.running = null; this.save(); this.refresh();
  }
}

/** Mostra a mudança lado a lado e só aplica se a pessoa aceitar. */
async function change(preview) {
  const e = vscode.window.activeTextEditor; if (!e || e.selection.isEmpty) return vscode.window.showInformationMessage('Selecione o trecho que quer alterar.');
  const want = await vscode.window.showInputBox({ title: 'MacClusterIA', prompt: 'O que mudar neste trecho?', placeHolder: 'Ex.: trate o caso de lista vazia' }); if (!want) return;
  const doc = e.document, range = new vscode.Range(e.selection.start, e.selection.end), old = doc.getText(range), version = doc.version;
  try {
    const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: 'MacClusterIA está escrevendo', cancellable: true }, async (p, token) => {
      const c = api.chat([{ role: 'user', content: `Altere o trecho abaixo, do arquivo ${path.basename(doc.fileName)}. Pedido: ${want}\nDevolva só o trecho completo já alterado, em um único bloco de código, com o mesmo recuo.\n\`\`\`${doc.languageId}\n${old}\n\`\`\`` }]);
      token.onCancellationRequested(() => c.stop()); return c.promise;
    });
    if (r.stopped || !r.text) return;
    const text = doc.getText(), a = doc.offsetAt(range.start), b = doc.offsetAt(range.end), id = crypto.randomBytes(4).toString('hex');
    const left = preview.put(`${id}/antes/${path.basename(doc.fileName)}`, text), right = preview.put(`${id}/depois/${path.basename(doc.fileName)}`, text.slice(0, a) + api.code(r.text) + text.slice(b));
    await vscode.commands.executeCommand('vscode.diff', left, right, `${path.basename(doc.fileName)}: antes e depois`);
    const ok = await vscode.window.showInformationMessage('Aplicar esta mudança?', 'Aplicar', 'Descartar');
    await vscode.commands.executeCommand('workbench.action.closeActiveEditor');
    if (ok !== 'Aplicar') return;
    if (doc.version !== version) return vscode.window.showWarningMessage('O arquivo mudou enquanto isso. Nada foi aplicado.');
    const w = new vscode.WorkspaceEdit(); w.replace(doc.uri, range, api.code(r.text)); await vscode.workspace.applyEdit(w); vscode.window.showTextDocument(doc);
  } catch (err) { vscode.window.showErrorMessage(err.message); }
}

function activate(ctx) {
  const chat = new Chat(ctx), texts = new Map(), bar = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 90);
  const preview = { put(p, t) { texts.set('/' + p, t); return vscode.Uri.from({ scheme: 'macclusteria', path: '/' + p }); } };
  bar.command = 'macclusteria.abrir';
  const status = () => { const i = api.info(); bar.text = i ? '$(sparkle) MacClusterIA' : '$(circle-slash) MacClusterIA'; bar.tooltip = i ? `${i.model} em ${i.macs.length} ${i.macs.length === 1 ? 'Mac' : 'Macs'}` : 'Modelo desligado. Ligue no MonitorMac, aba IA Chat.'; bar.show(); chat.refresh(); };
  fs.watchFile(api.FILE, { interval: 3000 }, status);
  const cmd = (n, f) => vscode.commands.registerCommand('macclusteria.' + n, f);
  ctx.subscriptions.push(bar, { dispose: () => fs.unwatchFile(api.FILE, status) },
    vscode.workspace.registerTextDocumentContentProvider('macclusteria', { provideTextDocumentContent: u => texts.get(u.path) || '' }),
    vscode.window.registerWebviewViewProvider('macclusteria.chat', chat, { webviewOptions: { retainContextWhenHidden: true } }),
    vscode.window.onDidChangeActiveTextEditor(() => chat.refresh()), vscode.window.onDidChangeTextEditorSelection(() => chat.refresh()),
    cmd('abrir', () => chat.open()), cmd('nova', () => chat.clear()), cmd('explicar', () => chat.start('Explique este trecho de forma simples.', { file: true })),
    cmd('corrigir', () => chat.start('Procure erros neste trecho. Para cada um, diga o problema e mostre a correção.', { file: true })), cmd('alterar', () => change(preview)));
  status();
}
module.exports = { activate, deactivate() {} };
