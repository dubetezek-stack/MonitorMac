// Fala com o modelo ligado no MonitorMac. Só aceita endereço deste próprio Mac.
const fs = require('fs'), http = require('http'), os = require('os'), path = require('path');
const FILE = process.env.MACCLUSTERIA_API || path.join(os.homedir(), 'Library/Application Support/MonitorMac/IA/api.json');
const OFF = 'O modelo está desligado. Clique no nome do modelo, embaixo da conversa, para ligar.';
const CONTROL = process.env.MACCLUSTERIA_CONTROLE || path.join(path.dirname(FILE), 'controle.json');

function info() {
  try {
    const i = JSON.parse(fs.readFileSync(FILE, 'utf8')), u = new URL(i.url);
    return u.protocol === 'http:' && u.hostname === '127.0.0.1' && i.key ? i : null;
  } catch { return null; }
}

/** "Qwen4-35B-A3B-UD-Q4_K_M" vira "Qwen4 35B A3B" */
const short = n => String(n || '').replace(/[-_.](UD|I?Q\d|BF16|F16|it|Instruct).*$/i, '').replace(/-/g, ' ');

// MARK: Esforço. Só aparecem os níveis que o próprio modelo entende.
const EFFORT = { off: ['Direto', 'Responde sem pensar. O mais rápido.'], minimal: ['Mínimo', 'Pensa o mínimo.'], low: ['Baixo', 'Pensa pouco. Bom para mudanças simples.'], medium: ['Médio', 'Equilíbrio entre pensar e responder.'], on: ['Pensar', 'Pensa antes de responder. Demora mais.'], high: ['Alto', 'Pensa bastante. Para erros difíceis.'], xhigh: ['Máximo', 'Pensa o quanto precisar. Pode demorar vários minutos.'], max: ['Máximo', 'Pensa o quanto precisar. Pode demorar vários minutos.'] };
const RANK = { off: 0, minimal: 1, low: 2, medium: 3, on: 3.5, high: 4, xhigh: 5, max: 6 };
/** Os níveis, lidos do formato de conversa que veio dentro do modelo. */
function efforts(t) {
  const has = x => new RegExp(`['"]${x}['"]`).test(t), sw = /enable_thinking/.test(t), l = (id, kwargs) => ({ id, kwargs });
  if (!/reasoning_effort/.test(t)) return sw ? [l('off', { enable_thinking: false }), l('on', { enable_thinking: true })] : [];
  const found = /<\|channel\|>/.test(t) ? [] : Object.keys(EFFORT).filter(x => x !== 'off' && x !== 'on' && has(x)), out = (found.length > 1 ? found : ['low', 'medium', 'high']).map(x => l(x, { ...(sw ? { enable_thinking: true } : {}), reasoning_effort: x }));
  if (sw || has('off')) out.unshift(l('off', { ...(sw ? { enable_thinking: false } : {}), ...(has('off') ? { reasoning_effort: 'off' } : {}) })); return out;
}
/** O nível escolhido, ou o mais perto dele que este modelo tem. */
const level = (list, want) => [...list].sort((a, b) => Math.abs(RANK[a.id] - RANK[want]) - Math.abs(RANK[b.id] - RANK[want]) || RANK[a.id] - RANK[b.id])[0] || null;
let known = { key: '' };
/** Pergunta ao motor uma vez por modelo ligado. */
function levels() {
  const i = info(); if (!i) return Promise.resolve([]); const key = i.url + i.key + i.model; if (known.key === key) return known.list;
  if (typeof i.formato === 'string') { known = { key, list: Promise.resolve(efforts(i.formato)) }; return known.list; } // no oMLX e no da Meta, o MonitorMac já manda o formato
  const u = new URL(i.url), list = new Promise((ok, no) => http.get({ host: u.hostname, port: u.port, path: '/props', timeout: 8000, headers: { Authorization: 'Bearer ' + i.key } }, res => { const all = []; res.on('data', d => all.push(d)).on('error', no).on('end', () => { try { ok(efforts(String(JSON.parse(Buffer.concat(all).toString('utf8')).chat_template || ''))); } catch (e) { no(e); } }); }).on('timeout', function () { this.destroy(new Error('tempo')); }).on('error', no)).catch(() => { if (known.key === key) known = { key: '' }; return []; });
  known = { key, list }; return list;
}

/** Uma resposta do modelo, aos poucos. Devolve { promise, stop }. A promessa traz { text, thought, calls, speed, tokens, used, finish, stopped }. */
function stream(messages, { tools = null, effort = null, max = 0, think = max, onText = () => {}, onThought = () => {}, onPace = () => {}, onCall = () => {} } = {}) {
  const i = info(); let req, stopped = false;
  const promise = new Promise((ok, no) => {
    if (!i) return no(new Error(OFF));
    const body = JSON.stringify({ model: i.model, stream: true, stream_options: { include_usage: true }, timings_per_token: true, messages, ...(tools && tools.length ? { tools } : {}), ...(max ? { max_tokens: max } : {}), chat_template_kwargs: effort ? effort.kwargs : i.quick || {}, ...(effort && effort.id !== 'off' && max ? { [i.motor === 'omlx' ? 'thinking_budget' : 'thinking_budget_tokens']: think * 0.75 | 0 } : {}) /* sempre sobra espaço para a resposta */ });
    const u = new URL(i.url + '/chat/completions'), calls = []; let text = '', thought = '', speed = 0, tokens = 0, used = 0, finish = '', rest = '', bad = '', first = 0, last = 0, count = 0, ready = 0, told = 0; const quiet = ['omlx', 'meta'].includes(i.motor); // estes motores não mandam a velocidade: medida aqui
    const done = () => { for (const c of calls) if (c) c.name = c.name.replace(/<\|[^]*$/, '').trim(); /* o gpt-oss às vezes gruda "<|channel|>..." no nome */ ok({ text, thought, calls: calls.filter(c => c && c.name), speed, tokens, used, finish, stopped }); };
    req = http.request({ host: u.hostname, port: u.port, path: u.pathname, method: 'POST', headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body), Authorization: 'Bearer ' + i.key } }, res => {
      res.setEncoding('utf8');
      res.on('data', d => {
        if (res.statusCode !== 200) { bad += d; return; }
        rest += d; const lines = rest.split('\n'); rest = lines.pop();
        for (const l of lines) {
          const fed = !first && /^: keepalive (\d+)\/(\d+)/.exec(l); if (fed && fed[1] === fed[2]) ready = Date.now(); // terminou de ler a conversa
          if (!l.startsWith('data: ') || l.startsWith('data: [DONE]')) continue;
          let k; try { k = JSON.parse(l.slice(6)); } catch { continue; }
          if (k.error) { bad = k.error.message || 'erro'; continue; }
          const h = k.choices && k.choices[0] || {}, c = h.delta || {};
          if (h.finish_reason) finish = h.finish_reason;
          if (c.reasoning_content) { thought += c.reasoning_content; onThought(c.reasoning_content); }
          if (c.content) { text += c.content; onText(c.content); }
          for (const t of c.tool_calls || []) { const n = t.index || 0, x = calls[n] = calls[n] || { name: '', args: '' }, f = t.function || {}; x.name += f.name || ''; x.args += f.arguments || ''; onCall(x); }
          if (k.usage && k.usage.prompt_tokens) used = k.usage.prompt_tokens + (k.usage.completion_tokens || 0);
          // O oMLX junta o pedido de ferramenta e só manda no fim: o tempo vai do começo da escrita até o aviso de que acabou.
          if (quiet) { const now = Date.now(); if (!first) { if (c.content || c.reasoning_content) first = now; else if (c.tool_calls) first = ready; } if (first && (c.content || c.reasoning_content || c.tool_calls || h.finish_reason)) { last = now; if (!h.finish_reason) count++; } if (k.usage && k.usage.completion_tokens) { count = k.usage.completion_tokens; told = k.usage.generation_tokens_per_second || 0; tokens = count; } }
          const t = quiet ? told ? { predicted_n: count, predicted_per_second: told } : first && last > first && { predicted_n: count, predicted_per_second: (count - 1) * 1000 / (last - first) } : k.timings; if (t && t.predicted_n > 2 && t.predicted_per_second) { speed = t.predicted_per_second; tokens = t.predicted_n; onPace({ speed, tokens }); } // os dois primeiros não medem nada
        }
      });
      res.on('end', () => {
        if (!bad) return done(); if (stopped) return done();
        const big = res.statusCode === 400 && /context|exceed|too large|too long/i.test(bad), e = new Error(big ? 'O texto não coube na conversa máxima do modelo.' : 'O modelo respondeu com erro. ' + bad.slice(0, 200)); e.big = big; no(e);
      });
      res.on('error', e => stopped ? done() : no(e));
    });
    req.on('error', () => stopped ? done() : no(new Error('Não consegui falar com o MonitorMac. O modelo ainda está ligado?')));
    req.end(body);
  });
  return { promise, stop() { stopped = true; if (req) req.destroy(); } };
}

/** "17,6 tokens/s, 312 tokens em 17,7 s" */
function pace({ speed, tokens }) { const n = v => v.toFixed(1).replace('.', ','); return speed ? `${n(speed)} tokens/s, ${tokens} tokens em ${n(tokens / speed)} s` : ''; }

/** Pedido ao MonitorMac: ver os modelos, ligar, desligar. Devolve null se o app estiver fechado. */
function mac(method, route, body, ms = 8000) {
  let c; try { c = JSON.parse(fs.readFileSync(CONTROL, 'utf8')); } catch { return Promise.resolve(null); }
  const u = new URL(c.url); if (u.protocol !== 'http:' || u.hostname !== '127.0.0.1' || !c.key) return Promise.resolve(null);
  return new Promise((ok, no) => {
    const data = body ? JSON.stringify(body) : '';
    const req = http.request({ host: u.hostname, port: u.port, path: route, method, timeout: ms, headers: { Authorization: 'Bearer ' + c.key, 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data) } }, res => {
      const all = []; res.on('data', d => all.push(d)).on('error', no).on('end', () => { let j; try { j = JSON.parse(Buffer.concat(all).toString('utf8')); } catch { return no(new Error('o MonitorMac respondeu algo estranho')); } res.statusCode === 200 ? ok(j) : no(new Error(j.erro || `o MonitorMac respondeu ${res.statusCode}`)); });
    });
    req.on('timeout', () => req.destroy(new Error('o MonitorMac demorou para responder'))).on('error', e => e.code === 'ECONNREFUSED' ? ok(null) : no(e)); // arquivo antigo de um app já fechado
    req.end(data);
  });
}
module.exports = { efforts, level, levels, EFFORT, mac, CONTROL, info, stream, pace, short, FILE, OFF };
