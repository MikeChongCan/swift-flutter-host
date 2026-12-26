import fs from 'node:fs';
import path from 'node:path';

const argDist = process.argv[2];
const distDir = argDist ? path.resolve(argDist) : path.resolve(import.meta.dirname, '..', 'dist');

function walkHtml(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walkHtml(full, out);
    else if (entry.name.endsWith('.html')) out.push(full);
  }
  return out;
}

function collectIds(html) {
  const ids = new Set();
  for (const match of html.matchAll(/\bid="([^"]+)"/g)) {
    ids.add(match[1]);
  }
  return ids;
}

function resolveHtmlFile(pathname) {
  const clean = decodeURIComponent(pathname).replace(/^\/+/, '');
  const candidates = clean
    ? [path.join(distDir, clean), path.join(distDir, clean, 'index.html'), path.join(distDir, `${clean}.html`)]
    : [path.join(distDir, 'index.html')];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate) && fs.statSync(candidate).isFile()) return candidate;
  }
  return null;
}

const htmlFiles = walkHtml(distDir);
if (htmlFiles.length === 0) {
  console.error('error: no HTML files found in dist/');
  process.exit(1);
}

const idCache = new Map();
function idsFor(file) {
  let ids = idCache.get(file);
  if (!ids) {
    ids = collectIds(fs.readFileSync(file, 'utf-8'));
    idCache.set(file, ids);
  }
  return ids;
}

const errors = [];
let checkedLinks = 0;

for (const file of htmlFiles) {
  const rel = path.relative(distDir, file);
  const html = fs.readFileSync(file, 'utf-8');
  const currentUrlPath = '/' + rel.replace(/(^|\/)index\.html$/, '$1');

  const h1Count = (html.match(/<h1\b/g) || []).length;
  if (h1Count !== 1) {
    errors.push(`${rel}: expected 1 <h1>, found ${h1Count}`);
  }

  for (const match of html.matchAll(/<a\b[^>]*\bhref="([^"]+)"/g)) {
    const href = match[1];
    if (/^(https?:|mailto:|tel:|javascript:|data:)/i.test(href)) continue;
    checkedLinks++;

    const [rawPath, hash] = href.split('#');
    const targetPath = rawPath
      ? rawPath.startsWith('/')
        ? rawPath
        : path.posix.resolve(path.posix.dirname(currentUrlPath), rawPath)
      : currentUrlPath;

    const targetFile = resolveHtmlFile(targetPath);
    if (!targetFile) {
      errors.push(`${rel}: broken internal link "${href}"`);
      continue;
    }
    if (hash && !idsFor(targetFile).has(decodeURIComponent(hash))) {
      errors.push(`${rel}: broken anchor "${href}"`);
    }
  }
}

const llmsPath = path.join(distDir, 'llms.txt');
if (!fs.existsSync(llmsPath)) {
  errors.push('llms.txt: missing from dist/');
} else {
  const llms = fs.readFileSync(llmsPath, 'utf-8');
  let llmsLinks = 0;
  for (const match of llms.matchAll(/\]\(([^)]+)\)/g)) {
    const href = match[1];
    if (/^https?:/i.test(href)) continue;
    llmsLinks++;
    if (!resolveHtmlFile(href)) {
      errors.push(`llms.txt: broken link "${href}"`);
    }
  }
  if (llmsLinks === 0) {
    errors.push('llms.txt: contains no page links');
  }
}

if (errors.length > 0) {
  for (const error of errors) console.error('error:', error);
  process.exit(1);
}

console.log(`check-links: ${htmlFiles.length} HTML pages, ${checkedLinks} internal links, and llms.txt OK`);
