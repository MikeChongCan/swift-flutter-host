# Documentation site

Astro Starlight. The pages are in [`../docs`](../docs), not here.

```sh
npm ci
npm run dev     # look at it
npm run check   # build it, check links and code blocks, as CI does
```

After a change of `package.json`, make the lock file without `node_modules`, else npm leaves out two optional packages and `npm ci` fails in CI:

```sh
rm -rf node_modules && npm install --package-lock-only
```
