// Arquivos que a pessoa envia na conversa viram texto aqui mesmo, com o que o macOS já traz. Nada sai deste Mac.
const fs = require('fs'), path = require('path'), crypto = require('crypto'), { execFile } = require('child_process');
const MOST = 40_000_000, LETTERS = 1_500_000, IMAGE = /^(png|jpe?g|heic|heif|webp|gif|tiff?|bmp)$/, OFFICE = /^(docx?|rtf|odt|rtfd)$/;
const fail = m => { throw new Error(m); };

const SCRIPT = `ObjC.import('Quartz'); ObjC.import('Vision'); ObjC.import('AppKit');
function lines(h) { const r = $.VNRecognizeTextRequest.alloc.init; r.recognitionLevel = 0; r.usesLanguageCorrection = false; r.recognitionLanguages = $(['pt-BR', 'en-US']); if (!h.performRequestsError($([r]), null)) throw new Error('visao'); const o = []; for (let i = 0; i < r.results.count; i++) o.push(r.results.objectAtIndex(i).topCandidates(1).objectAtIndex(0).string.js); return o.join('\\n'); }
function run(a) {
  const u = $.NSURL.fileURLWithPath(a[1]);
  if (a[0] === 'imagem') { const i = $.NSImage.alloc.initWithContentsOfURL(u); if (i.isNil()) return JSON.stringify({ erro: 'a imagem não abriu' }); return JSON.stringify({ texto: lines($.VNImageRequestHandler.alloc.initWithURLOptions(u, $({}))) }); }
  const d = $.PDFDocument.alloc.initWithURL(u); if (d.isNil()) return JSON.stringify({ erro: 'o PDF não abriu' }); if (d.isLocked) return JSON.stringify({ erro: 'o PDF tem senha' });
  const n = Number(d.pageCount), p = []; for (let i = 0; i < n; i++) { const s = d.pageAtIndex(i).string; p.push(s.isNil() ? '' : s.js); }
  let foto = 0; if (p.join('').replace(/\\s/g, '').length < n * 15) for (let i = 0; i < Math.min(n, 25); i++) { const g = d.pageAtIndex(i), b = g.boundsForBox(0), k = 2200 / Math.max(b.size.width, b.size.height), m = g.thumbnailOfSizeForBox($.NSMakeSize(b.size.width * k, b.size.height * k), 0), t = m.TIFFRepresentation; if (!t.isNil()) { p[i] = lines($.VNImageRequestHandler.alloc.initWithDataOptions(t, $({}))); foto++; } }
  return JSON.stringify({ paginas: n, foto, texto: p.map((s, i) => '[página ' + (i + 1) + ']\\n' + s).join('\\n') });
}`;
const run = (cmd, args, timeout = 120_000) => new Promise((ok, no) => execFile(cmd, args, { maxBuffer: 80_000_000, timeout, encoding: 'buffer' }, (e, out) => e ? no(new Error(e.killed ? 'demorou demais para ler' : 'o arquivo não abriu')) : ok(out)));

/** Um de cada vez, para vários arquivos juntos não pesarem no Mac. Tenta de novo uma vez. */
let turn = Promise.resolve();
const look = (kind, file) => { const go = () => run('/usr/bin/osascript', ['-l', 'JavaScript', '-e', SCRIPT, kind, file]), mine = turn.then(() => go().catch(go)).then(b => JSON.parse(b.toString('utf8')), () => fail('o macOS não conseguiu ler este arquivo. Tente de novo')); turn = mine.catch(() => {}); return mine; };

/** UTF-8, UTF-16 ou o antigo padrão do Windows. Devolve null se não for texto. */
function decode(b) {
  if (b[0] === 0xff && b[1] === 0xfe) return new TextDecoder('utf-16le').decode(b); if (b[0] === 0xfe && b[1] === 0xff) return new TextDecoder('utf-16be').decode(b);
  if (b.includes(0)) return null; try { return new TextDecoder('utf-8', { fatal: true }).decode(b); } catch { return new TextDecoder('windows-1252').decode(b); }
}

const plain = s => s.replace(/<[^>]*>/g, '').replace(/&#(x?)([0-9a-f]+);/gi, (m, x, n) => { try { return String.fromCodePoint(parseInt(n, x ? 16 : 10)); } catch { return m; } }).replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&');
const attr = (s, n) => (s.match(new RegExp(`(?:^|\\s)${n}="([^"]*)"`)) || [])[1];
const part = async (f, n) => { try { return (await run('/usr/bin/unzip', ['-p', f, n.replace(/[[\]*?\\]/g, '\\$&')])).toString('utf8'); } catch { return ''; } };

/** Planilha do Excel: cada aba, uma linha por linha, com as colunas separadas por " | ". */
async function sheet(f) {
  const [book, rels, shared, styles] = await Promise.all(['xl/workbook.xml', 'xl/_rels/workbook.xml.rels', 'xl/sharedStrings.xml', 'xl/styles.xml'].map(n => part(f, n))); if (!book) fail('a planilha não abriu');
  const words = [...shared.matchAll(/<si>([\s\S]*?)<\/si>|<si\/>/g)].map(m => plain((m[1] || '').replace(/<rPh[\s\S]*?<\/rPh>/g, ''))), own = new Map([...styles.matchAll(/<numFmt ([^>]*)>/g)].map(m => [attr(m[1], 'numFmtId'), attr(m[1], 'formatCode') || ''])), at = new Map([...rels.matchAll(/<Relationship ([^>]*)>/g)].map(m => [attr(m[1], 'Id'), attr(m[1], 'Target')]));
  const day = [...(styles.match(/<cellXfs[\s\S]*?<\/cellXfs>/)?.[0] || '').matchAll(/<xf ([^>]*)>/g)].map(m => { const i = +attr(m[1], 'numFmtId'); return (i >= 14 && i <= 22) || /[dy]/i.test((own.get(String(i)) || '').replace(/"[^"]*"|\[[^\]]*\]|\\./g, '')); }), out = []; let rows = 0, tabs = 0;
  for (const m of book.matchAll(/<sheet ([^>]*)>/g)) {
    const to = at.get(attr(m[1], 'r:id')), x = to && await part(f, to[0] === '/' ? to.slice(1) : path.posix.join('xl', to)); if (!x) continue; tabs++; out.push(`[aba ${plain(attr(m[1], 'name') || '')}]`);
    for (const r of x.matchAll(/<row ([^>]*)>([\s\S]*?)<\/row>/g)) {
      const cells = []; for (const c of r[2].matchAll(/<c ([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) { const v = (c[2] || '').match(/<v[^>]*>([\s\S]*?)<\/v>/)?.[1], t = attr(c[1], 't'), col = [...(attr(c[1], 'r') || '').replace(/\d/g, '')].reduce((a, l) => a * 26 + l.charCodeAt(0) - 64, 0) - 1, text = t === 's' ? words[+v] ?? '' : t === 'inlineStr' ? plain((c[2] || '').match(/<is>([\s\S]*?)<\/is>/)?.[1] || '') : v === undefined ? '' : t === 'b' ? (v === '1' ? 'sim' : 'não') : !t && day[+attr(c[1], 's')] && +v > 0 ? new Date(Math.round((+v - 25569) * 86400) * 1000).toISOString().replace('T', ' ').replace(/( 00:00:00)?\.000Z$/, '') : plain(v); cells[col < 0 ? cells.length : Math.min(col, 500)] = text.replace(/\s*\n\s*/g, ' '); }
      if (cells.some(Boolean)) { rows++; out.push(`${attr(r[1], 'r') || ''}: ${Array.from(cells, c => c ?? '').join(' | ')}`); } }
  }
  return { text: out.join('\n'), info: `planilha, ${tabs} ${tabs === 1 ? 'aba' : 'abas'}, ${rows} linhas` };
}

/** Lê um arquivo do disco, ou os `bytes` colados na conversa. Devolve { text, info, seen }. `seen`: o texto saiu de uma imagem. */
async function read(name, { file, bytes, dir }) {
  const ext = path.extname(name).slice(1).toLowerCase(); let temp = null;
  if (file) { let st; try { st = await fs.promises.stat(file); } catch { fail('não achei o arquivo'); } if (st.isDirectory() && ext !== 'rtfd') fail('é uma pasta. Abra no editor ou cite com @'); if (st.size > MOST) fail(`passa de ${MOST / 1e6} MB`); }
  else { if (bytes.length > MOST) fail(`passa de ${MOST / 1e6} MB`); if (IMAGE.test(ext) || OFFICE.test(ext) || /^(pdf|xls[xm]|pptx)$/.test(ext)) { fs.mkdirSync(dir, { recursive: true, mode: 0o700 }); temp = file = path.join(dir, `${crypto.randomBytes(8).toString('hex')}.${ext}`); fs.writeFileSync(file, bytes, { mode: 0o600 }); } }
  try {
    let text, info, seen = false; const many = (n, a, b) => `${n} ${n === 1 ? a : b}`;
    if (ext === 'pdf' || IMAGE.test(ext)) {
      const r = await look(ext === 'pdf' ? 'pdf' : 'imagem', file); if (r.erro) fail(r.erro); text = r.texto; seen = ext !== 'pdf' || r.foto > 0;
      if (!text.replace(/\[página \d+\]|\s/g, '')) fail(ext === 'pdf' ? 'não achei texto neste PDF' : 'não achei texto nesta imagem, e o modelo não enxerga fotos'); info = ext === 'pdf' ? `PDF, ${many(r.paginas, 'página', 'páginas')}${r.foto ? `, texto lido da imagem${r.foto < r.paginas ? ` só das ${r.foto} primeiras` : ''}` : ''}` : 'texto lido da imagem';
    } else if (OFFICE.test(ext)) { text = (await run('/usr/bin/textutil', ['-convert', 'txt', '-stdout', '-encoding', 'UTF-8', file])).toString('utf8'); info = 'documento'; if (!text.trim()) fail('o documento está vazio'); }
    else if (/^xls[xm]$/.test(ext)) ({ text, info } = await sheet(file));
    else if (ext === 'pptx') { const all = (await run('/usr/bin/unzip', ['-Z1', file])).toString('utf8').split('\n').filter(n => /^ppt\/slides\/slide\d+\.xml$/.test(n)).sort((a, b) => a.match(/\d+/)[0] - b.match(/\d+/)[0]), s = []; for (const [i, n] of all.entries()) s.push(`[slide ${i + 1}]\n${[...(await part(file, n)).matchAll(/<a:p>([\s\S]*?)<\/a:p>/g)].map(m => plain(m[1])).filter(Boolean).join('\n')}`); text = s.join('\n'); info = `apresentação, ${many(all.length, 'slide', 'slides')}`; }
    else { text = decode(bytes || await fs.promises.readFile(file)); if (text === null) fail(/^(pages|numbers|key|xls|ppt)$/.test(ext) ? 'exporte como PDF ou no formato novo do Office e envie de novo' : 'não sei ler este tipo de arquivo'); if (!text.trim()) fail('o arquivo está vazio'); info = many(text.replace(/\n$/, '').split('\n').length, 'linha', 'linhas'); }
    text = text.replace(/\r\n?/g, '\n').replace(/\u0000|\f/g, ''); if (text.length > LETTERS) { text = text.slice(0, LETTERS); info += ', só o começo'; }
    return { text, info, seen };
  } finally { if (temp) fs.rmSync(temp, { force: true }); }
}
/** Miniatura de uma imagem, pequena o bastante para ir na conversa. Devolve null se não for imagem ou não abrir. */
async function thumb(name, { file, bytes, dir }) {
  const ext = path.extname(name).slice(1).toLowerCase(); if (!IMAGE.test(ext) || (bytes && bytes.length > MOST)) return null;
  const base = path.join(dir, crypto.randomBytes(8).toString('hex')), out = base + '-mini.jpg', temp = file ? null : `${base}.${ext}`;
  try { fs.mkdirSync(dir, { recursive: true, mode: 0o700 }); if (temp) fs.writeFileSync(temp, bytes, { mode: 0o600 }); await run('/usr/bin/sips', ['-s', 'format', 'jpeg', '-s', 'formatOptions', '60', '-Z', '260', file || temp, '--out', out], 20_000); const b = fs.readFileSync(out); return b.length < 120_000 ? 'data:image/jpeg;base64,' + b.toString('base64') : null; }
  catch { return null; } finally { for (const f of [temp, out]) if (f) fs.rmSync(f, { force: true }); }
}
module.exports = { read, decode, thumb };
