const fs = require('node:fs');
const path = require('node:path');

const VERSION = process.argv[2] || 'v4';
const WEB_DIR = path.resolve(__dirname, '..', 'web-dist');
const SRC_PCK = path.join(WEB_DIR, 'index.pck');
const PACK_NAME = `floresta_${VERSION}.pck`;
const DST_PCK = path.join(WEB_DIR, PACK_NAME);
const HTML_PATH = path.join(WEB_DIR, 'index.html');

if (!fs.existsSync(SRC_PCK)) {
  throw new Error('index.pck nao encontrado em web-dist/');
}

// Remove versoes antigas floresta_*.pck
for (const f of fs.readdirSync(WEB_DIR)) {
  if (/^floresta_.*\.pck$/.test(f)) {
    fs.unlinkSync(path.join(WEB_DIR, f));
  }
}

fs.renameSync(SRC_PCK, DST_PCK);
const pckSize = fs.statSync(DST_PCK).size;

let html = fs.readFileSync(HTML_PATH, 'utf8');
html = html.replace(
  /<script src="\.\/config\.js[^"]*"><\/script>/,
  `<script src="./config.js?v=${VERSION}"></script>`
);

const cfgMatch = html.match(/const GODOT_CONFIG = (\{.*\});/);
if (!cfgMatch) {
  throw new Error('GODOT_CONFIG nao encontrado em web-dist/index.html');
}

const cfg = JSON.parse(cfgMatch[1]);
cfg.mainPack = PACK_NAME;
if (cfg.fileSizes && cfg.fileSizes['index.pck'] !== undefined) {
  delete cfg.fileSizes['index.pck'];
}
cfg.fileSizes = cfg.fileSizes || {};
cfg.fileSizes[PACK_NAME] = pckSize;

html = html.replace(cfgMatch[0], `const GODOT_CONFIG = ${JSON.stringify(cfg)};`);
fs.writeFileSync(HTML_PATH, html, 'utf8');

console.log(`Web export finalizado: ${PACK_NAME} (${pckSize} bytes) + config.js?v=${VERSION}`);
