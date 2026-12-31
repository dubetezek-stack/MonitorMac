const vs = acquireVsCodeApi(), $ = id => document.getElementById(id), list = $('lista'); let last = null, busy = false;
const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text) e.textContent = text; return e; };
function inline(p, s) { // só negrito e código; o resto entra como texto puro
  for (const t of s.split(/(`[^`\n]+`|\*\*[^*\n]+\*\*)/)) p.append(t.startsWith('`') && t.length > 2 ? el('code', '', t.slice(1, -1)) : t.startsWith('**') && t.length > 4 ? el('strong', '', t.slice(2, -2)) : t);
}
function draw(m) {
  m.body.replaceChildren();
  m.text.split(/```/).forEach((b, i) => {
    if (i % 2) {
      const code = b.replace(/^[^\n]*\n?/, '').replace(/\n$/, ''), box = el('div', 'codigo'), bar = el('div', 'acoes');
      for (const [t, type] of [['Copiar', 'copiar'], ['Inserir no arquivo', 'inserir']]) { const k = el('button', 'leve', t); k.onclick = () => vs.postMessage({ type, text: code }); bar.append(k); }
      box.append(bar, el('pre', '', code)); m.body.append(box);
    } else for (const par of b.split(/\n{2,}/)) if (par.trim()) { const p = el('p'); inline(p, par.replace(/^#+ (.*)$/gm, '**$1**').replace(/^[*-] /gm, '• ').trim()); m.body.append(p); }
  });
}
function add(role, text) {
  const box = el('section', role); box.append(el('h2', '', role === 'user' ? 'Você' : 'MacClusterIA')); const m = { text, mind: null, body: el('div'), box }; box.append(m.body); list.append(box); draw(m); last = m; down(); return m;
}
const down = () => { list.scrollTop = list.scrollHeight; };
const near = () => list.scrollHeight - list.scrollTop - list.clientHeight < 90;
function work(on) { busy = on; $('enviar').textContent = on ? 'Parar' : 'Enviar'; }
let frame = 0; const soon = () => { if (!frame) frame = requestAnimationFrame(() => { frame = 0; const n = near(); draw(last); if (n) down(); }); };

window.addEventListener('message', ({ data: m }) => {
  if (m.type === 'tudo') { list.replaceChildren(); last = null; work(false); m.messages.forEach(x => add(x.role, x.text)); }
  if (m.type === 'nova') { add(m.role, m.text); if (m.role === 'assistant') { work(true); last.wait = el('p', 'nota', 'Escrevendo'); last.box.append(last.wait); } }
  if (m.type === 'ideia' && last) { if (!last.mind) { const d = el('details'); d.append(el('summary', '', 'Ver o que pensou')); last.mind = el('div', 'ideia'); d.append(last.mind); last.box.insertBefore(d, last.body); } last.mind.append(m.text); }
  if (m.type === 'ritmo' && last && last.wait) last.wait.textContent = 'Escrevendo: ' + m.text;
  if (m.type === 'mais' && last) { last.text += m.text; soon(); }
  if (m.type === 'fim') { work(false); if (last) { if (last.wait) last.wait.remove(); draw(last); if (m.note) last.box.append(el('p', m.bad ? 'erro' : 'nota', m.note)); down(); } }
  if (m.type === 'estado') {
    const h = $('estado'); h.replaceChildren(el('span', m.on ? 'ligado' : 'desligado', m.on ? `${m.model} em ${m.macs.length} ${m.macs.length === 1 ? 'Mac' : 'Macs'}` : 'Modelo desligado. Ligue no MonitorMac, aba IA Chat.'));
    if (!m.on) { const b = el('button', 'leve', 'Abrir o MonitorMac'); b.onclick = () => vs.postMessage({ type: 'abrir' }); h.append(b); }
    $('nome').textContent = m.file ? (m.selection ? `Usar a seleção de ${m.file}` : `Usar o arquivo ${m.file}`) : 'Nenhum arquivo aberto'; $('arquivo').disabled = !m.file;
  }
});
function send() {
  if (busy) return vs.postMessage({ type: 'parar' });
  const t = $('texto').value; if (!t.trim()) return; $('texto').value = '';
  vs.postMessage({ type: 'enviar', text: t, file: $('arquivo').checked && !$('arquivo').disabled, think: $('pensar').checked });
}
$('form').addEventListener('submit', e => { e.preventDefault(); send(); });
$('texto').addEventListener('keydown', e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); if (!busy) send(); } });
vs.postMessage({ type: 'pronto' });
