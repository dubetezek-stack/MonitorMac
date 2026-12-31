const vs = acquireVsCodeApi(), $ = i => document.getElementById(i), say = (type, more) => vs.postMessage({ type, ...more });
const el = (tag, cls, ...kids) => { const e = document.createElement(tag); if (cls) e.className = cls; e.append(...kids.filter(k => k !== null && k !== undefined)); return e; };
const icon = n => { const N = 'http://www.w3.org/2000/svg', s = document.createElementNS(N, 'svg'), u = document.createElementNS(N, 'use'); s.setAttribute('class', 'ic'); s.setAttribute('aria-hidden', 'true'); u.setAttribute('href', '#i-' + n); s.append(u); return s; };
const button = (cls, act, label, ...kids) => { const b = el('button', cls, ...kids); b.type = 'button'; b.onclick = act; if (label) { b.title = label; b.setAttribute('aria-label', label); } return b; };
const STATE = { trabalhando: 'trabalhando', espera: 'esperando você' };
let now = { aba: 'aqui', todos: false, ...vs.getState() }, mine = null, others = null;

/** "agora", "5 min", "3 h", "2 d", depois a data. */
const ago = t => { const m = (Date.now() - t) / 60000; return m < 1 ? 'agora' : m < 60 ? `${m | 0} min` : m < 1440 ? `${m / 60 | 0} h` : m < 10080 ? `${m / 1440 | 0} d` : new Date(t).toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit', ...(m > 400000 ? { year: '2-digit' } : {}) }); };
const plain = t => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();

function row(c) {
  const title = c.title || 'Sem título', open = button('abrir', () => say('ir', { id: c.id }), '', el('i', 'sinal-vivo ' + (c.estado || (c.aberta ? 'aberta' : ''))), el('span', 'corta', title), el('span', 'soma', STATE[c.estado] || ago(c.date))); open.title = STATE[c.estado] ? `${title} (${STATE[c.estado]})` : title; if (c.estado) open.classList.add('viva'); open.dataset.k = c.id; if (c.agora) open.setAttribute('aria-current', 'true');
  return el('div', c.agora ? 'linha-conversa agora' : 'linha-conversa', open, el('span', 'acoes', button('redondo', () => say('nome', { id: c.id }), 'Mudar o nome de ' + title, icon('nome')), button('redondo', () => say('apagar', { id: c.id }), 'Apagar ' + title, icon('lixo'))));
}
function other(c) { const b = button('outra', () => say('juntar', { id: c.id }), 'Juntar à pergunta: ' + c.title, el('span', 'corta', c.title), el('span', 'soma', [c.onde, c.projeto, c.viva ? 'em uso agora' : ago(c.date)].filter(Boolean).join(', '))); b.dataset.k = c.id; return b; }

function draw() {
  const here = now.aba === 'aqui', data = here ? mine : others, q = plain($('achar').value).split(/\s+/).filter(Boolean), held = document.activeElement?.dataset?.k, top = $('linhas').scrollTop;
  for (const k of ['aqui', 'outros']) { $(k).className = now.aba === k ? 'agora' : ''; $(k).setAttribute('aria-selected', now.aba === k); }
  $('filtro').hidden = here; if (!here) $('filtro').replaceChildren(el('div', 'segmentos', ...[[false, 'Este projeto'], [true, 'Todos']].map(([v, n]) => { const b = button(now.todos === v ? 'agora' : '', () => { now.todos = v; others = null; keep(); draw(); ask(); }, '', n); b.setAttribute('aria-pressed', now.todos === v); return b; })), el('p', 'nota', 'Clique para juntar a conversa à sua pergunta.'));
  if (!data) return $('linhas').replaceChildren(el('p', 'nota vazio', 'Procurando as conversas'));
  const fit = data.filter(c => { const t = plain([c.title, c.onde, c.projeto].filter(Boolean).join(' ')); return q.every(w => t.includes(w)); });
  $('linhas').replaceChildren(...(fit.length ? fit.map(here ? row : other) : [el('p', 'nota vazio', q.length ? 'Nada com esse título.' : here ? 'As conversas deste projeto aparecem aqui.' : 'Nenhuma conversa de outro app neste projeto.')]));
  $('linhas').scrollTop = top; if (held) [...document.querySelectorAll('[data-k]')].find(x => x.dataset.k === held)?.focus();
}
const keep = () => vs.setState(now), ask = () => { if (now.aba === 'outros') say('outros', { todos: now.todos }); };
for (const k of ['aqui', 'outros']) $(k).onclick = () => { now.aba = k; keep(); draw(); ask(); };
$('nova').onclick = () => say('nova'); $('achar').oninput = draw;
$('lupa').onclick = () => { const a = $('achar'); a.hidden = !a.hidden; $('lupa').setAttribute('aria-expanded', !a.hidden); if (a.hidden) { a.value = ''; draw(); } else a.focus(); };
$('achar').onkeydown = e => { if (e.key === 'Escape') { $('lupa').click(); $('lupa').focus(); } };
$('linhas').onkeydown = e => { if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return; const l = [...document.querySelectorAll('[data-k]')], i = l.indexOf(document.activeElement); if (i < 0) return; e.preventDefault(); l[Math.max(0, Math.min(l.length - 1, i + (e.key === 'ArrowDown' ? 1 : -1)))].focus(); };
window.addEventListener('message', ({ data: m }) => { if (m.type === 'lista') { mine = m.list; if (now.aba === 'aqui') draw(); } if (m.type === 'outros' && m.todos === now.todos) { others = m.list; draw(); } });
setInterval(draw, 60000); draw(); say('pronto'); ask();
