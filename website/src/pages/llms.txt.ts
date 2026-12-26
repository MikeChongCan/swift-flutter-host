import type { APIRoute } from 'astro';
import { getCollection } from 'astro:content';
import { BASE, SITE } from '../site.mjs';

/** Whole addresses: an agent reads this file without a page around it. */
function entryUrl(id: string): string {
  const root = `${SITE}${BASE}`;
  if (!id || id === 'index') return `${root}/`;
  if (id.endsWith('/index')) return `${root}/${id.slice(0, -6)}/`;
  return `${root}/${id}/`;
}

function summarize(body: string | undefined): string {
  if (!body) return '';
  const withoutFrontmatter = body.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n/, '');
  const paragraph: string[] = [];
  let inFence = false;

  for (const rawLine of withoutFrontmatter.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (line.startsWith('```')) {
      inFence = !inFence;
      if (paragraph.length > 0) break;
      continue;
    }
    if (inFence) continue;

    if (!line) {
      if (paragraph.length > 0) break;
      continue;
    }
    if (
      line.startsWith('#') ||
      line.startsWith('import ') ||
      line.startsWith('|') ||
      line.startsWith('{%') ||
      line.startsWith('<') ||
      line.startsWith('- ') ||
      line.startsWith('* ')
    ) {
      if (paragraph.length > 0) break;
      continue;
    }
    paragraph.push(line.replace(/^>\s*/, ''));
  }

  return paragraph
    .join(' ')
    .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1')
    .replace(/[*_`]/g, '')
    .replace(/\s+/g, ' ')
    .replace(/:$/, '.')
    .trim();
}

export const GET: APIRoute = async () => {
  const docs = await getCollection('docs');
  const sorted = [...docs].sort((a, b) => {
    if (a.id === 'index' || a.id === '') return -1;
    if (b.id === 'index' || b.id === '') return 1;
    return a.id.localeCompare(b.id);
  });

  const lines: string[] = [
    '# swift-flutter-host',
    '',
    "> One SwiftUI code base for Apple platforms, Android, and Windows. On Apple platforms views use Apple's SwiftUI; on Android and Windows the same Swift code runs on an open SwiftUI engine and Flutter draws it.",
    '',
    '## Documentation pages',
    '',
  ];

  for (const entry of sorted) {
    const url = entryUrl(entry.id);
    const summary = entry.data.description || summarize(entry.body);
    lines.push(summary ? `- [${entry.data.title}](${url}): ${summary}` : `- [${entry.data.title}](${url})`);
  }

  lines.push('');

  return new Response(lines.join('\n'), {
    headers: {
      'Content-Type': 'text/plain; charset=utf-8',
    },
  });
};
