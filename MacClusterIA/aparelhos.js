// As mesmas conversas no editor, no MonitorMac e no iPhone. Esta janela é mais um aparelho: fala só com o MonitorMac deste Mac, e é ele que repassa aos outros.
const crypto = require('crypto'), fs = require('fs'), path = require('path');
const T = require('./tools');
const EPOCH = 978307200000, since = ms => (ms - EPOCH) / 1000, date = s => Math.round(s * 1000 + EPOCH); // o MonitorMac conta os segundos desde 2001
const SHAPE = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/, id = () => crypto.randomUUID(), nap = ms => new Promise(k => setTimeout(k, ms));
/** O app usa UUID. Um id curto daqui vira sempre o mesmo. */
const uuid = s => { s = String(s).toLowerCase(); if (SHAPE.test(s)) return s; const h = crypto.createHash('sha256').update('macclusteria:' + s).digest('hex'); return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20, 32)}`; };

// MARK: Do formato daqui para o do app, e de volta

const KEY = { rodar_comando: 'comando', procurar_arquivos: 'padrao', procurar_texto: 'texto', buscar_na_web: 'busca', abrir_pagina: 'endereco', ler_anexo: 'nome', ver_conversas: 'procurar', ver_monitormac: 'parte' }, NAME = { terminal: 'rodar_comando', estado_dos_macs: 'ver_monitormac' };
const join = (a, b) => a && b ? `${a}\n\n${b}` : a || b;
/** Um passo do agente. `brief`: enquanto ele trabalha, sem os resultados inteiros. */
function step(x, brief) {
  const edit = Array.isArray(x.diff), args = edit ? { caminho: x.path || x.target, mudanca: T.cut(x.diff.map(l => l.k === '~' ? '⋯' : `${l.k === '+' || l.k === '-' ? l.k : ' '} ${l.s}`).join('\n'), brief && x.state !== 'asking' ? 600 : 8000) } : { [KEY[x.name] || 'caminho']: x.path || x.target };
  const out = x.state === 'asking' || x.state === 'running' && !x.output ? undefined : edit ? x.sum : x.output || x.sum || (x.state === 'denied' ? 'Não autorizado.' : '(sem saída)');
  return { id: String(x.id), name: x.name, args: JSON.stringify(args), ...(out === undefined ? {} : { output: T.cut(String(out), brief ? 400 : 1500) }), state: x.state || 'done' };
}
/** Os itens da tela viram perguntas e respostas: cada pergunta tem uma resposta, com os passos dentro. */
function messages(items, brief = false) {
  const out = []; let a = null;
  for (const x of items) {
    if (x.kind === 'user') { const files = (x.files || []).map(f => f.name).join(', ') || x.file; out.push({ id: uuid(x.id), role: 'user', text: x.text, ...(files ? { file: files } : {}) }); a = null; continue; }
    if (!out.length || x.kind === 'ligar') continue;
    if (!a) { a = { id: uuid(x.msg || out.at(-1).id + ':r'), role: 'assistant', text: '' }; out.push(a); }
    if (x.kind === 'text') a.text = join(a.text, x.text.trim()); if (x.kind === 'thought') a.thinking = join(a.thinking, x.text.trim());
    if (x.kind === 'tool') (a.steps = a.steps || []).push(step(x, brief)); if (x.kind === 'end' && x.note) a.note = x.note;
  }
  return out;
}
const args = s => { try { const a = JSON.parse(s.args); return a && typeof a === 'object' ? a : {}; } catch { return {}; } };
/** As mensagens do app viram itens da tela. `live`: o que está acontecendo agora. */
function items(list, live) {
  return list.flatMap((m, k) => {
    const i = uuid(m.id), now = k === list.length - 1 && !!live?.writing; if (m.role === 'user') return [{ id: i, kind: 'user', text: m.text, file: m.file || null }]; const out = [];
    if (m.thinking) out.push({ id: i + 'p', kind: 'thought', text: m.thinking, msg: i });
    for (const s of m.steps || []) {
      const a = args(s), name = NAME[s.name] || s.name, target = String(a.caminho ?? Object.values(a).find(v => typeof v === 'string') ?? ''), edit = typeof a.mudanca === 'string', state = s.state === 'asking' && live?.asking !== s.id ? 'denied' : s.state === 'running' && !now ? 'denied' : s.state;
      const diff = edit ? a.mudanca.split('\n').map(l => l === '⋯' ? { k: '~' } : { k: /^[+-]/.test(l) ? l[0] : ' ', n: '', s: l.slice(2) }) : null, n = k => diff.filter(l => l.k === k).length;
      out.push({ id: s.id, kind: 'tool', name, target, state, msg: i, ...(edit ? { path: a.caminho, diff, sum: `+${n('+')} −${n('-')}`, fresh: name === 'criar_arquivo' } : s.output ? { output: s.output, ...(state === 'failed' && name !== 'rodar_comando' ? { sum: s.output } : {}) } : {}), ...(name === 'rodar_comando' && state === 'asking' && T.wipes(target) ? { warn: 'Este comando pode apagar o disco ou a sua pasta pessoal inteira.' } : {}) });
    }
    if (m.text) out.push({ id: i + 't', kind: 'text', text: m.text, msg: i }); if (!now) out.push({ id: i + 'f', kind: 'end', files: [], note: m.note || '', bad: /^Parou/.test(m.note || ''), msg: i }); return out;
  });
}
/** O que o modelo lê de uma conversa que veio de outro aparelho. */
const wire = list => list.flatMap(m => {
  if (m.role === 'user') return [{ role: 'user', content: m.attached ? `${m.text}\n\nArquivo ${m.file || ''}\n\`\`\`\n${m.attached}\n\`\`\`` : m.text }]; const s = (m.steps || []).filter(s => s.output !== undefined);
  return [...(s.length ? [{ role: 'assistant', content: '', tool_calls: s.map(s => ({ id: s.id, type: 'function', function: { name: NAME[s.name] || s.name, arguments: JSON.stringify(args(s)) } })) }, ...s.map(s => ({ role: 'tool', tool_call_id: s.id, content: s.output }))] : []), ...(m.text ? [{ role: 'assistant', content: m.text }] : [])];
});
/** `a` é mais nova que `b`? Vale a revisão maior; empatou, o nome do aparelho. */
const newer = (a, b) => a.rev !== b.rev ? a.rev > b.rev : a.home > b.home;

class Aparelhos {
  /**
   * own: as conversas desta janela. list() dá [{ id, rev }], load(id), act(pedido) (rejeita para recusar), taken(conversa), dropped(id); changed(id ou null): algo mudou na tela
   */
  constructor({ api, dir, name, own, wait = 30_000 }) {
    Object.assign(this, { api, name, own, wait }); this.file = path.join(dir, 'aparelho.json'); this.window = id(); this.online = false; this.old = false; this.mac = ''; this.near = new Set(); this.far = new Map(); this.live = new Map(); this.waits = new Map(); this.queue = []; this.now = new Map(); this.soon = new Set(); this.seq = 0;
    let s = {}; try { s = JSON.parse(fs.readFileSync(this.file, 'utf8')); } catch {} this.me = /^ext-[0-9a-f-]{36}$/.test(s.id) ? s.id : 'ext-' + id(); this.gone = s.gone || {}; if (this.me !== s.id) this.keep();
  }
  keep() { const old = Date.now() - 90 * 86_400_000; for (const k of Object.keys(this.gone)) if (this.gone[k] < old) delete this.gone[k]; try { fs.writeFileSync(this.file, JSON.stringify({ id: this.me, gone: this.gone }), { mode: 0o600 }); } catch (e) { console.error('MacClusterIA', e.message); } }

  // MARK: Ligação. Um pedido fica esperando novidades; outro leva o que mudou aqui.

  call(body, ms) { return this.api.mac('POST', '/conversas', { id: this.me, janela: this.window, ...body }, ms); }
  async start() {
    if (this.running) return; const turn = this.running = {}; let seen = 0;
    while (this.running === turn) {
      let r = null, rest = 4000; try { r = await this.call({ visto: seen }, this.wait); this.old = false; if (r && !Array.isArray(r.quadros)) r = null; } catch (e) { this.old = /desconhecido/.test(e.message); rest = this.old ? 60_000 : /ocupado/.test(e.message) ? 10_000 : 2000; }
      if (this.running !== turn) break; if (!r) { this.down(); await nap(rest); continue; }
      seen = r.n; if (r.nova || !this.online) { this.online = true; this.mac = r.eu; this.near = new Set(); this.push({ heads: this.own.list().map(c => ({ id: uuid(c.id), rev: c.rev, home: this.me })), gone: this.graves(), near: [] }); this.own.changed(null); }
      for (const f of r.quadros) try { await this.take(f); } catch (e) { console.error('MacClusterIA', e.message); }
    }
  }
  down() { if (!this.online) return; this.online = false; this.queue = []; this.now.clear(); this.live.clear(); this.near.clear(); for (const [k] of this.waits) this.settle(k, 'O MonitorMac saiu do ar'); this.own.changed(null); }
  stop() { if (!this.running) return; this.running = null; this.down(); this.far.clear(); this.call({ tchau: true }, 1500).catch(() => {}); }
  push(f) { if (!this.online) return; f.live ? this.now.set(f.live.conv, f.live) : this.queue.push(f); this.pump(); }
  async pump() {
    if (this.pumping) return; this.pumping = true;
    while (this.online && (this.queue.length || this.now.size)) { let l = this.queue.splice(0, 10); if (!l.length) { l = [...this.now.values()].map(live => ({ live })); this.now.clear(); } if (!await this.give(l)) { this.online = false; this.queue = []; } } // o próximo pedido se apresenta de novo, e o que faltou vai junto
    this.pumping = false;
  }
  async give(l) { try { const r = await this.call({ quadros: l }, 15_000); return !!r && !r.nova; } catch (e) { if (!/não entendi/.test(e.message)) return false; if (l.length === 1) return true; for (const f of l) if (!await this.give([f])) return false; return true; } }
  graves() { return Object.fromEntries(Object.entries(this.gone).map(([k, t]) => [k.toUpperCase(), since(t)])); }

  // MARK: O que chega

  mine(k) { return this.own.list().find(c => uuid(c.id) === k); }
  async take(f) {
    if (f.near) { this.near = new Set(f.near); this.own.changed(null); }
    if (f.gone) for (const k of Object.keys(f.gone).map(k => k.toLowerCase())) if (!this.gone[k]) { this.gone[k] = Date.now(); this.far.delete(k); this.live.delete(k); const c = this.mine(k); if (c) await this.own.dropped(c.id); this.keep(); this.own.changed(k); }
    if (f.heads) {
      const had = this.far, mine = new Map(this.own.list().map(c => [uuid(c.id), c.rev])), want = []; this.far = new Map();
      for (const h of f.heads) { const k = h.id.toLowerCase(), x = { id: k, rev: h.rev, home: h.home, place: h.place || '', title: h.title || '', date: date(h.last ?? 0) }; if (this.gone[k]) continue; if (mine.has(k)) { if (h.home !== this.me && newer(h, { rev: mine.get(k), home: this.me })) want.push(k); continue; } const o = had.get(k); this.far.set(k, o && !newer(x, o) ? o : x); }
      if (want.length) this.push({ want }); this.own.changed(null);
    }
    for (const k of f.want || []) { const c = this.mine(k.toLowerCase()), s = c && this.own.load(c.id); if (s) this.push({ conv: this.conv(s) }); }
    if (f.conv) await this.came(f.conv);
    if (f.live) this.stirred(f.live);
    if (f.act) this.obey(f.act); // sem esperar: o que ele precisa pode vir no próximo quadro
    if (f.ack) this.settle(f.ack.id.toLowerCase(), f.ack.error);
  }
  async obey(a) { let error; try { await this.own.act({ ...a, conv: a.conv.toLowerCase() }); } catch (e) { error = e.message; } this.push({ ack: { id: a.id, ...(error ? { error } : {}) } }); }
  /** A conversa inteira, pedida ao app se só o título chegou. */
  async fetch(k, ms = 6000) { for (const t = Date.now(); Date.now() - t < ms; await nap(60)) { const c = this.far.get(k)?.conv; if (c) return c; if (!this.asked || this.asked !== k) { this.asked = k; this.want(k); } } this.asked = null; throw new Error('A conversa não chegou'); }
  async came(c) {
    const k = c.id.toLowerCase(), x = { id: k, rev: c.rev || 0, home: c.home, place: c.place || '', title: c.name || (c.messages[0]?.text || 'Conversa nova').slice(0, 70).replace(/\s+/g, ' '), date: date(c.changed ?? c.date), conv: c }; if (this.gone[k]) return;
    const m = this.mine(k); if (m ? c.home === this.me || !newer(x, { rev: m.rev, home: this.me }) : this.far.has(k) && newer(this.far.get(k), x)) return;
    this.far.set(k, x); if (m) await this.back(k); this.own.changed(k);
  }
  stirred(x) {
    const k = x.conv.toLowerCase(), f = this.far.get(k); if (!f) return; this.live.set(k, x); const l = f.conv?.messages;
    if (l && x.message) { const j = l.findIndex(m => m.id.toLowerCase() === x.message.id.toLowerCase()); if (j >= 0) l[j] = x.message; else if (x.writing) l.push(x.message); }
    this.own.changed(k); if (this.mine(k)) this.back(k);
  }
  /** Uma conversa deste projeto que continuou em outro aparelho, com esta janela fechada, volta para cá quando ele termina de responder. */
  async back(k) { const l = this.live.get(k), f = this.far.get(k); if (!f?.conv || l?.writing || l?.queued) return; this.far.delete(k); await this.own.taken(f.conv); }

  // MARK: O que sai

  conv(s) { const t = since(s.date || Date.now()); return { id: uuid(s.id), date: since(s.born || s.date || Date.now()), messages: messages(s.items), home: this.me, place: this.name(), rev: s.rev || 1, changed: t, ...(s.title ? { name: s.title } : {}) }; }
  /** A conversa mudou de verdade: pergunta nova, resposta pronta, outro nome. */
  tell(s) { if (this.online && s.items.length) this.push({ conv: this.conv(s) }); }
  /** O andamento da resposta, no máximo quatro vezes por segundo. `get` monta o retrato na hora de mandar. */
  stir(k, get) { if (!this.online || this.soon.has(k)) return; this.soon.add(k); setTimeout(() => { this.soon.delete(k); const x = this.online && get(); if (x) this.push({ live: this.shot(k, x) }); }, 250); }
  shot(k, { items, busy, waking, asking, status, pace }) {
    const m = messages(items.slice(Math.max(0, items.findLastIndex(x => x.kind === 'user'))), true).at(-1), v = String(pace || '').match(/^([\d.,]+) tokens\/s, (\d+)/); this.seq = Math.max(this.seq + 0.001, Date.now() / 1000); const answer = m?.role === 'assistant' ? { ...m, ...(busy && v ? { note: pace } : {}) } : null;
    return { conv: uuid(k), seq: this.seq, writing: !!busy && !waking, queued: !!waking, far: false, ...(answer ? { message: answer } : {}), ...(asking ? { asking } : {}), ...(status ? { status } : {}), ...(v ? { pace: { perSecond: +v[1].replace(',', '.'), tokens: +v[2] } } : {}) };
  }
  forget(k) { k = uuid(k); this.gone[k] = Date.now(); this.keep(); this.far.delete(k); this.live.delete(k); this.push({ gone: { [k.toUpperCase()]: since(Date.now()) } }); }

  // MARK: Conversas dos outros aparelhos

  want(k) { this.push({ want: [k] }); }
  /** As que moram em outro lugar, das mais novas para as mais antigas. */
  list() { return [...this.far.values()].filter(f => f.home !== this.me && !this.mine(f.id)).sort((a, b) => b.date - a.date); }
  reaches(f) { return this.online && (f.home === this.mac || this.near.has(f.home)); }
  /** Dá para autorizar um comando daqui? Nas conversas deste Mac, sim; nas dos outros, só se eles deixarem. */
  allows(f) { return f.home === this.mac || !!this.live.get(f.id)?.far; }
  settle(k, error) { const w = this.waits.get(k); if (!w) return; this.waits.delete(k); clearTimeout(w.timer); error ? w.no(new Error(error)) : w.ok(); }
  /** Manda um pedido ao aparelho da conversa e espera ele aceitar. */
  ask(k, act) {
    if (!this.online) return Promise.reject(new Error('O MonitorMac está fechado')); const i = id();
    return new Promise((ok, no) => { this.waits.set(i, { ok, no, timer: setTimeout(() => this.settle(i, 'O aparelho dessa conversa não respondeu'), 14_000) }); this.push({ act: { id: i, conv: k, hop: 0, ...act } }); });
  }
}
module.exports = { Aparelhos, messages, items, wire, uuid, SHAPE, newer };
