// node teste.js  confere a conversa, as ferramentas e o agente com um modelo de mentira
const http = require('http'), fs = require('fs'), os = require('os'), path = require('path'), assert = require('assert'), { execSync } = require('child_process');
const tmp = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mcia-'))), f = path.join(tmp, 'api.json'); process.env.MACCLUSTERIA_API = f;
const api = require('./api'), T = require('./tools'), { Agent, fit, total, attach } = require('./agent');
const root = path.join(tmp, 'obra'), put = (p, t) => { const a = path.join(root, p); fs.mkdirSync(path.dirname(a), { recursive: true }); fs.writeFileSync(a, t); return a; }, get = p => fs.readFileSync(path.join(root, p), 'utf8');
const user = c => ({ role: 'user', content: c }), wait = ms => new Promise(k => setTimeout(k, ms));

(async () => {
  // conexão
  assert.equal(api.info(), null); await assert.rejects(api.stream([user('oi')]).promise, /desligado/);
  const asked = []; let plan = [], mode = 'ok';
  const s = http.createServer((q, r) => { let b = ''; q.on('data', d => b += d).on('end', () => {
    const body = JSON.parse(b); asked.push({ auth: q.headers.authorization, body });
    if (mode === 'big') { mode = 'ok'; r.writeHead(400); return r.end('{"error":{"message":"request exceeds the available context size"}}'); }
    for (const m of body.messages) for (const c of m.tool_calls || []) JSON.parse(c.function.arguments);
    const next = plan.shift() ?? 'Pronto.', parts = [];
    if (typeof next === 'string') for (const c of next.match(/[\s\S]{1,5}/g) || []) parts.push({ choices: [{ delta: { content: c } }] });
    else next.forEach(([name, args], index) => { const a = typeof args === 'string' ? args : JSON.stringify(args); parts.push({ choices: [{ delta: { tool_calls: [{ index, function: { name, arguments: '' } }] } }] }); for (const c of a.match(/[\s\S]{1,9}/g) || []) parts.push({ choices: [{ delta: { tool_calls: [{ index, function: { arguments: c } }] } }] }); });
    parts.push({ choices: [{ delta: {}, finish_reason: 'stop' }], timings: { predicted_per_second: 7.2, predicted_n: 36 } }, { choices: [], usage: { prompt_tokens: 700, completion_tokens: 36 } });
    const all = Buffer.from(parts.map(p => `data: ${JSON.stringify(p)}\n\n`).join('') + 'data: [DONE]\n\n'); r.writeHead(200);
    if (mode === 'slow') { r.write(all.subarray(0, 60)); return; }
    let i = 0; const step = Math.max(7, all.length / 40 | 0), t = setInterval(() => { if (i >= all.length) { clearInterval(t); return r.end(); } r.write(all.subarray(i, i += step)); }, 0); }); }).listen(0, '127.0.0.1');
  await new Promise(k => s.on('listening', k)); const link = (u, context = 16000) => fs.writeFileSync(f, JSON.stringify({ url: u, key: 'k', model: 'Qwen4-35B-A3B-UD-Q4_K_M', context, macs: ['a'], quick: { enable_thinking: false } })), here = `http://127.0.0.1:${s.address().port}/v1`;
  link('http://10.0.0.1:1/v1'); assert.equal(api.info(), null, 'não fala com outro computador'); link(here); assert.equal(api.short(api.info().model), 'Qwen4 35B A3B');
  plan = ['Olá, ção 🙂']; let live = ''; const r = await api.stream([user('oi')], { onText: t => live += t }).promise; assert.equal(r.text, 'Olá, ção 🙂'); assert.equal(live, r.text); assert.equal(r.used, 736); assert.equal(api.pace(r), '7,2 tokens/s, 36 tokens em 5,0 s'); assert.equal(asked[0].auth, 'Bearer k'); assert.equal(asked[0].body.chat_template_kwargs.enable_thinking, false); assert.ok(!('tools' in asked[0].body));
  mode = 'slow'; const c = api.stream([user('oi')]); setTimeout(() => c.stop(), 100); assert.equal((await c.promise).stopped, true); mode = 'ok';

  // MonitorMac: ligar e desligar
  const cf = path.join(tmp, 'controle.json'); assert.equal(api.CONTROL, cf); assert.equal(await api.mac('GET', '/estado'), null, 'app fechado'); const pedidos = [];
  const cs = http.createServer((q, r) => { let b = ''; q.on('data', d => b += d).on('end', () => { pedidos.push([q.method, q.url, q.headers.authorization, b]); r.writeHead(q.url === '/ruim' ? 404 : 200); r.end(q.url === '/ruim' ? '{"erro":"não tem"}' : '{"estado":"ligando"}'); }); }).listen(0, '127.0.0.1'); await new Promise(k => cs.on('listening', k));
  fs.writeFileSync(cf, JSON.stringify({ url: `http://127.0.0.1:${cs.address().port}`, key: 'z' })); assert.equal((await api.mac('POST', '/ligar', { id: 'ção' })).estado, 'ligando'); assert.deepEqual(pedidos[0], ['POST', '/ligar', 'Bearer z', '{"id":"ção"}']); await assert.rejects(api.mac('GET', '/ruim'), /não tem/);
  cs.close(); cs.closeAllConnections(); assert.equal(await api.mac('GET', '/estado'), null, 'arquivo antigo'); fs.writeFileSync(cf, '{"url":"http://10.0.0.1:1","key":"z"}'); assert.equal(await api.mac('GET', '/estado'), null, 'só este Mac');
  // atualização
  {
  const up = require('./atualiza'), bytes = Buffer.from('pacote'), sum = require('crypto').createHash('sha256').update(bytes).digest('hex'), base = 'https://github.com/dubetezek-stack/MonitorMac/releases/download/v9/';
  const rel = (o = {}) => async () => ({ ok: true, json: async () => ({ assets: [{ name: 'MonitorMac-9.0.0.dmg' }, { name: 'MacClusterIA-2.10.0.vsix', digest: 'sha256:' + sum, browser_download_url: base + 'MacClusterIA-2.10.0.vsix', ...o }] }) }), file = b => async () => ({ ok: true, arrayBuffer: async () => b });
  assert.ok(up.newer('2.10.0', '2.9.9') && !up.newer('2.1.0', '2.1.0') && !up.newer('1.9.9', '2.0.0')); const u = await up.latest('2.9.0', rel()); assert.equal(u.version, '2.10.0'); assert.equal(await up.latest('2.10.0', rel()), null); assert.equal(await up.latest('1.0.0', rel({ digest: null })), null, 'sem assinatura não instala'); assert.equal(await up.latest('1.0.0', rel({ browser_download_url: 'https://site.com/x.vsix' })), null, 'só do repositório');
  const saved = await up.download(u, path.join(tmp, 'novo'), file(bytes)); assert.equal(fs.readFileSync(saved, 'utf8'), 'pacote'); fs.unlinkSync(saved); await assert.rejects(up.download(u, path.join(tmp, 'novo'), file(Buffer.from('outro'))), /não confere/); assert.ok(!fs.existsSync(saved));
  }

  // projeto
  put('src/soma.js', 'function soma(a, b) {\n    if (a) {\n        return a - b;\n    }\n}\n'); put('src/win.txt', 'um\r\ndois\r\n'); put('.gitignore', 'segredo.txt\n'); put('segredo.txt', 'senha'); put('LEIA.md', '# Obra\nSoma de medidas\n'); put('AGENTS.md', 'Use ponto e vírgula.'); fs.writeFileSync(path.join(tmp, 'fora.txt'), 'fora'); fs.writeFileSync(path.join(root, 'foto.bin'), Buffer.from([1, 0, 2])); fs.writeFileSync(path.join(root, 'latin.txt'), Buffer.from([0xe7, 0xe3]));
  fs.symlinkSync(path.join(tmp, 'fora.txt'), path.join(root, 'link.txt')); fs.symlinkSync(tmp, path.join(root, 'sai')); fs.symlinkSync(path.join(tmp, 'nada'), path.join(root, 'morto')); execSync('git init -q', { cwd: root }); fs.symlinkSync(path.join(root, '.git'), path.join(root, 'g'));
  const p = new T.Project([root]);
  for (const x of ['../fora.txt', '/etc/passwd', 'link.txt', 'sai/fora.txt', 'sai/novo.txt', 'morto', 'src/../../fora.txt', 'a\0b', root + '2/x']) assert.throws(() => p.resolve(x), T.ToolError, x);
  assert.equal(p.rel(p.resolve('@src/novo/x.js')), 'src/novo/x.js'); assert.equal(p.resolve(root + '/src'), path.join(root, 'src'));
  const all = (await p.files()).map(x => p.rel(x)); assert.ok(all.includes('src/soma.js') && !all.includes('segredo.txt'));
  assert.equal((await T.find(p, '**/*.js')).out, 'src/soma.js'); assert.equal((await T.find(p, 'src/*')).hit.length, 2); assert.equal((await T.find(p, 'SOMA')).hit.length, 1); assert.equal((await T.find(p, 'src/**')).hit.length, 2);
  assert.match((await T.grep(p, 'return A|medidas')).out, /LEIA\.md:2: Soma de medidas\nsrc\/soma\.js:3: return a - b;/); assert.match((await T.grep(p, 'xyz')).out, /Nada/); assert.ok((await T.list(p, '.')).out.startsWith('g/') === false && (await T.list(p, '.')).out.includes('src/'));
  await assert.rejects(T.text(path.join(root, 'foto.bin')), /não é um arquivo de texto/); await assert.rejects(T.text(path.join(root, 'latin.txt')), /UTF-8/);
  assert.deepEqual([T.slice('a\nb\nc\n', 2, 2, 99).out, T.slice('a\nb\nc\n', 0, 0, 99).sum, T.slice('', 0, 0, 9).out], ['[linhas 2 a 2 de 3]\nb', '3 linhas', '(arquivo vazio)']);
  assert.equal(T.replace('um\r\ndois\r\n', 'dois', 'três\nquatro'), 'um\r\ntrês\r\nquatro\r\n'); assert.throws(() => T.replace('a a', 'a', 'b'), /2 vezes/); assert.equal(T.replace('a a', 'a', '$&', true), '$& $&'); assert.throws(() => T.replace('a', 'z', 'b'), /Não achei/); assert.equal(T.replace('  if x:\n    y\n', 'if x:\n  y', 'if x:\n  z'), '  if x:\n    z\n');
  const d = T.diff(Array.from({ length: 40 }, (_, i) => 'l' + i).join('\n'), Array.from({ length: 40 }, (_, i) => i === 5 || i === 30 ? 'x' : 'l' + i).join('\n')); assert.equal(d.add + d.del, 4); assert.equal(d.lines.filter(x => x.k === '~').length, 1); assert.equal(d.lines.find(x => x.k === '+').n, 6); assert.equal(T.diff('', 'a\n').add, 1);
  assert.ok(T.refusal('ls\u202E') && T.refusal('a\rb') && T.refusal(' ') && !T.refusal('ls ção\npwd')); assert.equal(T.written('Exemplo: {"a": 1}'), null); assert.equal(T.written('<tool_call>\n{"name":"listar_pasta","arguments":{"caminho":"."}}\n</tool_call>').calls[0].args, '{"caminho":"."}'); assert.equal(T.written('```json\n{"name":"listar_pasta","arguments":{}}\n```\nIsso é só um exemplo.'), null);
  const sh = await T.shell('echo oi; exit 3', root).promise; assert.deepEqual([sh.out, sh.code], ['oi\n', 3]); const t0 = Date.now(); const lento = T.shell('sleep 30 & sleep 30', root); setTimeout(() => lento.stop(), 100); await lento.promise; assert.ok(Date.now() - t0 < 3000); assert.equal((await T.shell('cat', root, { seconds: 5 }).promise).code, 0, 'sem teclado');
  assert.match((await T.shell('sleep 9', root, { seconds: 0.2 }).promise).out, /parou depois/);

  // conversa que cabe
  const long = [user('velha'), { role: 'assistant', content: 'x'.repeat(4000) }, user('faça')]; for (let i = 0; i < 12; i++) long.push({ role: 'assistant', content: '', tool_calls: [{ id: 'c' + i, type: 'function', function: { name: 'ler_arquivo', arguments: '{"caminho":"a"}' } }] }, { role: 'tool', tool_call_id: 'c' + i, content: 'y'.repeat(3000) });
  for (const b of [30000, 9000, 4000]) { const w = fit(long, b); assert.ok(total(w) <= b, `${b}: ${total(w)}`); assert.equal(w[0].role, 'user'); assert.ok(w.some(m => m.content === 'faça')); w.forEach((m, i) => { if (m.role === 'tool') assert.ok(w.slice(0, i).some(q => q.tool_calls?.some(z => z.id === m.tool_call_id))); }); }
  assert.ok(total(fit([user('z'.repeat(50000))], 5000)) <= 5000); const at = await attach('veja @src/soma.js, e @"LEIA.md" @../fora.txt', p, T.text, 5000); assert.equal(at.count, 2); assert.ok(!at.content.includes('\nfora'));

  // agente
  const seen = []; let trust = true, reply = () => ({ ok: true }), errs = []; const host = { roots: () => [root], trusted: () => trust, read: T.text, write: async (a, t) => { fs.mkdirSync(path.dirname(a), { recursive: true }); fs.writeFileSync(a, t); }, remove: async a => fs.unlinkSync(a), errors: () => errs, emit: e => { seen.push(structuredClone(e)); if (e.item?.state === 'asking') setTimeout(() => { const q = reply(e.item); if (q) ag.decide(e.item.id, q); }, 1); } };
  const ag = new Agent({ api, host }), items = k => seen.filter(e => e.item?.kind === k).map(e => e.item), last = () => asked.at(-1).body.messages, start = x => { seen.length = 0; plan = x; }, edit = ['editar_arquivo', { caminho: 'src/soma.js', antigo: 'return a - b;', novo: 'return a + b;' }];
  start(['Vou ver.', 'x']); await ag.run('oi'); assert.equal(items('end')[0].note.includes('7,2 tokens/s'), true); assert.match(asked.at(-1).body.messages[0].content, /src\/ \(2 arquivos\)[\s\S]*Use ponto e vírgula/); assert.equal(asked.at(-1).body.tools.length, 8);
  start([[['ler_arquivo', { caminho: 'src/soma.js' }], ['procurar_texto', { texto: 'soma' }]], [edit], [['rodar_comando', { comando: 'grep -c "a + b" src/soma.js' }]], 'Corrigi.']); const one = await ag.run('corrija'); assert.match(get('src/soma.js'), /a \+ b/);
  assert.deepEqual(items('tool').filter(x => x.state === 'asking').map(x => x.name), ['editar_arquivo', 'rodar_comando']); assert.equal(last().at(-1).content, '1'); assert.deepEqual(items('end')[0].files, [{ path: 'src/soma.js', add: 1, del: 1, fresh: false }]); assert.ok(items('tool').find(x => x.diff).diff.some(l => l.k === '+' && l.s.includes('a + b')));
  assert.deepEqual((await ag.undo(one.changes)).back, ['src/soma.js']); assert.match(get('src/soma.js'), /a - b/);
  reply = () => ({ ok: false, note: 'use outra conta' }); start([[edit], 'Certo.']); await ag.run('corrija'); assert.match(get('src/soma.js'), /a - b/); assert.match(last().at(-1).content, /não autorizou esta mudança\. Ela disse: use outra conta/);
  reply = x => { fs.appendFileSync(path.join(root, 'src/soma.js'), '// mudei\n'); return { ok: true }; }; start([[edit], 'Certo.']); await ag.run('corrija'); assert.match(last().at(-1).content, /mudou enquanto isso/); assert.match(get('src/soma.js'), /a - b/);
  // modos
  reply = () => assert.fail('não era para perguntar'); ag.mode = 'plano'; start([[edit, ['rodar_comando', { comando: 'touch x' }]], 'Plano.']); await ag.run('planeje'); assert.ok(!fs.existsSync(path.join(root, 'x'))); assert.match(last().at(-1).content, /só pode ler/); assert.equal(asked.at(-1).body.tools.length, 5);
  ag.mode = 'editar'; trust = false; start([[edit], 'ok']); await ag.run('x'); assert.match(get('src/soma.js'), /a - b/, 'pasta não confiável'); trust = true;
  errs = []; host.settle = async () => { errs = [{ path: path.join(root, 'src/soma.js'), line: 3, error: true, text: 'falta }' }]; }; start([[edit, ['criar_arquivo', { caminho: 'novo/a.js', conteudo: 'a\n' }], ['criar_arquivo', { caminho: 'LEIA.md', conteudo: 'b' }]], 'ok']); const two = await ag.run('x'); assert.match(get('src/soma.js'), /a \+ b/); assert.equal(get('novo/a.js'), 'a\n'); assert.match(get('LEIA.md'), /Obra/); assert.match(last().at(-3).content, /linha 3: falta }/); assert.match(last().at(-1).content, /já existe/); delete host.settle; errs = [];
  put('novo/a.js', 'mexi'); const u = await ag.undo(two.changes); assert.deepEqual([u.back, u.kept], [['src/soma.js'], ['novo/a.js']]);
  let warned = 0; reply = x => { warned += !!x.warn; return { ok: false }; }; start([[['criar_arquivo', { caminho: '.vscode/tasks.json', conteudo: '{}' }], ['criar_arquivo', { caminho: '.VSCode/x.json', conteudo: '{}' }], ['criar_arquivo', { caminho: '.git/hooks/x', conteudo: 'x' }], ['criar_arquivo', { caminho: 'g/hooks/y', conteudo: 'x' }], ['criar_arquivo', { caminho: '../z', conteudo: 'x' }]], 'ok']); await ag.run('x'); assert.equal(warned, 2); assert.ok(!fs.existsSync(path.join(root, '.vscode')) && !fs.existsSync(path.join(root, '.git/hooks/x')) && !fs.existsSync(path.join(root, '.git/hooks/y')) && !fs.existsSync(path.join(tmp, 'z')));
  let n = 0; reply = () => { n++; return { ok: true, always: true }; }; const eco = ['rodar_comando', { comando: 'echo 1' }]; start([[eco], [eco], [['rodar_comando', { comando: 'echo 2' }]], 'ok']); await ag.run('x'); assert.equal(n, 2, 'sempre vale só para o mesmo comando');
  // tropeços do modelo
  start(['Vamos verificar o arquivo.', [['listar_pasta', { caminho: '.' }]], 'Feito. Quer que eu continue?']); await ag.run('x'); assert.equal(items('tool').at(-1).state, 'done');
  start([[['ler_arquivo', '{"caminho": "src']], [['voar', {}]], [['ler_arquivo', { caminho: 'nada.js' }]], 'ok']); await ag.run('x'); const w = last().slice(-6); assert.match(w[1].content, /JSON inválido/); assert.match(w[3].content, /não existe\. Use uma/); assert.match(w[5].content, /não existe/);
  start(['```json\n{"name":"listar_pasta","arguments":{"caminho":"src"}}\n```', 'ok']); await ag.run('x'); assert.match(last().at(-1).content, /soma\.js/); start(Array(9).fill([['listar_pasta', { caminho: '.' }]])); await ag.run('x'); assert.match(items('end')[0].note, /repetindo/); start(['   ', 'Feito.']); await ag.run('x'); assert.ok(items('text').length);
  mode = 'big'; start(['ok']); await ag.run('grande ' + 'k'.repeat(30000)); assert.equal(items('end')[0].bad, false); assert.ok(JSON.stringify(last()).length < 20000);
  // parar
  reply = () => null; start([[['rodar_comando', { comando: 'touch parou' }]], 'x']); let job = ag.run('x'); await wait(150); ag.stop(); await job; assert.match(items('end')[0].note, /Interrompido/); assert.equal(ag.wire.at(-1).role, 'tool'); assert.ok(!fs.existsSync(path.join(root, 'parou')));
  reply = () => ({ ok: true }); start([[['rodar_comando', { comando: 'sleep 20' }]], 'x']); job = ag.run('x'); await wait(400); const t1 = Date.now(); ag.stop(); await job; assert.ok(Date.now() - t1 < 2500); start(['ok']); await ag.run('de novo'); assert.equal(items('end')[0].bad, false);
  s.closeAllConnections(); s.close(); await ag.run('x'); assert.match(items('end').at(-1).note, /ainda está ligado/); console.log('extensão: tudo certo'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
