// CatPaw 本地服务启动器（Windows / Linux / macOS 通用，需 Node 18+）
// 用法: node server.js [端口，默认 2333]
const fs = require('fs');
const vm = require('vm');
const path = require('path');
const http = require('node:http');
const { createRequire } = require('module');

const SRC = process.env.CATPAW_SRC || path.join(__dirname, 'index.js');
const PORT = Number(process.argv[2] || process.env.CATPAW_PORT || 2333);

const req = createRequire(SRC);
const code = fs.readFileSync(SRC, 'utf8');
const noop = () => {};
const con = { log: noop, error: noop, warn: noop, info: noop, debug: noop, trace: noop };
const sandbox = {
  console: con, setTimeout, clearTimeout, setInterval, clearInterval, setImmediate, queueMicrotask,
  require: req, process, Buffer, URL, URLSearchParams, TextEncoder, TextDecoder,
  Blob, FormData, Headers, Request, Response, AbortController, AbortSignal, fetch, WebSocket,
  atob, btoa, module: { exports: {} }, exports: {},
  crypto: require('node:crypto').webcrypto,
  structuredClone: global.structuredClone,
  messageToDart: async () => null,
  getPanName: () => '', getPanEnabled: () => true,
  catServerFactory: (handler) => http.createServer(handler),
  catDartServerPort: () => 0,
};
sandbox.global = sandbox;
sandbox.self = sandbox;
vm.createContext(sandbox);
vm.runInContext(code, sandbox, { timeout: 180000, filename: SRC });

(async () => {
  try {
    await vm.runInContext(`module.exports.start({port:${PORT},host:"0.0.0.0"})`, sandbox);
  } catch (e) {
    console.error('[start error]', e && e.stack ? e.stack.slice(0, 600) : e);
    process.exit(1);
  }
  setTimeout(() => {
    console.log('\n  网页入口: http://127.0.0.1:' + PORT + '/website');
    console.log('  手机访问: http://<本机局域网IP>:' + PORT + '/website\n');
  }, 4000);
  setInterval(noop, 1 << 30);
})();
