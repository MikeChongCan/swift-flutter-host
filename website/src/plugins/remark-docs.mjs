import { rewriteDocLink } from './links.mjs';

function walk(node, visitor) {
  visitor(node);
  if (Array.isArray(node.children)) {
    for (const child of node.children) walk(child, visitor);
  }
}

/**
 * Remark plugin for `../docs`:
 * 1. Removes a leading H1 (`# Title`) because Starlight renders `data.title` as the page H1.
 * 2. Rewrites relative `.md`/`.mdx`/`.mdoc` and `../` repo links for the Starlight site.
 */
export function remarkRepoDocs() {
  return (tree) => {
    if (Array.isArray(tree.children)) {
      const firstContentIdx = tree.children.findIndex(
        (node) => node.type !== 'mdxjsEsm' && node.type !== 'yaml' && node.type !== 'toml'
      );
      if (firstContentIdx !== -1) {
        const first = tree.children[firstContentIdx];
        if (first.type === 'heading' && first.depth === 1) {
          tree.children.splice(firstContentIdx, 1);
        }
      }
    }

    walk(tree, (node) => {
      if (node.type === 'link' && typeof node.url === 'string') {
        node.url = rewriteDocLink(node.url);
      }
    });
  };
}
