import { execFile } from 'node:child_process'
import { homedir } from 'node:os'
import { join } from 'node:path'

export const name = 'safarier-dsh-sfa-tool'
export const inject = ['tools']

const UUID = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
const uuid = v => typeof v === 'string' && UUID.test(v)
const fail = error => ({ status: 'error', error })
const coordinates = ['frame', 'x', 'y']
const coordinateOps = ['move', 'mouseDown', 'mouseUp', 'click']
const diagnostics = ['status', 'capabilities']
const operations = {
  status: [], capabilities: [], connect: [], release: [], disconnect: [], cancel: [],
  state: [], observe: [], navigate: ['url'], 'click-target': ['target'],
  'select-file': ['paths'], move: coordinates, mouseDown: coordinates, mouseUp: coordinates,
  click: [...coordinates, 'count', 'waitNavigation'],
  press: ['frame', 'key', 'shift', 'waitNavigation'], back: ['frame'], type: ['frame', 'text'],
}

// Validate the tool's argument shape and construct literal argv. SFA, not
// DSH, decides whether an input, profile, or connection is usable.
const argvValue = v => typeof v === 'string' && !v.startsWith('--') && !v.includes('\0')

function operationArgs(args) {
  if (!args || typeof args.operation !== 'string' || !Object.hasOwn(operations, args.operation)) return null
  const { operation: op, url, target, frame, x, y, key, text, paths, count, shift, waitNavigation } = args
  const id = diagnostics.includes(op) ? null : op === 'connect' ? 'profile' : 'connection'
  const fields = ['operation', ...operations[op]]
  if (id) fields.push(id)
  if ((id && !uuid(args[id])) || Object.keys(args).some(k => !fields.includes(k))) return null

  const argv = ['control', op]
  if (id) argv.push('--' + id, args[id])
  if (op === 'navigate') {
    if (!argvValue(url)) return null
    argv.push('--url', url)
  }
  if (op === 'click-target') {
    if (!argvValue(target)) return null
    argv.push('--target', target)
  }
  if (op === 'select-file') {
    if (!Array.isArray(paths) || paths.length < 1 || paths.length > 20) return null
    for (const path of paths) {
      if (!argvValue(path) || !path.startsWith('/')) return null
      argv.push('--path', path)
    }
  }
  if (operations[op].includes('frame')) {
    if (!uuid(frame)) return null
    argv.push('--frame', frame)
  }
  if (coordinateOps.includes(op)) {
    if (![x, y].every(Number.isFinite)) return null
    argv.push('--x', String(x), '--y', String(y))
  }
  if (op === 'click' && count !== undefined) {
    if (!Number.isSafeInteger(count)) return null
    argv.push('--count', String(count))
  }
  if (op === 'press') {
    if (!argvValue(key)) return null
    argv.push('--key', key)
    if (shift !== undefined && typeof shift !== 'boolean') return null
    if (shift) argv.push('--shift')
  }
  if (waitNavigation !== undefined && typeof waitNavigation !== 'boolean') return null
  if (waitNavigation) argv.push('--wait-navigation')
  if (op === 'type') {
    if (typeof text !== 'string') return null
    argv.push('--text-stdin')
  }
  return argv
}

function nativeCLI(argv, { signal, stdin } = {}) {
  const bin = join(homedir(), '.local', 'bin', 'sfa')
  return new Promise(resolve => {
    let result = { code: null, stdout: '' }
    const child = execFile(bin, argv, { signal, timeout: 90000, maxBuffer: 2 ** 21 }, (error, stdout) => {
      if (!error) result = { code: 0, stdout }
      else if (Number.isInteger(error.code) && !error.killed) result = { code: error.code, stdout }
    })
    child.once('close', () => resolve(result))
    child.stdin?.on('error', () => {})
    child.stdin?.end(stdin)
  })
}

function controlReply({ code, stdout } = {}) {
  try {
    const r = JSON.parse(stdout)
    if (r.version === 1 && uuid(r.requestID)) {
      if (code === 0 && r.status === 'ok') return r
      if (code === 1 && r.status === 'error' && typeof r.error === 'string') return r
    }
  } catch { /* A missing or truncated reply is not proof of refusal. */ }
  return fail('INDETERMINATE_RESULT')
}

export function createSfaTool({ run = nativeCLI } = {}) {
  return {
    name: 'sfa',
    description: 'Forward one native Safarier control command. Connect to a running profile by UUID and pass the returned connection UUID to browser operations. Status and capabilities need neither UUID. To supply files to an open chooser, use select-file with paths on the Mac. Release keeps the browser open. The tool does not launch or stop browsers, remember connections, or retry.',
    parameters: {
      operation: { type: 'string', enum: Object.keys(operations), required: true },
      profile: { type: 'string', description: 'Profile UUID; required for connect only' },
      connection: { type: 'string', description: 'Native connection UUID returned by connect; required except for connect, status and capabilities' },
      url: { type: 'string' }, target: { type: 'string' }, frame: { type: 'string' },
      x: { type: 'number' }, y: { type: 'number' }, key: { type: 'string' }, text: { type: 'string' },
      paths: { type: 'array', items: { type: 'string' }, description: 'For select-file: 1–20 absolute paths on the Mac, for the currently open browser file chooser' },
      count: { type: 'integer', description: 'Optional click count (1 or 2)' },
      shift: { type: 'boolean', description: 'For press: hold Shift with a supported key' },
      waitNavigation: { type: 'boolean', description: 'Native compatibility flag for a single click or Enter; does not verify navigation' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value) }],
    },
    async execute(args, exec) {
      const argv = operationArgs(args)
      if (!argv) return fail('INVALID_REQUEST')
      const signal = exec?.signal
      if (signal?.aborted) return fail('CANCELLED')
      try {
        return controlReply(await run(argv, { signal, stdin: args.text }))
      } catch {
        return fail('INDETERMINATE_RESULT')
      }
    },
  }
}

export function apply(ctx) {
  ctx.effect(() => ctx.tools.register(createSfaTool()))
}
