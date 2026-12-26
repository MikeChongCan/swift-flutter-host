import fs from 'node:fs/promises';
import { defineCollection } from 'astro:content';
import { glob } from 'astro/loaders';
import { docsSchema } from '@astrojs/starlight/schema';
import type { Loader } from 'astro/loaders';

function extractFirstHeading(source: string): string | undefined {
  // Skip optional YAML frontmatter and MDX import lines.
  const withoutFrontmatter = source.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n/, '');
  for (const line of withoutFrontmatter.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('import ')) continue;
    const match = /^#\s+(.+?)\s*#*\s*$/.exec(trimmed);
    if (match) return match[1].replace(/`([^`]+)`/g, '$1');
  }
  return undefined;
}

function repoDocsLoader(): Loader {
  const inner = glob({
    base: '../docs',
    pattern: '**/[^_]*.{md,mdx,mdoc}',
  });

  return {
    name: 'repo-docs-loader',
    load: async (context) => {
      const wrappedContext = {
        ...context,
        parseData: async (props: Parameters<typeof context.parseData>[0]) => {
          const data = { ...props.data };
          if (!data.title && props.filePath) {
            const raw = await fs.readFile(props.filePath, 'utf-8');
            const heading = extractFirstHeading(raw);
            if (heading) data.title = heading;
          }
          return context.parseData({ ...props, data });
        },
      };
      return inner.load(wrappedContext);
    },
  };
}

export const collections = {
  docs: defineCollection({
    loader: repoDocsLoader(),
    schema: docsSchema(),
  }),
};
