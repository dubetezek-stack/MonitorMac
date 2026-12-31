// node teste.js  confere a conversa com um servidor de mentira
const http = require('http'), fs = require('fs'), os = require('os'), path = require('path'), assert = require('assert');
const f = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'mcia-')), 'api.json'); process.env.MACCLUSTERIA_API = f; const api = require('./api');
(async () => {
  assert.equal(api.info(), null); await assert.rejects(api.chat([{ role: 'user', content: 'oi' }]).promise, /desligado/);
  let got, mode = 'ok';
  const s = http.createServer((q, r) => { let b = ''; q.on('data', d => b += d).on('end', () => {
    got = { auth: q.headers.authorization, body: JSON.parse(b) };
    if (mode === 'big') { r.writeHead(400); return r.end('{"error":{"message":"grande"}}'); }
    r.writeHead(200); const all = Buffer.from(['Olá', ', ção', '\n```js\nlet a = 1\n```'].map(c => `data: ${JSON.stringify({ choices: [{ delta: { content: c } }] })}\n\n`).join('') + (mode === 'slow' ? '' : 'data: {"choices":[{"delta":{}}],"timings":{"predicted_per_second":7.2,"predicted_n":36}}\n\ndata: [DONE]\n\n'));
    let i = 0; const t = setInterval(() => { if (i >= all.length) { clearInterval(t); if (mode !== 'slow') r.end(); return; } r.write(all.subarray(i, i += 7)); }, 1); }); }).listen(0, '127.0.0.1');
  await new Promise(k => s.on('listening', k)); const put = u => fs.writeFileSync(f, JSON.stringify({ url: u, key: 'k', model: 'm', context: 1000, macs: ['a'], quick: { enable_thinking: false } }));
  put('http://10.0.0.1:1/v1'); assert.equal(api.info(), null, 'não fala com outro computador'); put(`http://127.0.0.1:${s.address().port}/v1`);
  let live = '', paces = 0; const r = await api.chat([{ role: 'user', content: 'x'.repeat(5000) }, { role: 'assistant', content: 'velha' }, { role: 'user', content: 'oi' }], { onText: t => live += t, onPace: () => paces++ }).promise;
  assert.equal(r.text, live); assert.ok(r.text.startsWith('Olá, ção')); assert.equal(api.pace(r), '7,2 tokens/s, 36 tokens em 5,0 s'); assert.equal(paces, 1); assert.equal(got.body.timings_per_token, true); assert.equal(api.code(r.text), 'let a = 1'); assert.equal(got.auth, 'Bearer k'); assert.deepEqual(got.body.messages.slice(1), [{ role: 'user', content: 'oi' }]); assert.equal(got.body.chat_template_kwargs.enable_thinking, false);
  mode = 'slow'; const c = api.chat([{ role: 'user', content: 'oi' }]); setTimeout(() => c.stop(), 150); assert.equal((await c.promise).stopped, true);
  mode = 'big'; await assert.rejects(api.chat([{ role: 'user', content: 'oi' }]).promise, /não coube/);
  s.closeAllConnections(); s.close(); await assert.rejects(api.chat([{ role: 'user', content: 'oi' }]).promise, /ainda está ligado/); console.log('extensão: tudo certo');
})().catch(e => { console.error(e); process.exit(1); });
