import fs from 'node:fs';
import path from 'node:path';
import { BASE, SITE } from '../src/site.mjs';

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

/** `pathname`: as in the address, so with the base. Without it, it leads out of the site. */
function resolveHtmlFile(pathname) {
  if (pathname !== BASE && !pathname.startsWith(`${BASE}/`)) return null;
  pathname = pathname.slice(BASE.length);
  const clean = decodeURIComponent(pathname).replace(/^\/+/, '');
  const candidates = clean
    ? [path.join(distDir, clean), path.join(distDir, clean, 'index.html'), path.join(distDir, `${clean}.html`)]
    : [path.join(distDir, 'index.html')];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate) && fs.statSync(candidate).isFile()) return candidate;
  }
  return null;
}

/**
 * Checks that every `<pre>` containing `<code>` in `html` is nested inside an
 * element whose `class` includes `expressive-code`.
 */
function checkCodeBlocks(html, rel, errors) {
  const stripped = html
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi, '');

  // Expressive Code can mistake a Swift tools version for a file name and
  // remove the directive from the snippet that the Copy button gives users.
  for (const [, code] of stripped.matchAll(/\bdata-code="([^"]*)"/g)) {
    const isManifest = code.includes('import PackageDescription') && code.includes('let package = Package(');
    if (isManifest && !code.startsWith('// swift-tools-version:')) {
      errors.push(`${rel}: copied Package.swift is missing its Swift tools version`);
    }
  }

  const divStack = [];
  let ecDepth = 0;
  let inPre = false;
  let preInEc = false;
  let preHasCode = false;
  let codeBlocks = 0;

  for (const match of stripped.matchAll(/<(\/?)([a-zA-Z][a-zA-Z0-9-]*)([^>]*)>/g)) {
    const isClose = match[1] === '/';
    const tag = match[2].toLowerCase();
    const attrs = match[3];
    const isSelfClosing = /\/\s*$/.test(attrs);

    if (tag === 'div') {
      if (!isClose && !isSelfClosing) {
        const classMatch = /\bclass\s*=\s*(?:"([^"]*)"|'([^']*)')/i.exec(attrs);
        const classes = (classMatch?.[1] ?? classMatch?.[2] ?? '').split(/\s+/);
        const isEc = classes.includes('expressive-code');
        divStack.push(isEc);
        if (isEc) ecDepth++;
      } else if (isClose && divStack.length > 0) {
        if (divStack.pop()) ecDepth--;
      }
    } else if (tag === 'pre') {
      if (!isClose && !isSelfClosing) {
        inPre = true;
        preInEc = ecDepth > 0;
        preHasCode = false;
      } else if (isClose && inPre) {
        if (preHasCode) {
          codeBlocks++;
          if (!preInEc) {
            errors.push(`${rel}: <pre><code> block is outside an expressive-code container`);
          }
        }
        inPre = false;
      }
    } else if (tag === 'code' && !isClose && inPre) {
      preHasCode = true;
    }
  }

  return codeBlocks;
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
let checkedCodeBlocks = 0;

for (const file of htmlFiles) {
  const rel = path.relative(distDir, file);
  const html = fs.readFileSync(file, 'utf-8');
  const currentUrlPath = `${BASE}/` + rel.replace(/(^|\/)index\.html$/, '$1');

  const h1Count = (html.match(/<h1\b/g) || []).length;
  if (h1Count !== 1) {
    errors.push(`${rel}: expected 1 <h1>, found ${h1Count}`);
  }

  checkedCodeBlocks += checkCodeBlocks(html, rel, errors);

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
    if (!href.startsWith(SITE)) continue;
    llmsLinks++;
    if (!resolveHtmlFile(href.slice(SITE.length))) {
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

console.log(
  `check-links: ${htmlFiles.length} HTML pages, ${checkedLinks} internal links, ${checkedCodeBlocks} code blocks (all expressive-code), and llms.txt OK`
);
