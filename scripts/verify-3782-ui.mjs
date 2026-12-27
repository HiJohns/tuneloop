#!/usr/bin/env node
// #3782 — PC post-OAuth redirect real DOM evidence.
// Usage: node scripts/verify-3782-ui.mjs
// Emits UI_* / PC_UI_NO_JS_ERRORS tokens; exit 0 only when all pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFile } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, readFileSync } from 'node:fs'
import http from 'node:http'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT_DIR = resolve(ROOT, 'tmp/verify-3782')

const TARGET = '/merchants?tab=orders&page=2'

function findChrome() {
  const base = resolve(process.env.HOME || '/root', '.cache/ms-playwright')
  if (!existsSync(base)) return null
  const dirs = readdirSync(base)
  const ordered = [
    ...dirs.filter((d) => d.startsWith('chromium_headless_shell-')),
    ...dirs.filter((d) => d.startsWith('chromium-')),
  ]
  for (const dir of ordered) {
    for (const rel of [
      'chrome-headless-shell-linux64/chrome-headless-shell',
      'chrome-linux/chrome',
      'chrome-linux64/chrome',
    ]) {
      const candidate = resolve(base, dir, rel)
      if (existsSync(candidate)) return candidate
    }
  }
  return null
}

const CHROME = findChrome()
if (!CHROME) {
  console.error('CHROMIUM_NOT_FOUND')
  process.exit(2)
}

const ERROR_PRELUDE = `
(function () {
  function push(msg) {
    try {
      var arr = JSON.parse(sessionStorage.getItem('__ui3782_errors') || '[]');
      arr.push(String(msg));
      sessionStorage.setItem('__ui3782_errors', JSON.stringify(arr));
    } catch (e) {}
  }
  window.addEventListener('error', function (e) { push((e && e.message) || e); });
  window.addEventListener('unhandledrejection', function (e) {
    push((e && e.reason && (e.reason.message || e.reason)) || e);
  });
})();
`

const RESULT_SCRIPT = `
(function () {
  function encode64(text) {
    var bytes = new TextEncoder().encode(text);
    var binary = '';
    for (var i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    return btoa(binary);
  }
  var redirect = null;
  try { redirect = sessionStorage.getItem('post_auth_redirect'); } catch (e) {}
  var errors = [];
  try { errors = JSON.parse(sessionStorage.getItem('__ui3782_errors') || '[]'); } catch (e) {}
  var payload = { pathname: location.pathname, redirect: redirect, errors: errors };
  var pre = document.createElement('pre');
  pre.id = 'result';
  pre.textContent = encode64(JSON.stringify(payload));
  document.body.appendChild(pre);
})();
`

function htmlPage(body) {
  return [
    '<!doctype html><html><head><meta charset="utf-8"></head><body>',
    '<div id="root"></div>',
    body,
    '</body></html>',
  ].join('')
}

const PROTECTED_HTML = htmlPage(
  `<script>${ERROR_PRELUDE}</script><script src="/bundles/protected.js"></script>`,
)

const LOGOUT_HTML = htmlPage(
  `<script>${ERROR_PRELUDE}</script>` +
  `<script>window.APP_CONFIG = { pc: { iamExternalUrl: location.origin + '/iam', iamClientId: 'test', iamRedirectUri: location.origin + '/callback' } };</script>` +
  `<script src="/bundles/logout.js"></script>`,
)

const ACTIVE_LOGOUT_HTML = htmlPage(
  `<script>${ERROR_PRELUDE}</script>` +
  `<script>sessionStorage.setItem('post_auth_redirect', '/merchants?tab=orders');</script>` +
  `<script src="/bundles/active-logout.js"></script>`,
)

const RESULT_HTML = htmlPage(
  `<script>${ERROR_PRELUDE}</script><script>${RESULT_SCRIPT}</script>`,
)

function bundleSource(body) {
  return [
    "import React from 'react'",
    "import { createRoot } from 'react-dom/client'",
    ...body,
  ].join('\n')
}

async function writeBundle(name, body) {
  const outfile = resolve(OUT_DIR, `${name}.js`)
  await build({
    stdin: { contents: bundleSource(body), resolveDir: PC, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    loader: { '.css': 'text' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({ VITE_API_BASE_URL: '/api', MODE: 'production', DEV: false, PROD: true }),
    },
    logLevel: 'silent',
  })
  return outfile
}

function chromiumEnv() {
  const env = { ...process.env }
  const localLibDir = '/tmp/opencode/chromium-libs/usr/lib/x86_64-linux-gnu'
  if (existsSync(localLibDir)) {
    env.LD_LIBRARY_PATH = env.LD_LIBRARY_PATH ? `${localLibDir}:${env.LD_LIBRARY_PATH}` : localLibDir
  }
  return env
}

function runChromium(url) {
  return new Promise((resolveRun, rejectRun) => {
    execFile(
      CHROME,
      [
        '--headless=new',
        '--no-sandbox',
        '--disable-gpu',
        '--disable-dev-shm-usage',
        '--virtual-time-budget=30000',
        '--dump-dom',
        url,
      ],
      { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: chromiumEnv() },
      (err, stdout) => {
        if (err) return rejectRun(err)
        try {
          const match = stdout.match(/<pre id="result">([^<]*)<\/pre>/)
          if (!match) {
            return rejectRun(new Error(`RESULT_NODE_MISSING: ${stdout.slice(0, 600).replace(/\s+/g, ' ')}`))
          }
          resolveRun(JSON.parse(Buffer.from(match[1], 'base64').toString('utf8')))
        } catch (parseErr) {
          rejectRun(parseErr)
        }
      },
    )
  })
}

function emit(map) {
  for (const [key, value] of Object.entries(map)) {
    console.log(`${key}=${value}`)
  }
}

async function main() {
  mkdirSync(OUT_DIR, { recursive: true })

  await writeBundle('protected', [
    "import { BrowserRouter, Routes, Route } from 'react-router-dom'",
    "import { ProtectedRoute } from './src/components/ProtectedRoute.jsx'",
    'function App() {',
    '  return (',
    '    <BrowserRouter>',
    '      <Routes>',
    '        <Route path="*" element={<ProtectedRoute><div>PROTECTED_CONTENT</div></ProtectedRoute>} />',
    '      </Routes>',
    '    </BrowserRouter>',
    '  )',
    '}',
    "createRoot(document.getElementById('root')).render(<App />)",
  ])

  await writeBundle('logout', [
    "import LogoutPage from './src/pages/LogoutPage.jsx'",
    "createRoot(document.getElementById('root')).render(<LogoutPage />)",
  ])

  await writeBundle('active-logout', [
    "import { useEffect } from 'react'",
    "import { useAuth } from './src/components/ProtectedRoute.jsx'",
    'function ActiveLogout() {',
    '  const auth = useAuth()',
    '  useEffect(() => {',
    "    const btn = document.getElementById('logout-btn')",
    '    if (btn) btn.click()',
    '  }, [])',
    "  return <button id=\"logout-btn\" onClick={auth.logout}>logout</button>",
    '}',
    "createRoot(document.getElementById('root')).render(<ActiveLogout />)",
  ])

  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1')
    const pathname = url.pathname
    const send = (status, type, body) => {
      res.writeHead(status, { 'Content-Type': type, 'Cache-Control': 'no-store', Connection: 'close' })
      res.end(body)
    }
    if (pathname === '/bundles/protected.js') {
      return send(200, 'application/javascript', readFileSync(resolve(OUT_DIR, 'protected.js')))
    }
    if (pathname === '/bundles/logout.js') {
      return send(200, 'application/javascript', readFileSync(resolve(OUT_DIR, 'logout.js')))
    }
    if (pathname === '/bundles/active-logout.js') {
      return send(200, 'application/javascript', readFileSync(resolve(OUT_DIR, 'active-logout.js')))
    }
    if (pathname === '/logout') return send(200, 'text/html; charset=utf-8', LOGOUT_HTML)
    if (pathname === '/active-logout') return send(200, 'text/html; charset=utf-8', ACTIVE_LOGOUT_HTML)
    if (pathname === '/iam/oauth/authorize') return send(200, 'text/html; charset=utf-8', RESULT_HTML)
    if (pathname === '/') return send(200, 'text/html; charset=utf-8', RESULT_HTML)
    if (pathname === '/favicon.ico') return send(404, 'text/plain', '')
    return send(200, 'text/html; charset=utf-8', PROTECTED_HTML)
  })

  await new Promise((resolveListen) => server.listen(0, '127.0.0.1', resolveListen))
  const port = server.address().port
  const baseUrl = `http://127.0.0.1:${port}`

  let flow1
  let flow2
  try {
    flow1 = await runChromium(`${baseUrl}${TARGET}`)
    flow2 = await runChromium(`${baseUrl}/active-logout`)
  } finally {
    if (server.closeAllConnections) server.closeAllConnections()
    server.close()
  }

  const noJsErrors = (flow1.errors || []).length === 0 && (flow2.errors || []).length === 0
  const tokens = {
    UI_PROTECTED_REDIRECT_SAVES_TARGET: flow1.redirect === TARGET ? 1 : 0,
    UI_REDIRECT_TARGET_QUERY_PRESERVED: flow1.redirect === TARGET && flow1.redirect.includes('?tab=orders&page=2') ? 1 : 0,
    UI_FORCED_RELOGIN_PRESERVES_TARGET: flow1.pathname === '/iam/oauth/authorize' && flow1.redirect === TARGET ? 1 : 0,
    UI_ACTIVE_LOGOUT_CLEARS_TARGET: flow2.redirect === null ? 1 : 0,
    UI_ACTIVE_LOGOUT_LANDS_HOME: flow2.pathname === '/' ? 1 : 0,
    PC_UI_NO_JS_ERRORS: noJsErrors ? 1 : 0,
  }
  emit(tokens)
  console.error(JSON.stringify({ flow1, flow2 }, null, 2))
  const ok = Object.values(tokens).every((v) => v === 1)
  process.exit(ok ? 0 : 1)
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err))
  process.exit(1)
})
