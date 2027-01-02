const vs = acquireVsCodeApi(), $ = i => document.getElementById(i), list = $('lista'), box = $('texto');
let st = { on: false, macs: [], queue: [] }, items = new Map(), waiting = null, menu = null;
const el = (tag, cls, ...kids) => { const e = document.createElement(tag); if (cls) e.className = cls; e.append(...kids.filter(k => k !== null && k !== undefined && k !== '')); return e; };
const button = (cls, text, act, label) => { const b = el('button', cls, text); b.type = 'button'; b.onclick = act; if (label) { b.title = label; b.setAttribute('aria-label', label); } return b; };
const icon = (n, cls) => { const N = 'http://www.w3.org/2000/svg', s = document.createElementNS(N, 'svg'), u = document.createElementNS(N, 'use'); s.setAttribute('class', cls ? 'ic ' + cls : 'ic'); s.setAttribute('aria-hidden', 'true'); u.setAttribute('href', '#i-' + n); s.append(u); return s; };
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
const DID = { listar_pasta: ['Vendo a pasta', 'Viu a pasta'], ler_arquivo: ['Lendo', 'Leu'], procurar_arquivos: ['Procurando arquivos', 'Procurou arquivos'], procurar_texto: ['Procurando', 'Procurou'], ver_erros: ['Vendo os erros', 'Viu os erros'], editar_arquivo: ['Editando', 'Editou'], criar_arquivo: ['Criando', 'Criou'], rodar_comando: ['Rodando', 'Rodou'], ler_anexo: ['Lendo', 'Leu'], ver_conversas: ['Olhando as outras conversas', 'Olhou as outras conversas'], ver_monitormac: ['Consultando o MonitorMac', 'Consultou o MonitorMac'], buscar_na_web: ['Buscando na internet', 'Buscou na internet'], abrir_pagina: ['Abrindo a página', 'Leu a página'] };
function diffTable(d, more) { const t = el('div', 'dif'); for (const x of d) t.append(x.k === '~' ? el('div', 'pulo', '⋯') : el('div', x.k === '+' ? 'mais' : x.k === '-' ? 'menos' : '', el('span', 'num', String(x.n)), el('span', 'sinal', x.k), el('span', 'cod', x.s || ' '))); if (more) t.append(el('div', 'pulo', `mais ${more} linhas; veja no editor`)); return t; }
const fold = (title, body, open) => { const d = el('details', '', el('summary', '', title), body); d.open = open; return d; };
function step(x, was) {
  const asking = x.state === 'asking', running = x.state === 'running', names = DID[x.name] || [x.name, x.name], cmd = x.name === 'rodar_comando', edit = !!x.diff, open = was?.querySelector('details')?.open;
  const target = x.path ? button('caminho', x.path, () => say(edit && x.state !== 'done' ? 'diff' : 'arquivo', { id: x.id, path: x.path, line: x.line || x.diff?.find(l => l.k === '+')?.n || 1 }), 'Abrir ' + x.path) : cmd ? null : x.name === 'abrir_pagina' && /^https?:/i.test(x.target) ? button('caminho', x.target.replace(/^https?:\/\/(www\.)?/i, '').slice(0, 70), () => say('site', { url: x.target }), 'Abrir no navegador: ' + x.target) : el('span', 'alvo', x.target === '.' ? 'raiz do projeto' : x.target);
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
  const far = st.longe, can = !far || far.pode, mark = x.id + can + !!far; if (p.dataset.id === mark && !p.hidden) return; p.dataset.id = mark; const cmd = x.name === 'rodar_comando', why = el('input'); why.placeholder = 'Se não, diga o que fazer (opcional)'; why.setAttribute('aria-label', 'O que fazer em vez disso');
  const go = (ok, always) => { say('responder', { id: x.id, ok, always, note: ok ? '' : why.value }); p.hidden = true; waiting = null; box.focus(); };
  const yes = button('forte', cmd ? 'Rodar' : 'Aceitar', () => go(true)); why.onkeydown = e => { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); go(false); } };
  if (far) { // quem roda é o outro aparelho: aqui só sim ou não, se ele deixar
    p.replaceChildren(el('div', 'pergunta', cmd ? `Rodar este comando ${far.perto ? 'neste Mac' : `no ${far.onde}`}?` : `Aceitar a mudança em ${x.path || x.target}?`), ...[cmd ? paint(el('pre', 'cmd'), x.target, 'sh') : null, el('div', x.warn ? 'erro' : 'nota', x.warn || (can ? '' : `Autorize no ${far.onde}. Daqui dá para recusar.`))].filter(k => k && k.textContent), el('div', 'botoes', can ? yes : null, button('', 'Não', () => go(false)))); p.hidden = false; if (can && document.hasFocus() && !box.value) yes.focus(); return;
  }
  p.replaceChildren(el('div', 'pergunta', cmd ? 'Rodar este comando?' : x.fresh ? `Criar ${x.path}?` : `Aceitar a mudança em ${x.path}?`), ...[cmd ? paint(el('pre', 'cmd'), x.target, 'sh') : null, el('div', x.warn ? 'erro' : 'nota', x.warn || (cmd ? 'Confira antes: um comando pode mudar ou apagar arquivos.' : ''))].filter(k => k && k.textContent),
    el('div', 'botoes', yes, x.warn ? null : button('', cmd ? 'Sempre este comando' : 'Aceitar todas', () => go(true, true), cmd ? 'Não pergunta mais por este mesmo comando nesta conversa' : 'Passa para o modo Editar sozinho. Comandos continuam perguntando.'), button('', 'Não', () => go(false))), why);
  p.hidden = false; if (document.hasFocus() && !box.value) yes.focus();
}

/** Imagem enviada, em miniatura. Só aceita a figura pronta que a extensão gerou. */
function photo(f, bad, out) { const i = el('img'); if (/^data:image\/jpeg;base64,[\w+/=]+$/.test(f.mini)) i.src = f.mini; i.alt = f.name; const e = el('span', 'foto' + (bad ? ' ruim' : f.state === 'lendo' ? ' lendo' : ''), i, out || '', bad ? el('span', 'aviso', f.info) : ''); e.title = `${f.name}: ${f.info}`; return e; }
function build(x, was) {
  if (x.kind === 'user') return el('div', 'user', x.files?.length ? el('div', 'enviados', ...x.files.map(f => f.mini ? photo(f, f.bad) : el('span', 'anexo' + (f.bad ? ' ruim' : ''), el('span', 'corta', f.name), f.info ? el('span', 'soma', f.info) : null))) : null, el('div', 'balao', x.text), x.file || x.de ? el('div', 'nota', [x.file, x.de && `pelo ${x.de}`].filter(Boolean).join(', ')) : null);
  if (x.kind === 'tool') return step(x, was);
  if (x.kind === 'ligar') return el('div', `passo ${x.state}`, el('i', 'ponto'), el('div', 'corpo', el('div', 'cab', el('span', 'verbo', { running: 'Ligando', done: 'Ligou', failed: 'Não ligou', denied: 'Parou de esperar' }[x.state]), el('span', '', x.name), x.text ? el('span', 'soma', x.text) : null)));
  if (x.kind === 'resumo') { const t = { running: 'Resumindo a conversa para caber', failed: 'Não deu para resumir. Os passos mais antigos saíram da memória do modelo' }[x.state === 'denied' ? 'failed' : x.state]; return el('div', `passo ${x.state}`, el('i', 'ponto'), el('div', 'corpo', t ? el('div', 'cab', el('span', '', t)) : fold('Conversa resumida para caber', el('div', 'ideia', x.text), was?.querySelector('details')?.open ?? false))); }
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
  const old = $('inicio'); if (items.size || st.longe) { old?.remove(); return; }
  const w = el('div', '', el('div', 'marca')); w.id = 'inicio'; w.append(el('h1', '', st.folder ? 'O que vamos fazer?' : 'Como posso ajudar?'), el('p', 'nota', st.folder ? `Trabalho na pasta ${st.folder}. Leio, edito e rodo comandos com a sua autorização.` : 'Abra uma pasta para eu trabalhar no seu projeto. Sem pasta, só converso.'));
  if (!st.on) {
    const m = st.mac, best = m && m.modelos.find(x => x.id === st.melhor);
    if (m?.estado === 'ligando') w.append(el('p', '', m.texto || 'Ligando o modelo'));
    else if (!m) w.append(el('p', '', 'O MonitorMac está fechado. É ele que roda o modelo.'), button('forte', 'Abrir o MonitorMac', () => say('monitor')));
    else if (!best) w.append(el('p', '', 'Baixe um modelo no MonitorMac, em IA Config.'), button('forte', 'Abrir o MonitorMac', () => say('monitor')));
    else { if (m.estado === 'falhou') w.append(el('p', 'erro', m.texto)); if (st.start !== 'nao') w.append(el('p', '', `Envie a primeira mensagem e eu ligo o ${best.nome}.`)); w.append(button(st.start === 'nao' ? 'forte' : 'segundo', st.start === 'nao' ? `Ligar ${best.nome}` : 'Ligar agora', () => turnOn(best.id)), button('leve', 'Escolher outro modelo', () => sheet('modelo'))); }
  }
  else if (!st.folder) w.append(button('forte', 'Abrir uma pasta', () => say('pasta')));
  else { if (!st.trusted) w.append(el('p', 'erro', 'Você ainda não marcou esta pasta como confiável, então eu só leio.'), button('', 'Rever a confiança', () => say('confiar'))); for (const t of ['Explique como este projeto funciona', 'Procure erros e sugira correções', 'Rode os testes e corrija o que falhar']) w.append(button('ideia-inicial', t, () => { box.value = t; grow(); box.focus(); })); if (st.context && st.context < 16000) w.append(el('p', 'nota', 'A conversa máxima está curta para programar. Em IA Config, escolha média ou longa.')); }
  old ? old.replaceWith(w) : list.append(w);
}
const MODE = { perguntar: ['Perguntar', 'Mostra cada mudança e espera o seu sim'], editar: ['Editar sozinho', 'Edita os arquivos sem perguntar. Comandos continuam perguntando'], full: ['Full', 'Edita arquivos e roda comandos sem perguntar'], plano: ['Só planejar', 'Lê o projeto e propõe um plano, sem mudar nada'] };
/** Etiqueta do motor: oMLX, llama.cpp ou Meta. */
const engine = n => { const e = el('span', `bits motor ${{ oMLX: 'mlx', Meta: 'meta' }[n] || 'cpp'}`, n); e.title = `Motor: ${n}`; return e; };
const onEngine = n => n === 'Meta' ? 'no motor da Meta' : `no ${n}`;
const level = () => (st.efforts || []).find(e => e.id === st.effort);
/** Onde a conversa mora, quando não é aqui. */
function place() {
  const f = st.longe, p = $('longe'); p.hidden = !f; if (!f) return; const onde = f.onde || 'outro aparelho';
  const t = f.sumiu ? 'Esta conversa foi apagada ou saiu dos seus aparelhos.' : !f.pronta ? st.mac === null ? 'Abra o MonitorMac para ver esta conversa.' : 'Buscando a conversa' : f.perto ? 'Conversa do MonitorMac neste Mac. Quem responde é o app, e os comandos rodam nele.' : f.alcance ? `Esta conversa está no ${onde}. O que você escrever é respondido lá.` : `O ${onde} está fora do ar. Se você continuar, a conversa passa para o MonitorMac deste Mac.`;
  p.replaceChildren(el('span', 'nota', t), ...(f.pronta && st.folder && !st.busy ? [button('segundo', 'Trazer para este projeto', () => say('trazer'), 'Daqui em diante quem responde é o agente do editor, que lê e edita os arquivos desta pasta')] : []));
}
function state() {
  const m = st.mac, going = m?.estado === 'ligando', best = m?.modelos?.find(x => x.id === st.melhor), lv = level(), cur = m?.modelos?.find(x => x.id === m.modelo), bits = cur?.tamanho, motor = cur?.motor, label = (b, t) => { b.title = t; b.setAttribute('aria-label', t); };
  const b = $('modelo'); b.className = `item ${st.on ? 'aceso' : going ? 'indo' : ''}`; b.replaceChildren(icon('faisca'), el('span', 'corta', going ? m.texto || 'Ligando' : st.on ? st.model : best?.nome || 'Modelo'), st.on && bits ? el('span', 'bits', bits) : '', st.on && motor ? engine(motor) : '', going || (st.on && !lv) ? '' : el('span', 'soma', st.on ? lv.nome : m?.descansando ? 'em descanso' : 'desligado'), icon('seta'));
  label(b, going ? `Modelo: ${m.texto || 'ligando'}` : st.on ? `Modelo ligado: ${st.model}${bits ? ` ${bits}` : ''}${motor ? `, ${onEngine(motor)}` : ''}${lv ? `, esforço ${lv.nome.toLowerCase()}` : ''}` : 'Modelo desligado. Escolher ou ligar');
  const n = st.on ? st.macs.length : 0, k = $('macs'); k.replaceChildren(icon('macs'), n ? el('span', '', String(n)) : ''); label(k, n ? `Macs: ${n} ${n === 1 ? 'em uso' : 'em uso pelo modelo'}` : 'Macs do cluster');
  const d = $('modo'), now = MODE[st.mode] || MODE.perguntar; d.className = `item modo ${st.mode || ''}`; d.replaceChildren(icon(MODE[st.mode] ? st.mode : 'perguntar'), el('span', '', now[0])); label(d, `Modo: ${now[0]}. ${now[1]} (Shift+Tab troca)`);
  const f = $('arquivo'); f.hidden = !st.file; f.replaceChildren(icon('folha'), el('span', 'corta', st.file ? st.file.split('/').pop() + (st.lines ? `:${st.lines[0] === st.lines[1] ? st.lines[0] : st.lines.join('-')}` : '') : '')); f.classList.toggle('ligado', !!st.useFile); f.setAttribute('aria-pressed', !!st.useFile); f.title = st.file ? `${st.useFile ? 'Vai junto com a pergunta' : 'Não vai junto'}: ${st.file}. Clique para trocar` : '';
  $('cheio').textContent = st.full > 0.01 ? `conversa ${Math.round(st.full * 100)}% cheia` : ''; $('cheio').title = 'Quanto da conversa máxima já está em uso. Não é a memória do Mac. Perto do limite, o modelo resume a parte antiga e continua; uma conversa nova volta a zero.'; if (!st.busy) $('ritmo').textContent = ''; context();
  attached(); $('novidade').hidden = !['nova', 'pronta'].includes(st.update?.estado); if (shown) sheet(shown, true);
  $('fila').hidden = !st.queue.length; $('fila').replaceChildren(...st.queue.map(q => el('div', 'corta', 'Na fila: ' + q))); box.placeholder = st.busy ? 'Escreva o próximo pedido' : st.folder ? 'Peça uma mudança ou pergunte. Use @ para citar um arquivo' : 'Pergunte alguma coisa';
  if (st.longe) { box.placeholder = st.busy ? 'Espere a resposta terminar' : 'Continue a conversa'; $('arquivo').hidden = true; } $('modo').hidden = !!st.longe; place(); ask();
  list.classList.toggle('ocupado', !!st.busy); go(); welcome();
}
const context = () => { $('contexto').hidden = !st.file && !$('ritmo').textContent && !$('cheio').textContent; };
const full = () => box.value.trim() || (st.files || []).some(f => f.state !== 'erro');
function go() { const has = full(), stop = st.busy && (!has || !!st.longe), b = $('enviar'); b.className = stop ? 'parar' : has ? 'pronto' : ''; b.setAttribute('aria-label', stop ? 'Parar' : 'Enviar'); b.title = stop ? 'Parar (Esc)' : 'Enviar'; b.disabled = !stop && !has; }
const grow = () => { box.style.height = 'auto'; box.style.height = Math.min(box.scrollHeight, 220) + 'px'; go(); };

window.addEventListener('message', ({ data: m }) => {
  if (m.type === 'conversa') { const top = m.manter && !near() ? list.scrollTop : null; items = new Map(); waiting = null; list.replaceChildren(); $('titulo').textContent = m.title || 'Conversa nova'; for (const x of m.items) put(x, true); ask(); welcome(); top === null ? down() : list.scrollTop = top; vs.setState({ id: m.id }); }
  if (m.type === 'titulo') $('titulo').textContent = m.title;
  if (m.type === 'item') { put(m.item); welcome(); } if (m.type === 'delta') delta(m.id, m.text); if (m.type === 'pace') { $('ritmo').textContent = m.text.split(',').slice(0, 2).join(','); context(); }
  if (m.type === 'devolver' && !box.value.trim()) { box.value = m.text; grow(); }
  if (m.type === 'estado') { st = m; state(); }
  if (m.type === 'achados' && menu && m.q === menu.q) { menu.list = m.list; menu.at = 0; drawMenu(); }
});

// MARK: @arquivo
function look() { const m = box.value.slice(0, box.selectionStart).match(/(?:^|\s)@([^\s@"]*)$/); if (!m || !st.folder || st.longe) { menu = null; return drawMenu(); } if (menu?.q === m[1]) return; menu = { q: m[1], list: menu?.list || [], at: 0 }; say('buscar', { q: m[1] }); }
function drawMenu() { const a = $('achados'); a.hidden = !menu?.list.length; if (a.hidden) return; a.replaceChildren(...menu.list.map((f, i) => { const b = button(i === menu.at ? 'agora' : '', '', () => pick(f)), k = f.lastIndexOf('/'); b.append(el('span', '', f.slice(k + 1)), el('span', 'soma', k > 0 ? f.slice(0, k) : '')); b.setAttribute('role', 'option'); b.setAttribute('aria-selected', i === menu.at); return b; })); a.children[menu.at]?.scrollIntoView({ block: 'nearest' }); }
function pick(f) { const at = box.selectionStart, a = box.value.slice(0, at).replace(/@[^\s@"]*$/, (/\s/.test(f) ? `@"${f}"` : '@' + f) + ' '); box.value = a + box.value.slice(at); box.selectionStart = box.selectionEnd = a.length; menu = null; drawMenu(); box.focus(); grow(); }

// MARK: Folhas. Cada botão da caixa abre a sua, acima dele.
let shown = null, size = 0, watching = false, sliding = false;
const gb = b => (b / 1e9).toLocaleString('pt-BR', { minimumFractionDigits: 1, maximumFractionDigits: 1 }) + '\u00a0GB', keyed = (b, k) => { b.dataset.k = k; return b; };
const turnOn = i => say('ligar', { id: i, contexto: size || undefined }), closed = () => [el('p', 'nota', 'O MonitorMac está fechado. Ele guarda e roda os modelos.'), el('div', 'botoes', button('forte', 'Abrir o MonitorMac', () => say('monitor')))];
const head = (t, more) => el('div', 'secao', el('span', '', t), more ? el('span', 'soma', more) : null);
/** Opção com título, explicação e o sinal de escolhida. */
function option(k, ic, name, about, on, act, more) { const b = keyed(button(on ? 'opcao agora' : 'opcao', '', act), k); b.setAttribute('role', 'menuitemradio'); b.setAttribute('aria-checked', !!on); b.append(ic ? icon(ic) : '', el('span', 'dupla', el('span', 'nome', el('span', 'corta', name), ...[].concat(more || [])), about ? el('span', 'soma', about) : ''), on ? icon('certo', 'certo') : ''); return b; }
function toggle(k, name, on, act, about) { const b = keyed(button('chave', '', act), k); b.setAttribute('role', 'switch'); b.setAttribute('aria-checked', !!on); b.append(el('span', 'dupla', el('span', '', name), about ? el('span', 'soma', about) : ''), el('i')); return b; }
/** Controle segmentado, uma escolha entre poucas. */
function segments(k, all, now, act, label) { const g = el('div', 'segmentos', ...all.map(([v, n]) => { const b = keyed(button(v === now ? 'agora' : '', n, () => act(v)), k + v); b.setAttribute('role', 'radio'); b.setAttribute('aria-checked', v === now); return b; })); g.setAttribute('role', 'radiogroup'); g.setAttribute('aria-label', label); return g; }

const TOP = 5;
function modelSheet() {
  const m = st.mac; if (!m) return closed();
  const on = m.estado === 'ligado', going = m.estado === 'ligando', now = size || m.contexto, names = l => l.map(x => x.nome.replace(/ (de|do|da) .*$| \(\d+\)$/i, '')).join(' + '), sum = l => l.reduce((a, x) => a + x.bytes, 0);
  const row = x => { const mine = x.id === m.modelo && (on || going), l = mine && m.macs?.length ? m.macs : x.macs || [], no = x.onde === 'nao' && !mine;
    const b = option(x.id, 'faisca', x.nome, x.origem && !mine ? `Em ${x.origem}, ${gb(x.bytes)}. Copia para este Mac ao ligar` : m.descansando === x.id ? 'Em descanso: memória livre, volta ao escrever' : no ? `Precisa de mais memória, ${gb(x.bytes)}` : mine && going ? m.texto || 'Ligando' : l.length ? `${names(l)}, ${gb(sum(l))}` : x.onde === 'cluster' ? 'Usa o cluster' : 'Cabe neste Mac', mine && on, () => { if (!mine) turnOn(x.id); }, [x.tamanho && el('span', 'bits', x.tamanho), x.motor && engine(x.motor)].filter(Boolean)); b.title = x.inteiro + (x.motor ? `\nMotor: ${x.motor}` : '') + (x.tamanho ? `\nQuantização ${x.tamanho}: quanto menor o número, menor e mais rápido o modelo, e um pouco menos preciso` : ''); if (x.lancado) b.querySelector('.dupla').append(el('span', 'soma', x.lancado)); b.disabled = no; if (mine) b.classList.add(on ? 'aceso' : 'indo'); return b; };
  // O MonitorMac já manda os mais usados primeiro. O ligado sobe para o topo.
  const all = [...m.modelos.filter(x => x.id === m.modelo), ...m.modelos.filter(x => x.id !== m.modelo)], rows = all.slice(0, TOP).map(row), rest = all.slice(TOP);
  const more = rest.length ? [head('Outros modelos', String(rest.length)), el('div', 'resto', ...rest.map(row))] : []; if (more[1]) { more[1].tabIndex = -1; more[1].setAttribute('role', 'group'); more[1].setAttribute('aria-label', 'Outros modelos'); }
  const lv = level(), e = st.efforts || []; let effort = null;
  if (lv) { const r = keyed(el('input'), 'esforco'), name = el('span', 'valor', lv.nome), about = el('div', 'soma', lv.sobre), fill = () => r.style.setProperty('--p', e.length > 1 ? r.value / (e.length - 1) : 1), show = () => { const x = e[+r.value]; name.textContent = x.nome; about.textContent = x.sobre; r.setAttribute('aria-valuetext', x.nome); fill(); };
    r.type = 'range'; r.min = 0; r.max = e.length - 1; r.step = 1; r.value = e.indexOf(lv); r.disabled = e.length < 2; r.setAttribute('aria-label', 'Esforço'); r.setAttribute('aria-valuetext', lv.nome); fill(); r.onpointerdown = () => { sliding = true; }; r.onpointerup = r.onpointercancel = () => { sliding = false; }; r.oninput = show; r.onchange = () => { sliding = false; say('esforco', { id: e[+r.value].id }); };
    effort = el('div', 'grupo', el('div', 'par', el('span', '', 'Esforço'), name), el('div', 'trilho', r, el('div', 'marcas', ...e.map(() => el('i')))), about); }
  const best = m.modelo || st.melhor;
  return [head(rest.length ? 'Mais usados' : 'Modelo', on ? `ligado${all[0]?.motor ? ` ${onEngine(all[0].motor)}` : ''}` : going ? 'ligando' : m.descansando ? 'em descanso' : 'desligado'), m.estado === 'falhou' ? el('p', 'erro', m.texto) : null, rows.length ? null : el('p', 'nota', 'Nenhum modelo neste Mac. Baixe um no MonitorMac, em IA Config.'), ...rows, ...more, effort,
    el('div', 'grupo', el('div', 'par', el('span', '', 'Conversa máxima')), segments('c', m.contextos.map(c => [c.valor, c.nome]), now, v => { size = v; sheet('modelo', true); }, 'Conversa máxima'), on && now !== m.contexto ? el('div', 'botoes', keyed(button('forte', 'Religar com essa conversa', () => turnOn(m.modelo)), 'religar')) : null),
    rows.length ? el('div', 'grupo', toggle('ligado', going ? 'Ligando o modelo' : 'Modelo ligado', on || going, () => on || going ? say('desligar') : best && turnOn(best), on ? 'Desligue para liberar a memória dos Macs' : going ? 'Desligue para cancelar' : '')) : null];
}

let remake = false; // a escolha mudou e o modelo ligado ainda usa a antiga
const STATE = { 'no ar': 'acesa', procurando: 'indo' };
function macSheet() {
  const m = st.mac; if (!m) return closed(); const c = st.cluster;
  if (c === 'antigo') return [head('Macs'), el('p', 'nota', 'Atualize o MonitorMac para ver os Macs aqui.')]; if (!c) return [head('Macs'), el('p', 'nota', 'Procurando os Macs')];
  const can = st.todos !== undefined && c.length > 1, all = !!st.todos, chosen = c.filter(x => !x.este && x.usar !== false).map(x => x.id), on = m.estado === 'ligado', set = (todos, usar) => { remake = on; say('macs', { todos, ...(usar ? { usar } : {}) }); };
  const live = c.filter(x => x.estado === 'no ar' && x.usar !== false), sum = live.reduce((a, x) => a + (x.maximo || 0), 0);
  const rows = c.map(x => { const top = x.maximo || 0, use = x.modelo || 0, bar = el('div', 'medida', el('i')); bar.firstChild.style.width = top ? Math.min(100, use / top * 100) + '%' : '0';
    return el('div', x.estado === 'no ar' ? 'mac' : 'mac fraco', icon(/mini|studio/i.test(x.nome) ? 'mini' : 'note'), el('span', 'dupla', el('span', 'nome', el('span', 'corta', x.nome), el('i', 'luz ' + (STATE[x.estado] || '')), el('span', 'vao'), el('span', 'soma', x.este ? 'este Mac' : x.estado === 'no ar' ? x.ligacao || '' : x.estado)), el('span', 'soma', [x.chip, x.temp && `${Math.round(x.temp)} °C`, x.livre !== undefined && `${gb(x.livre)} livres`].filter(Boolean).join(', ')), use ? bar : '', el('span', 'soma', use ? `${gb(use)} do modelo, de ${gb(top)} possíveis` : top ? `pode dar até ${gb(top)} à IA` : ''), x.usar === false && !(can && all) ? el('span', 'soma', 'fora do cluster de IA') : '', can && all && !x.este ? toggle('u' + x.id, 'Usar este Mac', x.usar !== false, () => set(true, x.usar !== false ? chosen.filter(i => i !== x.id) : [...chosen, x.id])) : '')); });
  return [head('Macs', `${live.length} de ${c.length} no ar, até ${gb(sum)}`),
    can ? el('div', 'grupo', segments('q', [['auto', 'Automático'], ['todos', 'Escolher']], all ? 'todos' : 'auto', v => set(v === 'todos'), 'Quais Macs usar'), el('div', 'soma', all ? `O modelo usa ${chosen.length ? `os ${chosen.length + 1} Macs marcados` : 'só este Mac'}. Mais Macs somam memória, mas a resposta fica mais lenta.` : 'Usa o mínimo de Macs que o modelo precisa. É o mais rápido.'),
      on && remake ? el('div', 'botoes', keyed(button('forte', all ? `Religar com ${chosen.length + 1} ${chosen.length ? 'Macs' : 'Mac'}` : 'Religar no automático', () => { remake = false; say('religar', { id: m.modelo }); }), 'refazer')) : null) : null, ...rows, c.some(x => x.estado === 'sem resposta') ? el('p', 'nota', 'Um Mac dormindo acorda sozinho quando o modelo precisa dele.') : null, el('div', 'grupo', keyed(button('atalho', 'Mudar no MonitorMac', () => say('mostrar'), 'Abre o MonitorMac, onde fica IA Config'), 'mostrar'))];
}

const ago = t => { const m = Math.round((Date.now() - t) / 60000); return m < 1 ? 'agora' : m < 60 ? `há ${m} min` : m < 1440 ? `há ${Math.round(m / 60)} h` : `em ${new Date(t).toLocaleDateString('pt-BR')}`; };
function setSheet() {
  const u = st.update || {}, says = { '': 'Ainda não procurei versão nova.', dia: `Em dia. Conferi no GitHub ${ago(u.quando)}.`, procurando: 'Procurando no GitHub', baixando: `Baixando a versão ${u.versao}`, nova: `A versão ${u.versao} está no GitHub.`, pronta: `Versão ${u.versao} instalada. Recarregue a janela para usar.`, erro: `Não consegui: ${u.erro}.` }[u.estado || ''];
  const act = u.estado === 'nova' ? button('forte', `Atualizar para ${u.versao}`, () => say('atualizar')) : u.estado === 'pronta' ? button('forte', 'Recarregar a janela', () => say('recarregar')) : button('segundo', 'Procurar agora', () => say('procurar')); act.disabled = u.estado === 'procurando' || u.estado === 'baixando';
  const pick = [['enviar', 'Ao enviar', 'Liga quando você manda a primeira mensagem.'], ['abrir', 'Ao abrir', 'Liga assim que a conversa aparece, se o MonitorMac estiver aberto. Já ocupa a memória.'], ['nao', 'Não', 'Você liga pelo botão do modelo.']];
  return [head('Ajustes', [`Extensão ${u.agora || ''}`, st.mac?.app && `MonitorMac ${st.mac.app}`].filter(Boolean).join(', ')), el('div', 'grupo', el('div', 'par', el('span', '', 'Ligar o modelo sozinho')), segments('l', pick, st.start, v => say('ajuste', { k: 'ligarSozinho', v }), 'Ligar o modelo sozinho'), el('div', 'soma', pick.find(x => x[0] === st.start)?.[2] || '')),
    el('div', 'grupo', toggle('auto', 'Atualizar sozinho pelo GitHub', u.auto, () => say('ajuste', { k: 'atualizarSozinho', v: !u.auto })), el('div', u.estado === 'erro' ? 'erro' : 'soma', says), el('div', 'botoes', keyed(act, 'versao'))), el('div', 'grupo', toggle('aparelhos', 'Mesmas conversas no app e no iPhone', st.aparelhos !== false, () => say('aparelhos'), 'As deste projeto aparecem no MonitorMac e no iPhone, e as de lá aparecem aqui, para continuar de qualquer lugar. Só passam entre os seus aparelhos'))];
}

const modeSheet = () => [head('Modo', 'Shift+Tab troca'), ...Object.entries(MODE).map(([k, [n, about]]) => { const b = option('m' + k, k, n, about, k === (st.mode || 'perguntar'), () => { say('modo', { mode: k }); sheet(null); box.focus(); }); b.classList.add(k); return b; })];
const plain = (k, ic, n, about, act) => { const b = option(k, ic, n, about, false, act); b.setAttribute('role', 'menuitem'); b.removeAttribute('aria-checked'); return b; };
const moreSheet = () => [plain('enviar', 'clipe', 'Enviar arquivos', 'PDF, Word, Excel, imagem ou texto. Também dá para colar, ou arrastar segurando Shift', () => { sheet(null); say('anexar'); }), st.folder && !st.longe ? plain('citar', 'arroba', 'Citar um arquivo do projeto', 'O mesmo que digitar @', () => { sheet(null); cite(); }) : null, st.file ? el('div', 'grupo', toggle('aberto', 'Mandar o arquivo aberto', st.useFile, () => say('usarArquivo'), st.file)) : null, el('div', 'grupo', toggle('internet', 'Buscar na internet', st.internet !== false, () => say('internet'), 'O modelo procura e lê páginas quando precisa. Só a busca sai dos seus Macs, pelo DuckDuckGo'), st.longe ? null : toggle('chats', 'Ler os outros chats', st.chats !== false, () => say('chats'), 'O modelo consulta as conversas do Claude Code, do Antigravity e do IA Chat neste Mac'))];

const SHEETS = { modelo: ['Modelo e esforço', modelSheet], macs: ['Macs do cluster', macSheet], ajustes: ['Ajustes', setSheet], modo: ['Modo', modeSheet], mais: ['Juntar arquivos', moreSheet] };
/** Abre, fecha (null) ou redesenha (`again`) a folha. */
function sheet(k, again) {
  if (again && sliding) return; const p = $('folha'), kept = p.scrollTop, had = document.activeElement?.dataset?.k, watch = k === 'macs'; shown = k; p.hidden = !k;
  for (const b of document.querySelectorAll('[data-folha]')) b.setAttribute('aria-expanded', b.dataset.folha === k); if (watch !== watching) { watching = watch; say('cluster', { on: watch }); } if (!k) return;
  menu = null; drawMenu(); p.setAttribute('aria-label', SHEETS[k][0]); p.className = again ? 'folha parada' : 'folha'; const low = p.querySelector('.resto')?.scrollTop || 0; p.replaceChildren(...SHEETS[k][1]().filter(Boolean)); if (again && low) { const r = p.querySelector('.resto'); if (r) r.scrollTop = low; }
  const c = p.parentElement.getBoundingClientRect(), b = $(k).getBoundingClientRect(); p.style.maxHeight = Math.max(160, c.top - 16) + 'px'; p.style.left = Math.max(0, Math.min(b.left - c.left, c.width - p.offsetWidth)) + 'px'; p.scrollTop = again ? kept : 0;
  if (had) [...p.querySelectorAll('[data-k]')].find(x => x.dataset.k === had)?.focus(); if (!again) (p.querySelector('.agora[data-k]') || p.querySelector('[data-k]:not(:disabled)'))?.focus({ preventScroll: true });
}
for (const b of document.querySelectorAll('[data-folha]')) b.onclick = () => { const k = b.dataset.folha; if (shown === k) return sheet(null); sheet(k); if (k === 'modelo' || k === 'macs') say('olhar'); };
$('folha').onkeydown = e => { if (e.target.type === 'range' || (e.key !== 'ArrowDown' && e.key !== 'ArrowUp')) return; const l = [...$('folha').querySelectorAll('[data-k]:not(:disabled)')], i = l.indexOf(document.activeElement); e.preventDefault(); l[(i + (e.key === 'ArrowDown' ? 1 : -1) + l.length) % l.length]?.focus(); };
window.addEventListener('resize', () => { if (shown) sheet(shown, true); });

// MARK: Arquivos enviados
function attached() { const a = $('anexos'), l = st.files || []; a.hidden = !l.length; a.replaceChildren(...l.map(f => { if (f.mini) return photo(f, f.state === 'erro', button('mudo', '×', () => say('tirar', { id: f.id }), 'Tirar ' + f.name)); const e = el('span', `anexo ${f.state === 'erro' ? 'ruim' : f.state}`, el('span', 'corta', f.name), el('span', 'soma', f.info), button('mudo', '×', () => say('tirar', { id: f.id }), 'Tirar ' + f.name)); e.title = `${f.name}: ${f.info}`; return e; })); }
function give(list) { for (const f of [...list].slice(0, 12)) { if (f.size > 40e6) { say('soltar', { nome: f.name, grande: true }); continue; } const r = new FileReader(); r.onload = () => say('soltar', { nome: f.name || 'imagem.png', b64: String(r.result).split(',')[1] || '' }); r.readAsDataURL(f); } }
box.addEventListener('paste', e => { const l = [...(e.clipboardData?.files || [])]; if (l.length) { e.preventDefault(); give(l); } });
for (const t of ['dragenter', 'dragover']) window.addEventListener(t, e => { e.preventDefault(); $('form').classList.add('solta'); });
window.addEventListener('dragleave', e => { if (!e.relatedTarget) $('form').classList.remove('solta'); });
window.addEventListener('drop', e => { e.preventDefault(); $('form').classList.remove('solta'); const d = e.dataTransfer; if (d.files.length) return give(d.files); const l = (d.getData('application/vnd.code.uri-list') || d.getData('text/uri-list')).split(/\r?\n/).filter(u => u && u[0] !== '#'); if (l.length) say('soltarCaminhos', { uris: l }); });

window.addEventListener('click', e => { if (!e.target.isConnected) return; if (shown && !e.target.closest('#folha, [data-folha], #inicio')) sheet(null); });

function send(click) { const t = box.value; if (st.busy && (!full() || (st.longe && click))) return say('parar'); if (!full() || (st.busy && st.longe)) return; if (!st.on && st.start === 'nao' && !st.longe) { sheet('modelo'); return; } box.value = ''; grow(); say('enviar', { text: t }); down(); }
$('form').onsubmit = e => { e.preventDefault(); send(true); };
let stirred = 0;
box.oninput = () => { grow(); look(); if (st.mac?.descansando && box.value.trim() && Date.now() - stirred > 5000) { stirred = Date.now(); say('acordar'); } }; // em descanso, o modelo já vai voltando enquanto a pessoa escreve
box.onclick = look;
const turn = () => { if (st.longe) return; const k = Object.keys(MODE).filter(x => x !== 'full'); say('modo', { mode: k[(k.indexOf(st.mode) + 1) % k.length] }); };
box.onkeydown = e => {
  if (e.isComposing) return;
  if (menu?.list.length) { if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); menu.at = (menu.at + (e.key === 'ArrowDown' ? 1 : -1) + menu.list.length) % menu.list.length; return drawMenu(); } if (e.key === 'Enter' || (e.key === 'Tab' && !e.shiftKey)) { e.preventDefault(); return pick(menu.list[menu.at]); } if (e.key === 'Escape') { e.stopPropagation(); menu = null; return drawMenu(); } }
  if (e.key === 'Tab' && e.shiftKey) { e.preventDefault(); return turn(); }
  if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); if (full()) send(); }
};
window.addEventListener('keydown', e => { if (e.key !== 'Escape') return; if (shown) { const k = shown; sheet(null); $(k).focus(); } else if (st.busy) say('parar'); });
const cite = () => { const s = box.selectionStart, a = box.value.slice(0, s); box.value = a + (a && !/\s$/.test(a) ? ' @' : '@') + box.value.slice(s); box.focus(); box.selectionStart = box.selectionEnd = a.length + (a && !/\s$/.test(a) ? 2 : 1); grow(); look(); };
$('arquivo').onclick = () => say('usarArquivo'); $('nova').onclick = () => say('nova');
$('historia').onclick = () => { sheet(null); say('lista'); };
say('pronto');
