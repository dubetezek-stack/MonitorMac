// O que o modelo pode fazer no projeto. Nada aqui depende do editor, para dar para testar sozinho.
const fs = require('fs'), path = require('path'), { spawn, execFile } = require('child_process');

const SKIP = new Set(['node_modules', '.git', '.hg', '.svn', 'build', 'dist', 'out', 'DerivedData', 'Pods', '.build', '.venv', 'venv', '__pycache__', '.next', '.cache', 'target', 'vendor', '.gradle', 'coverage']);
const MOST = 2_000_000; // arquivo maior que isso não é código
const s = (description, more = {}) => ({ type: 'string', description, ...more }), n = description => ({ type: 'integer', description });
const tool = (name, description, properties, required) => ({ type: 'function', function: { name, description, parameters: { type: 'object', properties, required } } });

const READ = [
  tool('listar_pasta', 'Mostra os arquivos e as pastas de uma pasta do projeto.', { caminho: s('Pasta, relativa à raiz do projeto. Use "." para a raiz.') }, ['caminho']),
  tool('ler_arquivo', 'Lê um arquivo de texto do projeto. Em arquivo longo, peça por partes com inicio e fim.', { caminho: s('Arquivo, relativo à raiz do projeto'), inicio: n('Primeira linha, a partir de 1'), fim: n('Última linha') }, ['caminho']),
  tool('procurar_arquivos', 'Acha arquivos pelo nome. Aceita * e **, por exemplo "**/*.swift", ou só uma parte do nome.', { padrao: s('Nome ou padrão') }, ['padrao']),
  tool('procurar_texto', 'Procura um texto dentro dos arquivos do projeto e devolve arquivo, linha e trecho. Não diferencia maiúsculas. Para procurar mais de um, separe com |.', { texto: s('Texto a procurar'), pasta: s('Só dentro desta pasta ou arquivo (opcional)') }, ['texto']),
  tool('ver_erros', 'Mostra os erros e avisos que o editor aponta agora.', { caminho: s('Só deste arquivo (opcional)') }, []),
];
const WRITE = [
  tool('editar_arquivo', 'Troca um trecho de um arquivo que já existe. Leia o arquivo antes. O trecho antigo tem que ser copiado exatamente como está, com linhas em volta suficientes para ser único.', { caminho: s('Arquivo'), antigo: s('Trecho atual, igual ao do arquivo'), novo: s('Trecho que entra no lugar'), todos: { type: 'boolean', description: 'Trocar todas as vezes em que aparece' } }, ['caminho', 'antigo', 'novo']),
  tool('criar_arquivo', 'Cria um arquivo com o conteúdo completo. Para mudar um que já existe, prefira editar_arquivo. Um arquivo com mais de 400 linhas vai em partes, com continuar.', { caminho: s('Arquivo'), continuar: { type: 'boolean', description: 'Acrescenta no fim do arquivo que você acabou de criar, em vez de trocar tudo' }, conteudo: s('Conteúdo completo, ou a próxima parte') }, ['caminho', 'conteudo']),
  tool('rodar_comando', 'Roda um comando zsh e devolve o que ele mostrou. Já roda na raiz do projeto: não use cd para chegar nela. A pessoa vê o comando e decide. Não serve para comandos que pedem teclado ou ficam abertos.', { comando: s('O comando completo') }, ['comando']),
];
const FILES = [tool('ler_anexo', 'Lê um arquivo que a pessoa enviou na conversa, por partes ou procurando um texto.', { nome: s('Nome do arquivo enviado'), inicio: n('Primeira linha, a partir de 1'), fim: n('Última linha'), procurar: s('Mostra só as linhas com este texto (opcional)') }, ['nome'])];
const NET = [
  tool('buscar_na_web', 'Procura na internet e devolve títulos, endereços e resumos.', { busca: s('O que procurar, em poucas palavras') }, ['busca']),
  tool('abrir_pagina', 'Lê o texto de uma página ou PDF da internet. Só abre endereços que apareceram na busca, em uma página lida ou que a pessoa mandou.', { endereco: s('Endereço completo, começando com https://') }, ['endereco']),
];
const MON = [tool('ver_monitormac', 'Consulta o MonitorMac, o app que cuida destes Macs. "resumo": uso, temperatura, memória, disco, energia, Macs do cluster e modelo de IA. "processos": programas que mais usam CPU e memória. "tarefas": trabalhos do Cluster MAC. "conversas": lista ou lê as conversas do IA Chat.', { parte: s('O que ver', { enum: ['resumo', 'processos', 'tarefas', 'conversas'] }), procurar: s('Em processos ou conversas, só o que tiver estas palavras (opcional)') }, ['parte'])];
const CHATS = [tool('ver_conversas', 'Lista, procura e lê as outras conversas de IA da pessoa neste Mac, abertas e antigas: MacClusterIA, Claude Code, agente do Antigravity e IA Chat do MonitorMac. Sem id nem procurar: lista. Com procurar: traz os trechos que mais combinam com as palavras. Com id: lê a conversa do fim para o começo. Com id e procurar: só os trechos dela. Quando já tiver o que precisa, responda.', { onde: s('Só deste lugar (opcional)', { enum: ['macclusteria', 'claude', 'antigravity', 'ia_chat'] }), procurar: s('Palavras a achar (opcional)'), id: s('Id que apareceu na lista, para ler a conversa (opcional)'), pagina: n('Ao ler: 1 é a parte mais recente, 2 a anterior, e assim por diante'), todos: { type: 'boolean', description: 'Incluir as conversas de outros projetos' } }, [])];
const plain = u => u.replace(/#.*$/, '').replace(/[.,;:!?)\]}>"'*`]+$/, '').replace(/\/$/, ''), links = t => (String(t).match(/https?:\/\/[^\s<>"'`]+/g) || []).map(plain);
const NAMES = new Set([...READ, ...WRITE, ...FILES, ...NET, ...MON, ...CHATS].map(t => t.function.name));

class ToolError extends Error {}
const fail = m => { throw new ToolError(m); };

/** As pastas abertas no editor. Nenhum caminho sai delas, nem por atalho (link simbólico). */
class Project {
  constructor(roots) { this.roots = roots.map(r => path.resolve(r)); }
  static inside(root, p) { const r = path.relative(root, p); return r === '' || (r !== '..' && !r.startsWith('..' + path.sep) && !path.isAbsolute(r)); }

  /** O caminho sem atalhos. O arquivo pode ainda não existir: vale a pasta mais próxima que existe. */
  static real(abs, name = abs) {
    let at = abs; const tail = [];
    for (;;) {
      try { return path.join(fs.realpathSync(at), ...tail); } catch {}
      let link = false; try { link = fs.lstatSync(at).isSymbolicLink(); } catch {} if (link) fail(`${name} é um atalho quebrado.`);
      const up = path.dirname(at); if (up === at) return abs; tail.unshift(path.basename(at)); at = up;
    }
  }

  resolve(p) {
    if (!this.roots.length) fail('Nenhuma pasta aberta no editor.');
    if (typeof p !== 'string' || p.includes('\0')) fail('Caminho inválido.');
    p = p.trim().replace(/^@/, '') || '.';
    let abs;
    if (path.isAbsolute(p)) abs = path.normalize(p);
    else {
      abs = path.resolve(this.roots[0], p);
      if (this.roots.length > 1) { const [first, ...rest] = path.normalize(p).split(path.sep), r = this.roots.find(x => path.basename(x) === first); if (r && !fs.existsSync(abs)) abs = path.resolve(r, ...rest); }
    }
    const root = this.roots.find(r => Project.inside(r, abs)); if (!root) fail(`${p} fica fora do projeto. Só posso mexer na pasta aberta no editor.`);
    const real = Project.real(abs, p);
    if (!this.roots.some(r => { try { return Project.inside(fs.realpathSync(r), real); } catch { return false; } })) fail(`${p} é um atalho para fora do projeto.`);
    return abs;
  }
  rel(abs) { const r = this.roots.find(x => Project.inside(x, abs)); if (!r) return abs; const p = path.relative(r, abs) || '.'; return this.roots.length > 1 ? path.join(path.basename(r), p) : p; }

  /** Todos os arquivos, sem o que o Git ignora e sem pastas geradas. */
  async files(git = true) {
    if (this.cache && Date.now() - this.cache.at < 4000) return this.cache.list;
    const list = [];
    for (const r of this.roots) list.push(...((git && await Project.tracked(r)) || await Project.walk(r)));
    this.cache = { at: Date.now(), list }; return list;
  }
  static tracked(root) {
    return new Promise(ok => execFile('/usr/bin/git', ['-c', 'core.fsmonitor=false', 'ls-files', '-z', '-co', '--exclude-standard'], { cwd: root, maxBuffer: 30e6, timeout: 6000 }, (e, out) => ok(e ? null : [...new Set(out.split('\0').filter(Boolean))].filter(f => !f.split('/').some(x => x === 'node_modules')).map(f => path.join(root, f)))));
  }
  static async walk(root) {
    const out = [], todo = [root];
    while (todo.length && out.length < 20000) { const d = todo.shift(); let all; try { all = await fs.promises.readdir(d, { withFileTypes: true }); } catch { continue; } for (const e of all) { if (e.isDirectory()) { if (!SKIP.has(e.name)) todo.push(path.join(d, e.name)); } else if (e.isFile() && e.name !== '.DS_Store') out.push(path.join(d, e.name)); } }
    return out;
  }
}

/** Texto do arquivo, ou o motivo de não dar para ler. */
async function text(abs) {
  let st; try { st = await fs.promises.stat(abs); } catch { fail('Esse arquivo não existe.'); }
  if (st.isDirectory()) fail('Isso é uma pasta. Use listar_pasta.'); if (!st.isFile()) fail('Isso não é um arquivo comum.');
  if (st.size > MOST) fail(`Arquivo grande demais (${(st.size / 1e6).toFixed(1)} MB).`);
  const b = await fs.promises.readFile(abs); if (b.includes(0)) fail('Isso não é um arquivo de texto.');
  const t = b.toString('utf8'); if (!Buffer.from(t).equals(b)) fail('O arquivo não está em UTF-8, então não mexo nele.');
  return t;
}

const cut = (t, most) => t.length <= most ? t : `${t.slice(0, most * 2 / 3 | 0)}\n[… ${t.length - (most * 2 / 3 | 0) - (most / 3 | 0)} caracteres cortados …]\n${t.slice(-(most / 3 | 0))}`;

async function list(project, p) {
  const abs = project.resolve(p); let all; try { all = await fs.promises.readdir(abs, { withFileTypes: true }); } catch { fail(fs.existsSync(abs) ? 'Isso não é uma pasta. Use ler_arquivo.' : 'Essa pasta não existe.'); }
  const names = all.filter(e => e.name !== '.DS_Store' && e.name !== '.git').sort((a, b) => b.isDirectory() - a.isDirectory() || a.name.localeCompare(b.name)).map(e => e.name + (e.isDirectory() ? '/' : ''));
  return { out: names.slice(0, 300).join('\n') + (names.length > 300 ? `\n[mais ${names.length - 300}]` : '') || '(pasta vazia)', sum: `${names.length} ${names.length === 1 ? 'item' : 'itens'}` };
}

function slice(t, from, to, most) {
  const lines = t.split('\n'); if (lines.length > 1 && lines.at(-1) === '') lines.pop();
  const a = Math.max(1, Math.min(lines.length, from | 0 || 1)); let b = Math.max(a, Math.min(lines.length, to | 0 || lines.length)), size = 0, end = a - 1;
  while (end < b && (size += lines[end].length + 1) <= most) end++;
  if (end < a) return { out: `[linha ${a} de ${lines.length}, só o começo dela]\n${lines[a - 1].slice(0, most)}`, sum: 'só o começo', a, b: a };
  const all = a === 1 && end === lines.length;
  return { out: (all ? '' : `[linhas ${a} a ${end} de ${lines.length}${end < b ? `; para continuar, use inicio ${end + 1}` : ''}]\n`) + (lines.slice(a - 1, end).join('\n') || '(arquivo vazio)'), sum: all ? `${lines.length} ${lines.length === 1 ? 'linha' : 'linhas'}` : `linhas ${a} a ${end} de ${lines.length}`, a, b: end };
}

function glob(p) {
  if (!/[*?]/.test(p)) { const q = p.toLowerCase(); return f => f.toLowerCase().includes(q); }
  let r = ''; p = p.replace(/^\.?\//, '');
  for (let i = 0; i < p.length; i++) { if (p.startsWith('**/', i)) { r += '(?:[^/]+/)*'; i += 2; while (p.startsWith('**/', i + 1)) i += 3; } else if (p[i] === '*') { while (p[i + 1] === '*') i++; r += p[i - 1] === '*' ? '.*' : '[^/]*'; } else r += p[i] === '?' ? '[^/]' : p[i].replace(/[.+^${}()|[\]\\]/g, '\\$&'); }
  const x = new RegExp('^' + r + '$', 'i'), bare = !p.includes('/'); return f => x.test(bare ? path.basename(f) : f);
}
async function find(project, p, git) {
  if (!String(p || '').trim()) fail('Diga o nome a procurar.');
  const ok = glob(String(p).trim()), hit = (await project.files(git)).map(f => project.rel(f)).filter(ok).sort((a, b) => a.length - b.length);
  return { out: hit.slice(0, 150).join('\n') + (hit.length > 150 ? `\n[mais ${hit.length - 150}; use um padrão mais específico]` : '') || 'Nada encontrado.', sum: `${hit.length} ${hit.length === 1 ? 'arquivo' : 'arquivos'}`, hit };
}

async function grep(project, what, where, git, halt = () => false) {
  const words = String(what || '').toLowerCase().split('|').map(x => x.trim()).filter(Boolean); if (!words.length) fail('Diga o texto a procurar.');
  const base = where && where !== '.' ? project.resolve(where) : null, all = (await project.files(git)).filter(f => !base || Project.inside(base, f)), out = [], t0 = Date.now(); let total = 0, files = 0, late = false;
  for (let i = 0; i < all.length && !late; i += 24) {
    if (halt()) fail('Interrompido'); if (Date.now() - t0 > 10_000) { late = true; break; }
    const some = await Promise.all(all.slice(i, i + 24).map(async f => { try { const st = await fs.promises.lstat(f); if (!st.isFile() || st.size > MOST) return null; const b = await fs.promises.readFile(f); return b.includes(0) ? null : [f, b.toString('utf8')]; } catch { return null; } }));
    for (const x of some) { if (!x || !words.some(w => x[1].toLowerCase().includes(w))) continue; files++; x[1].split('\n').forEach((l, k) => { const low = l.toLowerCase(), at = words.map(w => low.indexOf(w)).filter(v => v >= 0); if (at.length) { total++; if (out.length < 80) { const a = Math.max(0, Math.min(...at) - 60); out.push(`${project.rel(x[0])}:${k + 1}: ${l.slice(a, a + 180).trim()}`); } } }); }
  }
  return { out: (out.join('\n') || 'Nada encontrado com esse texto. Tente uma palavra menor ou outra, ou use listar_pasta e ler_arquivo.') + (total > out.length ? `\n[mais ${total - out.length}; procure algo mais específico]` : '') + (late ? '\n[parei depois de 10 s; escolha uma pasta]' : ''), sum: `${total} ${total === 1 ? 'resultado' : 'resultados'} em ${files} ${files === 1 ? 'arquivo' : 'arquivos'}` };
}

/** Troca o trecho. Se só o recuo estiver diferente, acha pelo conteúdo das linhas e acerta o recuo. */
function replace(all, old, now, every) {
  if (typeof old !== 'string' || typeof now !== 'string') fail('Faltou o trecho antigo ou o novo.');
  const crlf = /\r\n/.test(all) && !/[^\r]\n/.test(all), T = crlf ? all.replace(/\r\n/g, '\n') : all, back = t => crlf ? t.replace(/\r?\n/g, '\r\n') : t; old = old.replace(/\r\n/g, '\n'); now = now.replace(/\r\n/g, '\n');
  if (!old.trim()) fail('O trecho antigo está vazio. Para um arquivo novo, use criar_arquivo.'); if (old === now) fail('O trecho novo é igual ao antigo.');
  const times = T.split(old).length - 1;
  if (times > 1 && !every) fail(`O trecho antigo aparece ${times} vezes. Inclua mais linhas em volta ou use todos.`);
  if (times) return back(T.split(old).join(now));
  const lines = T.split('\n'), want = old.replace(/^\n+|\n+\s*$/g, '').split('\n'), key = want.map(l => l.trim()), at = [];
  for (let i = 0; i + key.length <= lines.length; i++) if (key.every((k, j) => lines[i + j].trim() === k)) at.push(i);
  if (at.length > 1) fail(`O trecho antigo aparece ${at.length} vezes. Inclua mais linhas em volta.`);
  if (!at.length) fail('Não achei o trecho antigo no arquivo. Leia o arquivo de novo e copie o trecho exatamente como está.');
  const j = key.findIndex(Boolean), pad = l => l.match(/^\s*/)[0], a = pad(lines[at[0] + j]), b = pad(want[j]);
  const fresh = now.replace(/^\n+|\n+\s*$/g, '').split('\n').map(l => !l.trim() ? l : l.startsWith(b) ? a + l.slice(b.length) : l);
  return back([...lines.slice(0, at[0]), ...(now.trim() ? fresh : []), ...lines.slice(at[0] + key.length)].join('\n'));
}

/** Diferença por linha, em blocos com 3 linhas em volta: [{ k: ' ', '+', '-' ou '~', n, s }] */
function diff(a, b) {
  const split = t => { const l = t.replace(/\r\n/g, '\n').split('\n'); if (l.at(-1) === '') l.pop(); return l; }, A = split(a), B = split(b); let p = 0, q = 0;
  while (p < A.length && p < B.length && A[p] === B[p]) p++;
  while (q < A.length - p && q < B.length - p && A[A.length - 1 - q] === B[B.length - 1 - q]) q++;
  const x = A.slice(p, A.length - q), y = B.slice(p, B.length - q), mid = [];
  if (x.length * y.length > 3e6) mid.push(...x.map(l => ['-', l]), ...y.map(l => ['+', l]));
  else {
    const w = y.length + 1, L = new Uint32Array((x.length + 1) * w);
    for (let i = x.length - 1; i >= 0; i--) for (let j = y.length - 1; j >= 0; j--) L[i * w + j] = x[i] === y[j] ? L[(i + 1) * w + j + 1] + 1 : Math.max(L[(i + 1) * w + j], L[i * w + j + 1]);
    let i = 0, j = 0; while (i < x.length || j < y.length) if (i < x.length && j < y.length && x[i] === y[j]) { mid.push([' ', x[i]]); i++; j++; } else if (i < x.length && (j >= y.length || L[(i + 1) * w + j] >= L[i * w + j + 1])) mid.push(['-', x[i++]]); else mid.push(['+', y[j++]]);
  }
  const all = [...A.slice(Math.max(0, p - 3), p).map(l => [' ', l]), ...mid, ...A.slice(A.length - q, A.length - q + 3).map(l => [' ', l])], near = all.map((_, i) => all.slice(Math.max(0, i - 3), i + 4).some(z => z[0] !== ' '));
  let o = Math.max(0, p - 3) + 1, m = o, gap = false; const out = []; let add = 0, del = 0;
  all.forEach(([k, l], i) => { if (k === '+') add++; if (k === '-') del++; if (near[i]) { if (gap) out.push({ k: '~' }); gap = false; out.push({ k, n: k === '-' ? o : m, s: l.slice(0, 400) }); } else gap = true; if (k !== '+') o++; if (k !== '-') m++; });
  return { lines: out.slice(0, 400), more: Math.max(0, out.length - 400), add, del };
}

/** Por que um comando nem chega a ser oferecido. */
function refusal(c) {
  if (typeof c !== 'string' || !c.trim()) return 'Comando vazio'; if (c.length > 4000) return 'Comando longo demais';
  return /[^\P{C}\n\t]|[\u2028\u2029]/u.test(c) ? 'O comando tem caracteres invisíveis' : null; // a tela mostraria uma coisa e o Mac rodaria outra
}

/** Apaga o disco ou a pasta pessoal inteira: pergunta até no modo Full. */
const wipes = c => /\brm\s+(?:-\S+\s+)*["']?(?:\/|~|\$\{?HOME\}?|\/Users(?:\/[^\/\s"']+)?|\/(?:System|Library|Applications|usr|etc|var|private|Volumes(?:\/[^\/\s"']+)?))\/?\*?["']?(?=\s|$|[;&|])/.test(c) || /\bdiskutil\s+(?:\w+\s+)*(?:erase|partition|reformat|zero|secureErase)|\b(?:mkfs|newfs)\w*\b|\bdd\b[^|;&]*\bof=\/dev\//i.test(c);

/** Um comando, sem teclado e com tempo máximo. Devolve { promise, stop }. */
function shell(command, cwd, { seconds = 180, onOut = () => {} } = {}) {
  const env = { ...process.env, TERM: 'dumb', PAGER: 'cat', GIT_PAGER: 'cat', NO_COLOR: '1', CI: '1' }; for (const k of Object.keys(env)) if (/^(ELECTRON_|VSCODE_|MACCLUSTERIA_)/.test(k)) delete env[k];
  let p, out = '', late = false, stopped = false; const end = sig => { try { process.kill(-p.pid, sig); } catch {} }, kill = () => { end('SIGTERM'); setTimeout(() => end('SIGKILL'), 1500).unref(); };
  const promise = new Promise(ok => {
    p = spawn('/bin/zsh', ['-lc', command], { cwd, env, detached: true, stdio: ['ignore', 'pipe', 'pipe'] });
    const more = d => { out += d; if (out.length > 600_000) out = out.slice(0, 200_000) + out.slice(-200_000); onOut(out); }; for (const f of [p.stdout, p.stderr]) { f.setEncoding('utf8'); f.on('data', more); }
    const clock = setTimeout(() => { late = true; kill(); }, seconds * 1000); let over = false;
    const finish = code => { if (over) return; over = true; clearTimeout(clock); setTimeout(() => { p.stdout.destroy(); p.stderr.destroy(); ok({ out: out.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '') + (late ? `\n[parou depois de ${seconds} s]` : stopped ? '\n[interrompido]' : ''), code }); }, 120); }; // um programa deixado aberto não prende a resposta
    p.on('error', e => { out += e.message; finish(-1); }); p.on('exit', (c, sig) => finish(c ?? sig));
  });
  return { promise, stop() { stopped = true; kill(); } };
}

/** Alguns modelos escrevem o pedido como texto, em vez de usar o formato certo. Só vale se a resposta terminar no pedido. */
function written(t) {
  const out = []; let first = -1;
  const take = (j, at) => { let o; try { o = JSON.parse(j); } catch { return false; } const all = (Array.isArray(o) ? o : [o]).filter(x => x && NAMES.has(x.name)); if (!all.length) return false; if (first < 0) first = at; for (const x of all) { const a = x.arguments ?? x.parameters ?? {}; out.push({ name: x.name, args: typeof a === 'string' ? a : JSON.stringify(a) }); } return true; };
  const rest = t.replace(/<(tool_call|tools)>\s*([\s\S]*?)\s*(?:<\/\1>|$)|```(?:json)?\s*\n([\s\S]*?)\n\s*```/g, (m, _t, a, b, at) => take((a ?? b).trim(), at) ? '' : m);
  if (!out.length) { const at = t.search(/[{[]\s*["{]/); if (at >= 0) take(t.slice(at).trim(), at); return out.length ? { calls: out, text: t.slice(0, first).trim() } : null; }
  return rest.slice(first).trim() ? null : { calls: out, text: rest.trim() };
}

module.exports = { CHATS, MON, NET, links, plain, wipes, READ, WRITE, FILES, NAMES, Project, ToolError, text, cut, list, slice, find, grep, replace, diff, refusal, shell, written };
