const vs = acquireVsCodeApi(), $ = i => document.getElementById(i), list = $('lista'), box = $('texto');
let st = { on: false, macs: [], queue: [] }, items = new Map(), waiting = null, menu = null;
const el = (tag, cls, ...kids) => { const e = document.createElement(tag); if (cls) e.className = cls; e.append(...kids.filter(k => k !== null && k !== undefined && k !== '')); return e; };
const button = (cls, text, act, label) => { const b = el('button', cls, text); b.type = 'button'; b.onclick = act; if (label) { b.title = label; b.setAttribute('aria-label', label); } return b; };
const say = (type, more) => vs.postMessage({ type, ...more });

// MARK: Texto. Tudo entra como texto puro; nada do modelo vira HTML.
const PATH = /^(?:[\w.@+-]+\/)*[\w.@+-]+\.[A-Za-z]\w{0,9}(?::(\d+))?(?:-\d+)?$/;
function inline(p, s) {
  for (const t of s.split(/(`[^`\n]+`|\*\*[^*\n]+\*\*|\[[^\]\n]+\]\([^)\s]+\))/)) {
    if (!t) continue; const link = t.match(/^\[([^\]]+)\]\(([^)]+)\)$/);
    if (t[0] === '`' && t.length > 2) { const c = t.slice(1, -1), m = c.match(PATH); p.append(m ? button('caminho', c, () => say('arquivo', { path: c.replace(/:\d+(-\d+)?$/, ''), line: +m[1] || 1 }), 'Abrir ' + c) : el('code', '', c)); }
    else if (t.startsWith('**') && t.length > 4) { const b = el('strong'); inline(b, t.slice(2, -2)); p.append(b); }
    else if (link) p.append(button('caminho', link[1], () => /^https?:/i.test(link[2]) ? say('site', { url: link[2] }) : say('arquivo', { path: link[2].replace(/[:#]L?\d+.*$/, ''), line: +(link[2].match(/[:#]L?(\d+)/) || [])[1] || 1 }), link[2]));
    else p.append(t);
  }
  return p;
}
const WORDS = new Set('abstract as async await break case catch class const continue def default defer del delete do elif else enum export extends extension false final finally fn for from func function guard if implements import in init interface is lambda let match mut new nil none not null or and override package pass private protocol public raise return self static struct super switch this throw throws true try type typeof undefined use using var void while with yield where True False None'.split(' '));
const TOKEN = /(\/\/[^\n]*|\/\*[\s\S]*?(?:\*\/|$)|<!--[\s\S]*?(?:-->|$))|("""[\s\S]*?(?:"""|$)|"(?:\\.|[^"\\\n])*"?|'(?:\\.|[^'\\\n])*'?|`(?:\\.|[^`\\])*`?)|\b(\d[\w.]*)\b|([A-Za-z_]\w*)(?=(\s*\()?)/g, HASH = /(^|\s)(#[^\n]*)/;
function paint(pre, code, lang) {
  if (code.length > 30000) { pre.append(code); return pre; } const hash = /^(py|python|sh|bash|zsh|shell|rb|ruby|ya?ml|toml|dockerfile|make)/i.test(lang);
  const part = s => { let at = 0; for (const m of s.matchAll(TOKEN)) { const c = m[1] ? 'c' : m[2] ? 's' : m[3] ? 'n' : WORDS.has(m[4]) ? 'k' : m[5] ? 'f' : ''; if (!c) continue; pre.append(s.slice(at, m.index), el('span', c, m[0])); at = m.index + m[0].length; } pre.append(s.slice(at)); };
  if (!hash) part(code); else code.split('\n').forEach((l, i) => { if (i) pre.append('\n'); const m = l.match(HASH); if (m) { part(l.slice(0, m.index + m[1].length)); pre.append(el('span', 'c', m[2])); } else part(l); });
  return pre;
}
function copyButton(get) { const b = button('leve', 'Copiar', () => { say('copiar', { text: get() }); b.textContent = 'Copiado'; setTimeout(() => { b.textContent = 'Copiar'; }, 1500); }); return b; }
function markdown(root, text) {
  root.replaceChildren(); const lines = text.split('\n'); let i = 0;
  const start = /^\s*(```|#{1,6} |[-*+] |\d+[.)] |>|\|.*\|\s*$)/;
  while (i < lines.length) {
    const l = lines[i], fence = l.match(/^\s*```\s*([^\s`]*)/), h = l.match(/^(#{1,6}) (.*)/);
    if (fence) { const body = []; i++; while (i < lines.length && !/^\s*```\s*$/.test(lines[i])) body.push(lines[i++]); i++; const code = body.join('\n'); root.append(el('div', 'codigo', el('div', 'barra', el('span', '', fence[1] || 'código'), el('span', 'vao'), button('leve', 'Inserir', () => say('inserir', { text: code }), 'Inserir no arquivo aberto'), copyButton(() => code)), paint(el('pre'), code, fence[1]))); }
    else if (h) { root.append(inline(el(h[1].length < 3 ? 'h2' : 'h3'), h[2])); i++; }
    else if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(l)) { root.append(el('hr')); i++; }
    else if (/^\s*([-*+]|\d+[.)]) /.test(l)) { const u = el(/^\s*\d/.test(l) ? 'ol' : 'ul'); if (u.tagName === 'OL') u.start = parseInt(l.trim(), 10); while (i < lines.length && /^\s*([-*+]|\d+[.)]) /.test(lines[i])) { const m = lines[i].match(/^(\s*)(?:[-*+]|\d+[.)]) (.*)/), li = inline(el('li', m[1].length > 1 ? 'dentro' : ''), m[2]); i++; while (i < lines.length && /^\s{2,}\S/.test(lines[i]) && !start.test(lines[i])) { li.append(' '); inline(li, lines[i++].trim()); } u.append(li); } root.append(u); }
    else if (/^\s*\|.*\|\s*$/.test(l) && /^\s*\|[\s:|-]+\|\s*$/.test(lines[i + 1] || '')) { const cells = r => r.trim().slice(1, -1).split('|').map(c => c.trim()), t = el('table'), row = (r, k) => { const tr = el('tr'); cells(r).forEach(c => tr.append(inline(el(k), c))); t.append(tr); }; row(l, 'th'); i += 2; while (i < lines.length && /^\s*\|.*\|\s*$/.test(lines[i])) row(lines[i++], 'td'); root.append(el('div', 'rolavel', t)); }
    else if (/^\s*>/.test(l)) { const q = []; while (i < lines.length && /^\s*>/.test(lines[i])) q.push(lines[i++].replace(/^\s*> ?/, '')); root.append(inline(el('blockquote'), q.join('\n'))); }
    else if (!l.trim()) i++;
    else { const p = [l]; i++; while (i < lines.length && lines[i].trim() && !start.test(lines[i])) p.push(lines[i++]); root.append(inline(el('p'), p.join('\n'))); }
  }
}

// MARK: Passos
const DID = { listar_pasta: ['Vendo a pasta', 'Viu a pasta'], ler_arquivo: ['Lendo', 'Leu'], procurar_arquivos: ['Procurando arquivos', 'Procurou arquivos'], procurar_texto: ['Procurando', 'Procurou'], ver_erros: ['Vendo os erros', 'Viu os erros'], editar_arquivo: ['Editando', 'Editou'], criar_arquivo: ['Criando', 'Criou'], rodar_comando: ['Rodando', 'Rodou'], ler_anexo: ['Lendo', 'Leu'] };
function diffTable(d, more) { const t = el('div', 'dif'); for (const x of d) t.append(x.k === '~' ? el('div', 'pulo', '⋯') : el('div', x.k === '+' ? 'mais' : x.k === '-' ? 'menos' : '', el('span', 'num', String(x.n)), el('span', 'sinal', x.k), el('span', 'cod', x.s || ' '))); if (more) t.append(el('div', 'pulo', `mais ${more} linhas; veja no editor`)); return t; }
const fold = (title, body, open) => { const d = el('details', '', el('summary', '', title), body); d.open = open; return d; };
function step(x, was) {
  const asking = x.state === 'asking', running = x.state === 'running', names = DID[x.name] || [x.name, x.name], cmd = x.name === 'rodar_comando', edit = !!x.diff, open = was?.querySelector('details')?.open;
  const target = x.path ? button('caminho', x.path, () => say(edit && x.state !== 'done' ? 'diff' : 'arquivo', { id: x.id, path: x.path, line: x.line || x.diff?.find(l => l.k === '+')?.n || 1 }), 'Abrir ' + x.path) : cmd ? null : el('span', 'alvo', x.target === '.' ? 'raiz do projeto' : x.target);
  const sum = x.state === 'denied' ? 'não autorizado' : x.state === 'failed' && !cmd ? null : edit && x.sum ? el('span', '', el('span', 'verde', x.sum.split(' ')[0]), ' ', el('span', 'vermelho', x.sum.split(' ')[1])) : x.sum;
  const e = el('div', `passo ${x.state}`, el('i', 'ponto'), el('div', 'corpo', el('div', 'cab', el('span', 'verbo', running || asking ? (cmd && asking ? 'Quer rodar um comando' : names[0]) : names[1]), target, sum ? el('span', 'soma', sum) : null, edit ? button('leve', 'Comparar', () => say('diff', { id: x.id }), 'Ver antes e depois no editor') : null)));
  const body = e.lastChild; if (cmd && !asking) body.append(paint(el('pre', 'cmd'), x.target, 'sh'));
  if (x.state === 'failed' && !cmd) body.append(el('div', 'erro', x.sum));
  if (x.errors) body.append(el('div', 'erro', `O editor apontou ${x.errors} ${x.errors === 1 ? 'erro' : 'erros'} depois da mudança`));
  if (edit) body.append(fold(x.fresh ? 'Arquivo novo' : 'Mudança', diffTable(x.diff, x.more), open ?? x.diff.length <= 40));
  else if (x.output && x.state !== 'denied') { const out = el('pre', 'saida', x.output); if (cmd) body.append(fold('Resultado', out, open ?? (running || x.state === 'failed'))); else { const head = body.firstChild, d = fold('', out, open ?? false); d.className = 'leitura'; d.firstChild.append(head); body.prepend(d); } } // leitura: clicar na linha mostra o que veio
  return e;
}
function ask() {
  const x = waiting && items.get(waiting)?.x, p = $('pedido'); if (!x || x.state !== 'asking') { waiting = null; p.hidden = true; p.replaceChildren(); return; }
  if (p.dataset.id === x.id && !p.hidden) return; p.dataset.id = x.id; const cmd = x.name === 'rodar_comando', why = el('input'); why.placeholder = 'Se não, diga o que fazer (opcional)'; why.setAttribute('aria-label', 'O que fazer em vez disso');
  const go = (ok, always) => { say('responder', { id: x.id, ok, always, note: ok ? '' : why.value }); p.hidden = true; waiting = null; box.focus(); };
  const yes = button('forte', cmd ? 'Rodar' : 'Aceitar', () => go(true)); why.onkeydown = e => { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); go(false); } };
  p.replaceChildren(el('div', 'pergunta', cmd ? 'Rodar este comando?' : x.fresh ? `Criar ${x.path}?` : `Aceitar a mudança em ${x.path}?`), ...[cmd ? paint(el('pre', 'cmd'), x.target, 'sh') : null, el('div', x.warn ? 'erro' : 'nota', x.warn || (cmd ? 'Confira antes: um comando pode mudar ou apagar arquivos.' : ''))].filter(k => k && k.textContent),
    el('div', 'botoes', yes, x.warn ? null : button('', cmd ? 'Sempre este comando' : 'Aceitar todas', () => go(true, true), cmd ? 'Não pergunta mais por este mesmo comando nesta conversa' : 'Passa para o modo Editar sozinho. Comandos continuam perguntando.'), button('', 'Não', () => go(false))), why);
  p.hidden = false; if (document.hasFocus() && !box.value) yes.focus();
}

function build(x, was) {
  if (x.kind === 'user') return el('div', 'user', x.files?.length ? el('div', 'enviados', ...x.files.map(f => el('span', 'anexo' + (f.bad ? ' ruim' : ''), el('span', 'corta', f.name), f.info ? el('span', 'soma', f.info) : null))) : null, el('div', 'balao', x.text), x.file ? el('div', 'nota', x.file) : null);
  if (x.kind === 'tool') return step(x, was);
  if (x.kind === 'ligar') return el('div', `passo ${x.state}`, el('i', 'ponto'), el('div', 'corpo', el('div', 'cab', el('span', 'verbo', { running: 'Ligando', done: 'Ligou', failed: 'Não ligou', denied: 'Parou de esperar' }[x.state]), el('span', '', x.name), x.text ? el('span', 'soma', x.text) : null)));
  if (x.kind === 'thought') { const b = el('div', 'ideia', x.text), d = fold('Pensamento', b, was?.querySelector('details')?.open ?? false); return el('div', 'passo pensou', el('i', 'ponto'), el('div', 'corpo', d)); }
  if (x.kind === 'text') { if (!x.text.trim()) return el('div', 'vazio'); const b = el('div', 'corpo texto'); markdown(b, x.text); return el('div', 'passo fala', el('i', 'ponto'), b); }
  const e = el('div', 'fim');
  if (x.files?.length) e.append(el('div', 'mudou', el('div', 'cab', el('span', 'verbo', x.files.length === 1 ? '1 arquivo mudou' : `${x.files.length} arquivos mudaram`), el('span', 'vao'), x.undone ? null : x.undo ? button('leve', 'Desfazer', () => say('desfazer', { id: x.id }), 'Volta estes arquivos para como estavam') : null), ...x.files.map(f => el('div', 'cab', button('caminho', f.path, () => say('arquivo', { path: f.path })), el('span', 'verde', `+${f.add}`), el('span', 'vermelho', `−${f.del}`), f.fresh ? el('span', 'soma', 'novo') : null)), x.undone ? el('div', 'nota', x.undone) : null));
  const t = [...items.values()].filter(v => v.x.kind === 'text').at(-1); e.append(el('div', x.bad ? 'erro' : 'nota', x.note || '', t && !x.bad ? copyButton(() => t.x.text) : null)); return e;
}
const near = () => list.scrollHeight - list.scrollTop - list.clientHeight < 110, down = () => { list.scrollTop = list.scrollHeight; };
function put(x, quiet) {
  const n = near() || x.kind === 'user', old = items.get(x.id); x = { ...(old?.x || {}), ...x }; if (!old) items.set(x.id, { x }); const e = build(x, old?.e);
  if (old) old.e.replaceWith(e); else list.append(e); items.set(x.id, { x, e }); if (x.state === 'asking') waiting = x.id; if (!quiet) { ask(); if (n) down(); }
}
let dirty = new Set(), frame = 0;
function delta(i, t) { const o = items.get(i); if (!o) return; o.x.text += t; dirty.add(i); if (!frame) frame = requestAnimationFrame(() => { frame = 0; for (const k of dirty) if (items.has(k)) put(items.get(k).x); dirty.clear(); }); }

function welcome() {
  const old = $('inicio'); if (items.size) { old?.remove(); return; }
  const w = el('div', '', el('div', 'marca')); w.id = 'inicio'; w.append(el('h1', '', st.folder ? 'O que vamos fazer?' : 'Como posso ajudar?'), el('p', 'nota', st.folder ? `Trabalho na pasta ${st.folder}. Leio, edito e rodo comandos com a sua autorização.` : 'Abra uma pasta para eu trabalhar no seu projeto. Sem pasta, só converso.'));
  if (!st.on) {
    const m = st.mac, best = m && m.modelos.find(x => x.id === st.melhor);
    if (m?.estado === 'ligando') w.append(el('p', '', m.texto || 'Ligando o modelo'));
    else if (!m) w.append(el('p', '', 'O MonitorMac está fechado. É ele que roda o modelo.'), button('forte', 'Abrir o MonitorMac', () => say('monitor')));
    else if (!best) w.append(el('p', '', 'Baixe um modelo no MonitorMac, em IA Config.'), button('forte', 'Abrir o MonitorMac', () => say('monitor')));
    else { if (m.estado === 'falhou') w.append(el('p', 'erro', m.texto)); if (st.start !== 'nao') w.append(el('p', '', `Envie a primeira mensagem e eu ligo o ${best.nome}.`)); w.append(button(st.start === 'nao' ? 'forte' : 'segundo', st.start === 'nao' ? `Ligar ${best.nome}` : 'Ligar agora', () => turnOn(best.id)), button('leve', 'Escolher outro modelo', () => models(true))); }
  }
  else if (!st.folder) w.append(button('forte', 'Abrir uma pasta', () => say('pasta')));
  else { if (!st.trusted) w.append(el('p', 'erro', 'Você ainda não marcou esta pasta como confiável, então eu só leio.'), button('', 'Rever a confiança', () => say('confiar'))); for (const t of ['Explique como este projeto funciona', 'Procure erros e sugira correções', 'Rode os testes e corrija o que falhar']) w.append(button('ideia-inicial', t, () => { box.value = t; grow(); box.focus(); })); if (st.context && st.context < 16000) w.append(el('p', 'nota', 'A conversa máxima está curta para programar. Em IA Config, escolha média ou longa.')); }
  old ? old.replaceWith(w) : list.append(w);
}
const MODE = { perguntar: 'Perguntar antes de editar', editar: 'Editar sozinho', plano: 'Só planejar' };
function state() {
  $('modo').textContent = MODE[st.mode] || ''; $('modo').className = st.mode || ''; const lv = (st.efforts || []).find(e => e.id === st.effort), ef = $('esforco'); ef.hidden = !lv; ef.textContent = lv ? `Esforço: ${lv.nome.toLowerCase()}` : ''; ef.classList.toggle('ligado', !!lv && lv.id !== 'off'); if (!lv) $('niveis').hidden = true; attached(); $('novidade').hidden = !['nova', 'pronta'].includes(st.update?.estado);
  const f = $('arquivo'); f.hidden = !st.file; f.textContent = st.file ? st.file.split('/').pop() + (st.lines ? `:${st.lines[0] === st.lines[1] ? st.lines[0] : st.lines.join('-')}` : '') : ''; f.classList.toggle('ligado', !!st.useFile); f.setAttribute('aria-pressed', !!st.useFile); f.title = st.file ? `${st.useFile ? 'Vai junto com a pergunta' : 'Não vai junto'}: ${st.file}` : '';
  $('arroba').hidden = !st.folder; $('cheio').textContent = st.full > 0.01 ? `memória ${Math.round(st.full * 100)}%` : ''; $('cheio').title = 'Quanto da conversa máxima está em uso. Perto do limite, os passos antigos são resumidos.'; if (!st.busy) $('ritmo').textContent = '';
  const going = st.mac?.estado === 'ligando'; $('modelo').replaceChildren(el('i', st.on ? 'luz acesa' : going ? 'luz indo' : 'luz'), el('span', 'corta', going ? st.mac.texto || 'Ligando' : st.on ? `${st.model}, ${st.macs.length} ${st.macs.length === 1 ? 'Mac' : 'Macs'}` : 'Modelo desligado'), el('i', 'seta')); if (!$('modelos').hidden) panel(true);
  $('fila').hidden = !st.queue.length; $('fila').replaceChildren(...st.queue.map(q => el('div', 'corta', 'Na fila: ' + q))); box.placeholder = st.busy ? 'Escreva o próximo pedido' : st.folder ? 'Peça uma mudança ou pergunte. Use @ para citar um arquivo' : 'Pergunte alguma coisa';
  list.classList.toggle('ocupado', !!st.busy); go(); welcome();
}
const full = () => box.value.trim() || (st.files || []).some(f => f.state !== 'erro');
function go() { const has = full(), stop = st.busy && !has, b = $('enviar'); b.className = stop ? 'parar' : has ? 'pronto' : ''; b.setAttribute('aria-label', stop ? 'Parar' : 'Enviar'); b.title = stop ? 'Parar (Esc)' : 'Enviar'; b.disabled = !stop && !has; }
const grow = () => { box.style.height = 'auto'; box.style.height = Math.min(box.scrollHeight, 220) + 'px'; go(); };

window.addEventListener('message', ({ data: m }) => {
  if (m.type === 'conversa') { items = new Map(); waiting = null; list.replaceChildren(); $('titulo').textContent = m.title || 'Conversa nova'; for (const x of m.items) put(x, true); ask(); welcome(); down(); $('painel').hidden = true; }
  if (m.type === 'titulo') $('titulo').textContent = m.title;
  if (m.type === 'item') { put(m.item); welcome(); } if (m.type === 'delta') delta(m.id, m.text); if (m.type === 'pace') $('ritmo').textContent = m.text.split(',').slice(0, 2).join(',');
  if (m.type === 'devolver' && !box.value.trim()) { box.value = m.text; grow(); }
  if (m.type === 'estado') { st = m; state(); }
  if (m.type === 'historico') { const p = $('painel'), day = t => new Date(t).toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }); p.replaceChildren(...(m.list.length ? m.list.map(c => el('div', c.id === m.now ? 'conversa agora' : 'conversa', button('corta', c.title || 'Sem título', () => say('ir', { id: c.id })), el('span', 'soma', day(c.date)), button('mudo', '×', () => say('apagar', { id: c.id }), 'Apagar a conversa'))) : [el('p', 'nota', 'Nenhuma conversa neste projeto ainda.')])); p.hidden = false; }
  if (m.type === 'achados' && menu && m.q === menu.q) { menu.list = m.list; menu.at = 0; drawMenu(); }
});

// MARK: @arquivo
function look() { const m = box.value.slice(0, box.selectionStart).match(/(?:^|\s)@([^\s@"]*)$/); if (!m || !st.folder) { menu = null; return drawMenu(); } if (menu?.q === m[1]) return; menu = { q: m[1], list: menu?.list || [], at: 0 }; say('buscar', { q: m[1] }); }
function drawMenu() { const a = $('achados'); a.hidden = !menu?.list.length; if (a.hidden) return; a.replaceChildren(...menu.list.map((f, i) => { const b = button(i === menu.at ? 'agora' : '', '', () => pick(f)), k = f.lastIndexOf('/'); b.append(el('span', '', f.slice(k + 1)), el('span', 'soma', k > 0 ? f.slice(0, k) : '')); b.setAttribute('role', 'option'); b.setAttribute('aria-selected', i === menu.at); return b; })); a.children[menu.at]?.scrollIntoView({ block: 'nearest' }); }
function pick(f) { const at = box.selectionStart, a = box.value.slice(0, at).replace(/@[^\s@"]*$/, (/\s/.test(f) ? `@"${f}"` : '@' + f) + ' '); box.value = a + box.value.slice(at); box.selectionStart = box.selectionEnd = a.length; menu = null; drawMenu(); box.focus(); grow(); }

// MARK: Modelos
let size = 0, tab = 'modelos';
const gb = b => (b / 1e9).toLocaleString('pt-BR', { minimumFractionDigits: 1, maximumFractionDigits: 1 }) + ' GB', WHERE = { este: 'cabe neste Mac', cluster: 'usa o cluster', nao: 'precisa de mais memória' };
const turnOn = i => { say('ligar', { id: i, contexto: size || undefined }); };
function models(open) {
  tab = 'modelos'; panel(open);
}
const closed = () => [el('p', 'nota', 'O MonitorMac está fechado. Ele guarda e roda os modelos.'), button('forte', 'Abrir o MonitorMac', () => say('monitor'))];
function modelTab(m) {
  if (!m) return closed();
  const on = m.estado === 'ligado', going = m.estado === 'ligando', now = size || m.contexto, split = l => l.map(x => `${x.nome} ${gb(x.bytes)}`).join(', '), rows = m.modelos.map(x => {
    const mine = x.id === m.modelo, b = button(mine ? 'escolha agora' : 'escolha', '', () => { if (!mine) turnOn(x.id); }, x.inteiro); b.dataset.k = x.id; b.disabled = x.onde === 'nao' && !mine;
    b.append(el('span', 'nome', el('i', mine && on ? 'luz acesa' : mine && going ? 'luz indo' : 'luz'), x.nome, el('span', 'vao'), el('span', x.onde === 'nao' ? 'erro' : 'soma', mine && on ? 'ligado' : mine && going ? 'ligando' : WHERE[x.onde] || '')), el('span', 'soma', split(mine && m.macs?.length ? m.macs : x.macs) || gb(x.bytes))); return b; });
  const sizes = el('div', 'tamanhos', el('span', 'soma', 'Conversa máxima'), ...m.contextos.map(c => { const b = button(c.valor === now ? 'ficha ligado' : 'ficha', c.nome, () => { size = c.valor; panel(true); }); b.dataset.k = 'c' + c.valor; b.setAttribute('aria-pressed', c.valor === now); return b; }));
  return [m.estado === 'falhou' ? el('p', 'erro', m.texto) : null, rows.length ? null : el('p', 'nota', 'Nenhum modelo neste Mac. Baixe um no MonitorMac, em IA Config.'), ...rows, sizes, m.modelo && now !== m.contexto ? el('div', 'botoes', button('forte', 'Religar com essa conversa', () => turnOn(m.modelo))) : null, on || going ? el('div', 'botoes', button('', going ? 'Cancelar' : 'Desligar e liberar a memória', () => say('desligar'))) : null];
}

// MARK: Macs do cluster
const LIGHT = { 'no ar': 'luz acesa', procurando: 'luz indo' };
function macTab(m) {
  if (!m) return closed(); const c = st.cluster;
  if (c === 'antigo') return [el('p', 'nota', 'Atualize o MonitorMac para ver os Macs aqui.')]; if (!c) return [el('p', 'nota', 'Procurando os Macs')];
  const rows = c.map(x => { const top = x.maximo || 0, use = x.modelo || 0, bar = el('div', 'medida', el('i')); bar.firstChild.style.width = top ? Math.min(100, use / top * 100) + '%' : '0';
    return el('div', 'mac', el('span', 'nome', el('i', LIGHT[x.estado] || 'luz'), el('span', 'corta', x.nome), el('span', 'vao'), el('span', 'soma', x.este ? 'este Mac' : x.estado === 'no ar' ? x.ligacao || '' : x.estado)), el('span', 'soma', [x.chip, x.temp && `${Math.round(x.temp)} °C`, x.livre !== undefined && `${gb(x.livre)} livres`].filter(Boolean).join(', ')),
      use ? el('span', 'soma', `${gb(use)} do modelo aqui, de ${gb(top)} possíveis`) : top ? el('span', 'soma', `pode dar até ${gb(top)} à IA`) : null, use ? bar : null, x.usar === false ? el('span', 'soma', 'fora do cluster de IA') : null); });
  const live = c.filter(x => x.estado === 'no ar' && x.usar !== false), sum = live.reduce((a, x) => a + (x.maximo || 0), 0);
  return [el('p', 'nota', `${live.length} de ${c.length} ${c.length === 1 ? 'Mac' : 'Macs'} no ar, até ${gb(sum)} para a IA${m.estado === 'ligado' && m.macs?.length ? `. O modelo usa ${m.macs.length}` : ''}.`), ...rows, c.some(x => x.estado === 'sem resposta') ? el('p', 'nota', 'Um Mac dormindo acorda sozinho quando o modelo precisa dele.') : null, el('div', 'botoes', keyed(button('', 'Mudar no MonitorMac', () => say('mostrar'), 'Abre o MonitorMac, onde fica IA Config'), 'mostrar'))];
}

// MARK: Ajustes
const keyed = (b, k) => { b.dataset.k = k; return b; };
const ago = t => { const m = Math.round((Date.now() - t) / 60000); return m < 1 ? 'agora' : m < 60 ? `há ${m} min` : m < 1440 ? `há ${Math.round(m / 60)} h` : `em ${new Date(t).toLocaleDateString('pt-BR')}`; };
function setTab() {
  const u = st.update || {}, says = { '': 'Ainda não procurei versão nova.', dia: `Em dia. Conferi no GitHub ${ago(u.quando)}.`, procurando: 'Procurando no GitHub', baixando: `Baixando a versão ${u.versao}`, nova: `A versão ${u.versao} está no GitHub.`, pronta: `Versão ${u.versao} instalada. Recarregue a janela para usar.`, erro: `Não consegui: ${u.erro}.` }[u.estado || ''];
  const busy = u.estado === 'procurando' || u.estado === 'baixando', sw = keyed(button('chave', '', () => say('ajuste', { k: 'atualizarSozinho', v: !u.auto })), 'auto'); sw.setAttribute('role', 'switch'); sw.setAttribute('aria-checked', !!u.auto); sw.append(el('span', '', 'Atualizar sozinho pelo GitHub'), el('i'));
  const act = u.estado === 'nova' ? button('forte', `Atualizar para ${u.versao}`, () => say('atualizar')) : u.estado === 'pronta' ? button('forte', 'Recarregar a janela', () => say('recarregar')) : button('', 'Procurar agora', () => say('procurar')); act.disabled = busy;
  const pick = [['enviar', 'Ao enviar', 'Liga quando você manda a primeira mensagem'], ['abrir', 'Ao abrir', 'Liga assim que a conversa aparece, se o MonitorMac estiver aberto. Já ocupa a memória'], ['nao', 'Não', 'Você liga pelo nome do modelo']];
  return [el('h3', '', 'Atualizações'), sw, el('p', u.estado === 'erro' ? 'erro' : 'nota', says), el('div', 'botoes', keyed(act, 'versao')), el('h3', '', 'Ligar o modelo sozinho'), el('div', 'tamanhos solto', ...pick.map(([v, n]) => { const b = keyed(button(st.start === v ? 'ficha ligado' : 'ficha', n, () => say('ajuste', { k: 'ligarSozinho', v })), 'l' + v); b.setAttribute('aria-pressed', st.start === v); return b; })), el('p', 'nota', pick.find(x => x[0] === st.start)?.[2] + '.'), el('p', 'nota', [`Extensão ${u.agora || ''}`, st.mac?.app && `MonitorMac ${st.mac.app}`].filter(Boolean).join(', '))];
}
const TABS = { modelos: ['Modelos', () => modelTab(st.mac)], macs: ['Macs', () => macTab(st.mac)], ajustes: ['Ajustes', setTab] }; let watching = false;
function panel(open, to) {
  if (to) tab = to; const p = $('modelos'), kept = p.scrollTop, had = document.activeElement?.dataset?.k, watch = !!open && tab === 'macs'; p.hidden = !open; $('modelo').setAttribute('aria-expanded', !!open); if (watch !== watching) { watching = watch; say('cluster', { on: watch }); } if (!open) return;
  const bar = el('div', 'abas', ...Object.entries(TABS).map(([k, [n]]) => { const b = keyed(button(k === tab ? 'aba agora' : 'aba', n, () => panel(true, k)), 'aba' + k); b.setAttribute('role', 'tab'); b.setAttribute('aria-selected', k === tab); return b; })); bar.setAttribute('role', 'tablist');
  p.replaceChildren(bar, ...TABS[tab][1]().filter(Boolean)); p.scrollTop = to ? 0 : kept; if (had) [...p.querySelectorAll('button')].find(b => b.dataset.k === had)?.focus();
}
$('engrenagem').onclick = () => panel($('modelos').hidden || tab !== 'ajustes', 'ajustes');

// MARK: Esforço
const levels = open => { const p = $('niveis'); p.hidden = !open; if (!open) return; p.replaceChildren(...st.efforts.map(e => { const b = button(e.id === st.effort ? 'escolha agora' : 'escolha', '', () => { say('esforco', { id: e.id }); levels(false); box.focus(); }); b.setAttribute('role', 'menuitemradio'); b.setAttribute('aria-checked', e.id === st.effort); b.append(el('span', 'nome', e.nome), el('span', 'nota', e.sobre)); return b; })); (p.querySelector('.agora') || p.firstChild)?.focus(); };
$('esforco').onclick = () => levels($('niveis').hidden);
$('niveis').onkeydown = e => { const l = [...$('niveis').children], i = l.indexOf(document.activeElement); if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); l[(i + (e.key === 'ArrowDown' ? 1 : -1) + l.length) % l.length].focus(); } };

// MARK: Arquivos enviados
function attached() { const a = $('anexos'), l = st.files || []; a.hidden = !l.length; a.replaceChildren(...l.map(f => { const e = el('span', `anexo ${f.state === 'erro' ? 'ruim' : f.state}`, el('span', 'corta', f.name), el('span', 'soma', f.info), button('mudo', '×', () => say('tirar', { id: f.id }), 'Tirar ' + f.name)); e.title = `${f.name}: ${f.info}`; return e; })); }
function give(list) { for (const f of [...list].slice(0, 12)) { if (f.size > 40e6) { say('soltar', { nome: f.name, grande: true }); continue; } const r = new FileReader(); r.onload = () => say('soltar', { nome: f.name || 'imagem.png', b64: String(r.result).split(',')[1] || '' }); r.readAsDataURL(f); } }
$('anexar').onclick = () => say('anexar');
box.addEventListener('paste', e => { const l = [...(e.clipboardData?.files || [])]; if (l.length) { e.preventDefault(); give(l); } });
for (const t of ['dragenter', 'dragover']) window.addEventListener(t, e => { e.preventDefault(); $('form').classList.add('solta'); });
window.addEventListener('dragleave', e => { if (!e.relatedTarget) $('form').classList.remove('solta'); });
window.addEventListener('drop', e => { e.preventDefault(); $('form').classList.remove('solta'); const d = e.dataTransfer; if (d.files.length) return give(d.files); const l = (d.getData('application/vnd.code.uri-list') || d.getData('text/uri-list')).split(/\r?\n/).filter(u => u && u[0] !== '#'); if (l.length) say('soltarCaminhos', { uris: l }); });

$('modelo').onclick = () => { const open = $('modelos').hidden || tab === 'ajustes'; models(open); if (open) say('olhar'); };
window.addEventListener('click', e => { if (!e.target.isConnected) return; if (!$('modelos').hidden && !e.target.closest('#modelos, #modelo, #inicio, #engrenagem')) panel(false); if (!$('niveis').hidden && !e.target.closest('#niveis, #esforco')) levels(false); });

function send() { const t = box.value; if (!full()) { if (st.busy) say('parar'); return; } if (!st.on && st.start === 'nao') { models(true); return; } box.value = ''; grow(); say('enviar', { text: t }); down(); }
$('form').onsubmit = e => { e.preventDefault(); send(); };
box.oninput = () => { grow(); look(); }; box.onclick = look;
const turn = () => { const k = Object.keys(MODE); say('modo', { mode: k[(k.indexOf(st.mode) + 1) % k.length] }); };
box.onkeydown = e => {
  if (e.isComposing) return;
  if (menu?.list.length) { if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); menu.at = (menu.at + (e.key === 'ArrowDown' ? 1 : -1) + menu.list.length) % menu.list.length; return drawMenu(); } if (e.key === 'Enter' || (e.key === 'Tab' && !e.shiftKey)) { e.preventDefault(); return pick(menu.list[menu.at]); } if (e.key === 'Escape') { e.stopPropagation(); menu = null; return drawMenu(); } }
  if (e.key === 'Tab' && e.shiftKey) { e.preventDefault(); return turn(); }
  if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); if (full()) send(); }
};
window.addEventListener('keydown', e => { if (e.key !== 'Escape') return; if (!$('niveis').hidden) { levels(false); $('esforco').focus(); } else if (!$('modelos').hidden) { panel(false); $('modelo').focus(); } else if (!$('painel').hidden) $('painel').hidden = true; else if (st.busy) say('parar'); });
$('arroba').onclick = () => { const s = box.selectionStart, a = box.value.slice(0, s); box.value = a + (a && !/\s$/.test(a) ? ' @' : '@') + box.value.slice(s); box.focus(); box.selectionStart = box.selectionEnd = a.length + (a && !/\s$/.test(a) ? 2 : 1); grow(); look(); };
$('modo').onclick = turn; $('arquivo').onclick = () => say('usarArquivo'); $('nova').onclick = () => { say('nova'); box.focus(); };
$('historia').onclick = () => { if ($('painel').hidden) say('historico'); else $('painel').hidden = true; };
say('pronto');
