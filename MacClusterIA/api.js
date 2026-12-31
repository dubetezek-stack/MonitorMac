// Fala com o modelo ligado no MonitorMac. Só aceita endereço deste próprio Mac.
const fs = require('fs'), http = require('http'), os = require('os'), path = require('path');
const FILE = process.env.MACCLUSTERIA_API || path.join(os.homedir(), 'Library/Application Support/MonitorMac/IA/api.json');

function info() {
  try {
    const i = JSON.parse(fs.readFileSync(FILE, 'utf8')), u = new URL(i.url);
    return u.protocol === 'http:' && u.hostname === '127.0.0.1' && i.key ? i : null;
  } catch { return null; }
}

// As mensagens mais novas que cabem na memória do modelo.
function fit(messages, context) {
  let left = context * 2; const out = [];
  for (const m of [...messages].reverse()) { left -= m.content.length; if (left < 0 && out.length) break; out.unshift(m); }
  while (out[0] && out[0].role === 'assistant') out.shift();
  return out;
}

const SYSTEM = 'Você é o MacClusterIA, um assistente de programação que roda nos Macs da própria pessoa, sem internet. Responda em português do Brasil, a menos que peçam outra língua. Coloque código em blocos com ```. Se não souber, diga.';

/** Resposta aos poucos. Devolve { promise, stop }. */
function chat(messages, { think = false, system = SYSTEM, onText = () => {}, onThought = () => {} } = {}) {
  const i = info(); let req, stopped = false;
  const promise = new Promise((ok, no) => {
    if (!i) return no(new Error('O modelo está desligado. Abra o MonitorMac, aba IA, e clique em Ligar.'));
    const body = JSON.stringify({ stream: true, messages: [{ role: 'system', content: system }, ...fit(messages, i.context || 8192)], ...(think ? {} : { chat_template_kwargs: i.quick || {} }) });
    const u = new URL(i.url + '/chat/completions'); let text = '', speed = 0, rest = '', bad = '';
    req = http.request({ host: u.hostname, port: u.port, path: u.pathname, method: 'POST', headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body), Authorization: 'Bearer ' + i.key } }, res => {
      res.setEncoding('utf8');
      res.on('data', d => {
        if (res.statusCode !== 200) { bad += d; return; }
        rest += d; const lines = rest.split('\n'); rest = lines.pop();
        for (const l of lines) {
          if (!l.startsWith('data: ') || l.startsWith('data: [DONE]')) continue;
          let k; try { k = JSON.parse(l.slice(6)); } catch { continue; }
          if (k.error) { bad = k.error.message || 'erro'; continue; }
          const c = k.choices && k.choices[0] && k.choices[0].delta || {};
          if (c.reasoning_content) onThought(c.reasoning_content);
          if (c.content) { text += c.content; onText(c.content); }
          if (k.timings) speed = k.timings.predicted_per_second || 0;
        }
      });
      res.on('end', () => bad ? no(new Error(res.statusCode === 400 ? 'O texto não coube na conversa máxima do modelo.' : 'O modelo respondeu com erro. ' + bad.slice(0, 160))) : ok({ text, speed, stopped }));
      res.on('error', e => stopped ? ok({ text, speed, stopped }) : no(e));
    });
    req.on('error', e => stopped ? ok({ text, speed, stopped }) : no(new Error('Não consegui falar com o MonitorMac. O modelo ainda está ligado?')));
    req.end(body);
  });
  return { promise, stop() { stopped = true; if (req) req.destroy(); } };
}

/** Código do primeiro bloco, ou o texto todo quando não há bloco. */
function code(text) { const m = text.match(/```[^\n]*\n([\s\S]*?)\n?```/); return m ? m[1] : text.trim(); }

module.exports = { info, fit, chat, code, FILE };
