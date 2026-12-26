import { defineMarkdocConfig, nodes, Markdoc } from '@astrojs/markdoc/config';
import starlightMarkdoc from '@astrojs/starlight-markdoc';
import { rewriteDocLink } from './src/plugins/links.mjs';

const preset = starlightMarkdoc();

export default defineMarkdocConfig({
  extends: [preset],
  nodes: {
    heading: {
      ...preset.nodes.heading,
      transform(node, config) {
        // Starlight renders the page's title (extracted from the first H1) as the top H1.
        if (node.attributes.level === 1) return null;
        return preset.nodes.heading.transform(node, config);
      },
    },
    link: {
      ...nodes.link,
      transform(node, config) {
        const attributes = node.transformAttributes(config);
        const children = node.transformChildren(config);
        if (typeof attributes.href === 'string') {
          attributes.href = rewriteDocLink(attributes.href);
        }
        return new Markdoc.Tag('a', attributes, children);
      },
    },
  },
});
