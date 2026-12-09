const fs = require('node:fs');
const path = require('node:path');

const VERSION = process.argv[2] || 'v5';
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

// 1. Viewport mobile fullscreen real (viewport-fit=cover, sem zoom acidental, PWA tags)
html = html.replace(
  /<meta name="viewport"[^>]*>/,
  `<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover">
\t\t<meta name="mobile-web-app-capable" content="yes">
\t\t<meta name="apple-mobile-web-app-capable" content="yes">
\t\t<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
\t\t<meta name="theme-color" content="#1c2a1e">`
);

// 2. CSS edge-to-edge 100dvh sem barras brancas, sem pull-to-refresh e sem bounce no iOS/Android
const mobileFullscreenCss = `
html, body {
	width: 100%;
	height: 100%;
	height: 100dvh;
	margin: 0;
	padding: 0;
	overflow: hidden;
	background-color: #1c2a1e;
	overscroll-behavior: none;
	touch-action: none;
	-webkit-user-select: none;
	user-select: none;
	-webkit-touch-callout: none;
}
#canvas {
	position: fixed;
	inset: 0;
	width: 100% !important;
	height: 100% !important;
	display: block;
	touch-action: none;
}
`;

html = html.replace('</style>', `${mobileFullscreenCss}\n\t\t</style>`);

// 3. Limita devicePixelRatio em 2x no mobile (economiza 55% da GPU em celulares 3x mantendo pixel-art nitido!)
// + cache-bust em config.js
const dprAndConfig = `<script>
(function() {
  try {
    if (window.devicePixelRatio && window.devicePixelRatio > 2) {
      Object.defineProperty(window, 'devicePixelRatio', { get: function() { return 2; } });
    }
  } catch (e) {}
})();
</script>
<script src="./config.js?v=${VERSION}"></script>`;

html = html.replace(/<script src="\.\/config\.js[^"]*"><\/script>/, dprAndConfig);

// 4. Atualiza GODOT_CONFIG para apontar pro pack versionado (floresta_v5.pck)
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

console.log(`Web export mobile-fullscreen finalizado: ${PACK_NAME} (${pckSize} bytes)`);
