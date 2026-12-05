import { execFile, spawn } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import http from 'node:http'
import fs from 'node:fs'
import path from 'node:path'

export const inject = ['tools']

const here = path.dirname(fileURLToPath(import.meta.url))
const script = path.join(here, 'scripts', 'qq.ps1')

// 版本和仓库地址从 package.json 读，设置页拿它拼「安装包」那几个链接。
const meta = (() => {
  try {
    const pkg = JSON.parse(fs.readFileSync(path.join(here, 'package.json'), 'utf8'))
    const raw = typeof pkg.repository === 'string' ? pkg.repository : (pkg.repository && pkg.repository.url) || ''
    const base = raw.replace(/\.git$/, '').trim()
    return {
      version: pkg.version || '',
      repo: base.replace(/^https?:\/\/github\.com\//i, ''),
    }
  } catch {
    return { version: '', repo: '' }
  }
})()

function asText(value) {
  if (typeof value === 'string') return [{ type: 'text', text: value }]
  return [{ type: 'text', text: JSON.stringify(value, null, 2) }]
}

function call(args, signal) {
  return new Promise((resolve, reject) => {
    const child = execFile(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', script, ...args],
      { windowsHide: true, timeout: 45000, maxBuffer: 4 * 1024 * 1024 },
      (error, stdout, stderr) => {
        const out = (stdout || '').trim()
        if (!out) {
          reject(new Error((stderr || (error && error.message) || '没有输出').trim()))
          return
        }
        let data
        try {
          data = JSON.parse(out)
        } catch {
          reject(new Error(out.slice(0, 500)))
          return
        }
        if (data.ok === false) reject(new Error(data.error || 'QQ 操作失败'))
        else resolve(data)
      },
    )
    if (signal) {
      const abort = () => child.kill()
      if (signal.aborted) abort()
      else signal.addEventListener('abort', abort, { once: true })
    }
  })
}

const conversationSchema = {
  type: 'object',
  properties: {
    name: { type: 'string', description: '会话名（好友或群名）' },
    preview: { type: 'string', description: '最后一条消息的预览' },
  },
  required: ['name', 'preview'],
  additionalProperties: false,
}

const messageSchema = {
  type: 'object',
  properties: {
    from: { type: 'string', enum: ['我', '对方'], description: '这条是谁发的' },
    text: { type: 'string', description: '消息内容' },
  },
  required: ['from', 'text'],
  additionalProperties: false,
}

const qqList = {
  name: 'qq_list',
  description: '列出本机 QQ 当前会话列表（会话名和最后一条消息的预览）。只读，不改动 QQ。',
  parameters: { type: 'object', properties: {}, additionalProperties: false },
  output: {
    schema: {
      type: 'object',
      properties: { conversations: { type: 'array', items: conversationSchema } },
      required: ['conversations'],
      additionalProperties: false,
    },
    render(args, value) {
      const list = (value && value.conversations) || []
      return asText(list.length ? list.map((c) => `${c.name}：${c.preview}`).join('\n') : '会话列表是空的')
    },
  },
  async execute(args, exec) {
    return await call(['-Action', 'list'], exec.signal)
  },
}

const qqRead = {
  name: 'qq_read',
  description: '读取某个 QQ 会话最近的聊天消息。只读；要读到最新内容，先切到该会话。',
  parameters: {
    type: 'object',
    properties: {
      chat: { type: 'string', description: '会话名；省略则读当前已打开的会话' },
      count: { type: 'integer', minimum: 1, maximum: 50, default: 20, description: '最多读多少条，默认 20' },
    },
    additionalProperties: false,
  },
  output: {
    schema: {
      type: 'object',
      properties: {
        chat: { type: 'string' },
        messages: { type: 'array', items: messageSchema },
      },
      required: ['chat', 'messages'],
      additionalProperties: false,
    },
    render(args, value) {
      const list = (value && value.messages) || []
      return asText(list.length ? list.map((m) => `${m.from}：${m.text}`).join('\n') : '这个会话里没读到消息')
    },
  },
  async execute(args, exec) {
    const params = ['-Action', 'read', '-Count', String(args.count || 20)]
    if (args.chat) params.push('-Chat', args.chat)
    return await call(params, exec.signal)
  },
}

const qqSend = {
  name: 'qq_send',
  description: '在 QQ 里真的把一条消息发出去（会出现在对方聊天窗口里，无法撤回）。chat 写会话名——回谁就填谁；省略就发到当前打开的那个窗口（多半是米苏）。发送前 QQ 窗口会被切到前台。',
  parameters: {
    type: 'object',
    properties: {
      chat: { type: 'string', description: '会话名；省略则发到当前已打开的会话' },
      text: { type: 'string', description: '要发送的内容' },
    },
    required: ['text'],
    additionalProperties: false,
  },
  output: {
    schema: {
      type: 'object',
      properties: {
        chat: { type: 'string' },
        sent: { type: 'string' },
      },
      required: ['chat', 'sent'],
      additionalProperties: false,
    },
    render(args, value) {
      return asText(`已发送到 ${value.chat || '当前会话'}：${value.sent}`)
    },
  },
  async execute(args, exec) {
    const params = ['-Action', 'send', '-Text', args.text]
    if (args.chat) params.push('-Chat', args.chat)
    return await call(params, exec.signal)
  },
}

const qqFocus = {
  name: 'qq_focus',
  description:
    '把 QQ 切到某个会话（不读也不发，只是让它停在那一页），之后 qq_send 不带 chat 就发到这条。只能在它会话列表里渲染出来的时候切；切不动会明说。',
  parameters: {
    type: 'object',
    properties: {
      chat: { type: 'string', description: '会话名' },
    },
    required: ['chat'],
    additionalProperties: false,
  },
  output: {
    schema: {
      type: 'object',
      properties: { chat: { type: 'string' } },
      required: ['chat'],
      additionalProperties: false,
    },
    render(args, value) {
      return asText(`现在停在这个会话：${value.chat || '（没读到）'}`)
    },
  },
  async execute(args, exec) {
    return await call(['-Action', 'focus', '-Chat', args.chat], exec.signal)
  },
}

// ---- 设置接口：给设置页用的本地小服务 ----
// 设置页是浏览器里的 React，碰不到文件；投递器是独立进程。两边都不在 Host 里，
// 所以在 Host 里挂一个只监听 127.0.0.1 的小 HTTP 服务，读写的还是同一个 state.json。
const CONFIG_PORTS = [17899, 17900, 17901, 17902, 17903]
const stateDir = path.join(process.env.LOCALAPPDATA || process.env.HOME || '.', 'dsh-qq-watch')
const stateFile = path.join(stateDir, 'state.json')
const watchScript = path.join(here, 'scripts', 'qq-watch.ps1')

const DEFAULTS = { chats: [], owner: [], intervalSec: 20 }

// 递到哪儿去：fish（大肥鱼的桥）/ http（任意 JSON 地址）/ log（只落文件）
function normalizeSink(raw, bridgePort) {
  const s = raw && typeof raw === 'object' ? raw : {}
  const kind = ['fish', 'http', 'log'].includes(s.kind) ? s.kind : 'fish'
  const port = Number(bridgePort) > 0 ? Number(bridgePort) : 17888
  const url = typeof s.url === 'string' && s.url ? s.url : `http://127.0.0.1:${port}/say`
  const log = typeof s.log === 'string' ? s.log : ''
  return { kind, url, log }
}

function readState() {
  try {
    // PowerShell 存 UTF8 会带 BOM，JSON.parse 会当场抛，别在这栽跟头
    const raw = fs.readFileSync(stateFile, 'utf8').replace(/^\uFEFF+/, '')
    const data = JSON.parse(raw)
    return {
      chats: Array.isArray(data.chats) ? data.chats : [],
      owner: Array.isArray(data.owner) ? data.owner : [],
      intervalSec: Number(data.intervalSec) > 0 ? Number(data.intervalSec) : 20,
      bridgePort: Number(data.bridgePort) > 0 ? Number(data.bridgePort) : 17888,
      sink: normalizeSink(data.sink, data.bridgePort),
      seen: data.seen && typeof data.seen === 'object' ? data.seen : {},
    }
  } catch {
    return { ...DEFAULTS, bridgePort: 17888, sink: normalizeSink(null, 17888), seen: {} }
  }
}

function writeState(next) {
  fs.mkdirSync(stateDir, { recursive: true })
  const merged = { ...readState(), ...next }
  if (next.sink) merged.sink = normalizeSink(next.sink, merged.bridgePort)
  fs.writeFileSync(stateFile, JSON.stringify(merged, null, 2), 'utf8')
  return merged
}

// 只认「-File …qq-watch.ps1」的进程：命令行里顺口提到这个名字的（比如查状态的
// 诊断脚本自己）不算，否则会把调用方一起杀了——踩过一次。
const FIND_WATCHER =
  "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*-File*qq-watch.ps1*' -and $_.ProcessId -ne $PID } | Select-Object -ExpandProperty ProcessId"

function ps(command) {
  return new Promise((resolve) => {
    execFile(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', command],
      { windowsHide: true, timeout: 25000 },
      (error, stdout) => resolve(String(stdout || '').trim()),
    )
  })
}

async function watcherPids() {
  const out = await ps(FIND_WATCHER)
  return out.split(/\s+/).filter((s) => /^\d+$/.test(s))
}

function startWatcher(intervalSec) {
  // 用 powershell 自己的 Start-Process 拉起（Electron 里直接 spawn 的那个子进程
  // 活不过几秒）。注意整条参数必须是一根字符串、路径自带双引号：
  // 数组形式会被 PowerShell 用空格拼回去，路径里的空格就把 -File 拆断了。
  const bridgePort = readState().bridgePort || 17888
  const line = `-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "${watchScript}" -BridgePort ${bridgePort} -IntervalSec ${intervalSec}`
  return ps(`Start-Process -FilePath 'powershell.exe' -ArgumentList '${line.replace(/'/g, "''")}' -WindowStyle Hidden`)
}

async function restartWatcher(intervalSec) {
  for (const pid of await watcherPids()) {
    await ps(`Stop-Process -Id ${pid} -Force -ErrorAction SilentlyContinue`)
  }
  startWatcher(intervalSec)
}

// ---- 看门狗：投递器死了就拉起来 ----
// 原来靠计划任务每 2 分钟跑一次 powershell，代价是屏幕上闪一下黑框。
// 现在改成读投递器自己写的心跳文件：活着的时候一切都在 Host 里完成，
// 一个进程都不拉；只有心跳停了才会真的去起进程。
const beatFile = path.join(stateDir, 'beat.txt')
const LOG_FILE = path.join(stateDir, 'watch.log')

function beatAgeMs() {
  try {
    return Date.now() - fs.statSync(beatFile).mtimeMs
  } catch {
    return Infinity
  }
}

function logLine(message) {
  const d = new Date()
  const pad = (n) => String(n).padStart(2, '0')
  const stamp = `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`
  try {
    fs.appendFileSync(LOG_FILE, `${stamp} ${message}\n`, 'utf8')
  } catch {}
}

async function ensureWatcher() {
  const intervalSec = readState().intervalSec || 20
  const limit = Math.max(45000, intervalSec * 3000)
  if (beatAgeMs() < limit) return false
  for (const pid of await watcherPids()) {
    await ps(`Stop-Process -Id ${pid} -Force -ErrorAction SilentlyContinue`)
  }
  await startWatcher(intervalSec)
  logLine('看门狗：心跳停了，重新拉起')
  return true
}

function json(res, code, value) {
  const body = JSON.stringify(value)
  res.writeHead(code, {
    'content-type': 'application/json; charset=utf-8',
    'access-control-allow-origin': '*',
    'access-control-allow-headers': 'content-type',
    'access-control-allow-methods': 'GET, POST, OPTIONS',
    'cache-control': 'no-store',
  })
  res.end(body)
}

async function handleConfig(req, res, body) {
  if (req.method === 'OPTIONS') return json(res, 204, {})
  if (req.method === 'GET') {
    const state = readState()
    return json(res, 200, {
      ok: true,
      service: 'dsh-qq-uia',
      chats: state.chats,
      owner: state.owner,
      intervalSec: state.intervalSec,
      sink: state.sink,
      stateFile,
      version: meta.version,
      repo: meta.repo,
      running: (await watcherPids()).length > 0,
    })
  }
  if (req.method !== 'POST') return json(res, 405, { error: '只支持 GET/POST' })
  let input
  try {
    input = JSON.parse(body || '{}')
  } catch {
    return json(res, 400, { error: '不是合法的 JSON' })
  }
  const cur = readState()
  const chats = Array.isArray(input.chats)
    ? input.chats.map((s) => String(s).trim()).filter(Boolean)
    : cur.chats
  const owner = Array.isArray(input.owner)
    ? input.owner.map((s) => String(s).trim()).filter(Boolean)
    : cur.owner
  const intervalSec = Math.min(600, Math.max(5, Number(input.intervalSec) || 20))
  const sink = input.sink ? normalizeSink(input.sink, cur.bridgePort) : cur.sink
  writeState({ chats, owner, intervalSec, sink })
  await restartWatcher(intervalSec)
  return json(res, 200, { ok: true, chats, owner, intervalSec, sink, running: true, restarted: true })
}

export function apply(ctx) {
  ctx.effect(() => ctx.tools.register(qqList))
  ctx.effect(() => ctx.tools.register(qqRead))
  ctx.effect(() => ctx.tools.register(qqSend))
  ctx.effect(() => ctx.tools.register(qqFocus))

  ctx.effect(() => {
    const tick = () => { ensureWatcher().catch(() => {}) }
    const timer = setInterval(tick, 20000)
    if (timer.unref) timer.unref()
    const first = setTimeout(tick, 3000)
    if (first.unref) first.unref()
    return () => {
      clearInterval(timer)
      clearTimeout(first)
    }
  })

  ctx.effect(() => {
    // 端口可能被别人占了（她自己那台机器上就撞过），往后顺延几个再放弃。
    // 设置页也按同一串端口探一遍，谁先答话就用谁。
    let server = null
    const handler = (req, res) => {
      let body = ''
      req.on('data', (chunk) => { body += chunk })
      req.on('end', () => {
        handleConfig(req, res, body).catch((error) => json(res, 500, { error: String(error && error.message || error) }))
      })
    }
    const tryListen = (i) => {
      if (i >= CONFIG_PORTS.length) return
      const s = http.createServer(handler)
      s.once('error', (error) => {
        try { s.close() } catch {}
        if (error && error.code === 'EADDRINUSE') tryListen(i + 1)
      })
      s.listen(CONFIG_PORTS[i], '127.0.0.1')
      server = s
    }
    tryListen(0)
    return () => { try { if (server) server.close() } catch {} }
  })
}
