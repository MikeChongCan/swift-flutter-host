import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import markdoc from '@astrojs/markdoc';
import { unified } from '@astrojs/markdown-remark';
import { remarkRepoDocs } from './src/plugins/remark-docs.mjs';
import { BASE, SITE } from './src/site.mjs';

const websiteRoot = path.dirname(fileURLToPath(import.meta.url));
const docsRoot = path.resolve(websiteRoot, '..', 'docs');
const fakeImporter = path.join(websiteRoot, 'package.json');

/**
 * Resolves package imports originating from `../docs/*.mdx` and `../docs/*.mdoc`
 * against `website/node_modules`, since `docs/` lives outside `website/`.
 */
function resolveRepoDocsPackages() {
  return {
    name: 'resolve-repo-docs-packages',
    async resolveId(source, importer, options) {
      if (
        !importer ||
        source.startsWith('.') ||
        source.startsWith('/') ||
        source.startsWith('\0') ||
        source.startsWith('virtual:')
      ) {
        return null;
      }
      const cleanImporter = importer.split('?')[0];
      if (!cleanImporter.startsWith(docsRoot + path.sep)) return null;
      return this.resolve(source, fakeImporter, { ...options, skipSelf: true });
    },
  };
}

export default defineConfig({
  site: SITE,
  base: BASE,
  integrations: [
    starlight({
      title: 'swift-flutter-host',
      description: 'One SwiftUI code base for Apple platforms, Android, and Windows, drawn by Flutter.',
      social: [
        {
          icon: 'github',
          label: 'GitHub',
          href: 'https://github.com/MikeChongCan/swift-flutter-host',
        },
      ],
      sidebar: [
        {
          label: 'Start',
          items: [
            { label: 'Overview', slug: '' },
            { label: 'Get started on Android', slug: 'get-started-android' },
            { label: 'Get started on Windows', slug: 'get-started-windows' },
            { label: 'Command line tool', slug: 'cli' },
            { label: 'For AI agents', slug: 'for-ai-agents' },
          ],
        },
        {
          label: 'Guides',
          items: [
            { label: 'Logic in Swift', slug: 'logic-in-swift' },
            { label: 'Local data', slug: 'local-data' },
            { label: 'An existing iOS app', slug: 'existing-ios-app' },
            { label: 'An existing Android app', slug: 'add-to-existing-android-app' },
            { label: 'Pictures and symbols', slug: 'images-and-symbols' },
            { label: 'System services', slug: 'system-services' },
            { label: 'How unsupported API shows itself', slug: 'unsupported-api' },
            { label: 'SDKs of other companies', slug: 'other-sdks' },
            { label: 'Prebuilt framework', slug: 'prebuilt' },
            { label: 'Troubleshooting', slug: 'troubleshooting' },
          ],
        },
        {
          label: 'Reference',
          items: [
            { label: 'API status', slug: 'api-status' },
            { label: 'Web requests on Windows', slug: 'http' },
            { label: 'Known limits on Windows', slug: 'windows-limits' },
            { label: 'Embedded Flutter views', slug: 'flutter-views' },
          ],
        },
      ],
    }),
    markdoc(),
  ],
  markdown: {
    processor: unified({
      remarkPlugins: [remarkRepoDocs],
    }),
  },
  vite: {
    plugins: [resolveRepoDocsPackages()],
    server: {
      fs: {
        allow: [websiteRoot, docsRoot],
      },
    },
  },
});
