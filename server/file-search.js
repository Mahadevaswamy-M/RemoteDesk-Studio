const fs = require('node:fs/promises');
const os = require('node:os');
const path = require('node:path');

const clean = text => text.normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase();
const types = {pdf:['pdf'], pdfs:['pdf'], python:['py'], java:['java'], spreadsheet:['xlsx','xls','csv'], presentation:['pptx','ppt'], photo:['jpg','jpeg','png','webp']};
const filler = new Set('my the a an me for named called matching files file please latest newest recent most modified in folder with name all of'.split(' '));

function parseSearch(prompt) {
  const command = /^(?:please\s+)?(?:find|locate|search(?:\s+for)?|look\s+for)\b[\s:]*/i;
  const bare = /^[\p{L}\p{N}_()-][\p{L}\p{N}_(). -]*\.[a-z0-9]{1,10}$/iu;
  if (!command.test(prompt) && (!bare.test(prompt) || /^(write|create|generate|download|open|save|make)\b/i.test(prompt))) return null;
  let query = prompt.replace(command, '').trim();
  const folders = ['RemoteDesk Tasks', 'Downloads', 'Documents', 'Desktop'];
  const options = folders.join('|');
  const prefix = new RegExp('^in (?:my )?('+options+')(?: folder)?(?:\\s+for)?(?:\\s+|$)', 'i');
  const suffix = new RegExp('\\s+in (?:my )?('+options+')(?: folder)?$', 'i');
  const location = query.match(prefix) || query.match(suffix);
  const folder = location ? folders.find(name => name.toLowerCase() === location[1].toLowerCase()) : folders[0];
  if (location) query = query.replace(location[0], '').trim();
  const tokens = clean(query).match(/[\p{L}\p{N}]+/gu) || [];
  const extensions = new Set();
  const words = [];
  for (const word of tokens) {
    if (Object.hasOwn(types, word)) types[word].forEach(ext => extensions.add(ext));
    else if (!filler.has(word)) words.push(word);
  }
  if (!words.length && !extensions.size) throw Error('Include a filename, a keyword or a file type. Try “find my latest PDF”.');
  return {words, extensions, folder, latest:/\b(latest|newest|recent)\b/i.test(query), query};
}

function searchRoot(folder = 'RemoteDesk Tasks') {
  if (!['RemoteDesk Tasks','Downloads','Documents','Desktop'].includes(folder)) throw Error('Choose a supported laptop folder.');
  return path.join(os.homedir(), folder);
}

async function findFiles(search, root = searchRoot(search.folder)) {
  let base;
  try { base = await fs.realpath(root); } catch { throw Error('Search folder unavailable. Try Downloads, Documents, Desktop or RemoteDesk Tasks in the AI tab.'); }
  const queue = [base], hits = [];
  let seen = 0, total = 0, partial = false;
  const deadline = Date.now() + 12000;
  outer: for (let i = 0; i < queue.length; i++) {
    let directory;
    try { directory = await fs.opendir(queue[i]); }
    catch { partial = true; continue; }
    for await (const entry of directory) {
      if (++seen > 30000 || Date.now() > deadline) { partial = true; break outer; }
      if (entry.name.startsWith('.') || entry.isSymbolicLink()) continue;
      const full = path.join(queue[i], entry.name);
      if (entry.isDirectory()) {
        if (!['node_modules','$recycle.bin'].includes(entry.name.toLowerCase())) queue.push(full);
        continue;
      }
      const name = clean(entry.name);
      if (!entry.isFile() || !search.words.every(w => name.includes(w))) continue;
      if (search.extensions.size && !search.extensions.has(path.extname(name).slice(1))) continue;
      try {
        const stat = await fs.lstat(full);
        if (!stat.isFile()) continue;
        total++;
        hits.push({relative:path.relative(base,full), time:stat.mtimeMs, exact:name===clean(search.query)});
        hits.sort((a,b)=>(search.latest ? 0 : Number(b.exact)-Number(a.exact)) || b.time-a.time || a.relative.localeCompare(b.relative));
        if (hits.length > 10) hits.pop();
      } catch { partial = true; }
    }
  }
  const heading = total ? 'Showing '+hits.length+' of '+total+' matching files' : 'No matching filenames';
  return [heading+' in '+root, ...hits.map(hit => '• '+hit.relative), ...(partial ? ['Partial search. Some entries were skipped or the scan limit was reached.'] : [])].join('\n');
}
module.exports = {parseSearch, findFiles, searchRoot};
