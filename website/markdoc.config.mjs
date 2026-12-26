import { defineMarkdocConfig, component, nodes, Markdoc } from '@astrojs/markdoc/config';
import { rewriteDocLink } from './src/plugins/links.mjs';

export default defineMarkdocConfig({
  nodes: {
    heading: {
      ...nodes.heading,
      transform(node, config) {
        // Starlight renders the page's title (extracted from the first H1) as the top H1.
        if (node.attributes.level === 1) return null;
        return nodes.heading.transform(node, config);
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
  tags: {
    tabs: {
      render: component('@astrojs/starlight/components', 'Tabs'),
      attributes: {
        syncKey: { type: String },
      },
    },
    tabitem: {
      render: component('@astrojs/starlight/components', 'TabItem'),
      attributes: {
        label: { type: String, required: true },
        icon: { type: String },
      },
    },
    steps: {
      render: component('@astrojs/starlight/components', 'Steps'),
    },
    card: {
      render: component('@astrojs/starlight/components', 'Card'),
      attributes: {
        title: { type: String, required: true },
        icon: { type: String },
      },
    },
    cardgrid: {
      render: component('@astrojs/starlight/components', 'CardGrid'),
      attributes: {
        stagger: { type: Boolean },
      },
    },
    aside: {
      render: component('@astrojs/starlight/components', 'Aside'),
      attributes: {
        type: { type: String, matches: ['note', 'tip', 'caution', 'danger'] },
        title: { type: String },
      },
    },
  },
});
