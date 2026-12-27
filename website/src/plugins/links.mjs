import path from 'node:path';
import { BASE } from '../site.mjs';

export const REPO_BLOB_BASE = 'https://github.com/MikeChongCan/swift-flutter-host/blob/main';
const DOC_EXT_RE = /\.(md|mdx|mdoc)$/i;

/**
 * Rewrites relative links inside `docs/` so the same file works on GitHub and in Starlight:
 * - Links to `../...` outside `docs/` become GitHub blob URLs.
 * - Links to other files inside `docs/` become GitHub blob URLs too.
 * - Links to local `.md`, `.mdx`, `.mdoc` files become Starlight site paths (`<base>/slug/`).
 */
export function rewriteDocLink(href) {
  if (typeof href !== 'string' || !href) return href;
  if (/^(https?:|mailto:|tel:|#)/i.test(href)) return href;

  const [rawPath, hash = ''] = href.split('#');
  const suffix = hash ? `#${hash}` : '';

  if (rawPath.startsWith('../')) {
    const repoPath = path.posix.normalize(path.posix.join('docs', rawPath));
    return `${REPO_BLOB_BASE}/${repoPath}${suffix}`;
  }

  if (DOC_EXT_RE.test(rawPath)) {
    const clean = path.posix.normalize(rawPath).replace(/^\.\//, '');
    if (clean.startsWith('../')) {
      const repoPath = path.posix.normalize(path.posix.join('docs', clean));
      return `${REPO_BLOB_BASE}/${repoPath}${suffix}`;
    }
    const slug = clean.replace(DOC_EXT_RE, '').toLowerCase();
    if (slug === 'index') return `${BASE}/${suffix}`;
    if (slug.endsWith('/index')) return `${BASE}/${slug.slice(0, -6)}/${suffix}`;
    return `${BASE}/${slug}/${suffix}`;
  }

  if (rawPath.startsWith('/')) return href;
  // Any other file beside the pages (a table, for example) is not part of the site.
  const repoPath = path.posix.normalize(path.posix.join('docs', rawPath));
  return `${REPO_BLOB_BASE}/${repoPath}${suffix}`;
}
