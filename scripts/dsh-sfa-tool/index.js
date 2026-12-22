import { execFile } from 'node:child_process'
import { homedir } from 'node:os'
import { join } from 'node:path'

export const name = 'safarier-dsh-sfa-tool'
export const inject = ['tools']

const UUID = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
const uuid = v => typeof v === 'string' && UUID.test(v)
const fail = error => ({ status: 'error', error })
const coordinates = ['frame', 'x', 'y']
const coordinateOps = ['move', 'mouseDown', 'mouseUp', 'click', 'scroll']
const diagnostics = ['status', 'capabilities']
const authorizationErrors = Object.freeze({
  consent_required: 'CONSENT_REQUIRED',
  not_permitted: 'APPLE_EVENTS_NOT_PERMITTED',
  target_changed: 'TARGET_CHANGED',
  unavailable: 'UNAVAILABLE',
})
const operations = {
  status: [], capabilities: [], authorize: [], connect: [], release: [], disconnect: [], cancel: [],
  state: [], observe: [], navigate: ['url'], 'click-target': ['target'],
  'select-file': ['paths'], move: coordinates, mouseDown: coordinates, mouseUp: coordinates,
  click: [...coordinates, 'count', 'waitNavigation'],
  scroll: [...coordinates, 'deltaY'],
  press: ['frame', 'key', 'shift', 'waitNavigation'], back: ['frame'], type: ['frame', 'text'],
}

// Validate the tool's argument shape and construct literal argv. SFA, not
// DSH, decides whether an input, profile, or connection is usable.
const argvValue = v => typeof v === 'string' && !v.startsWith('--') && !v.includes('\0')

function operationArgs(args) {
  if (!args || typeof args.operation !== 'string' || !Object.hasOwn(operations, args.operation)) return null
  const { operation: op, url, target, frame, x, y, key, text, paths, count, shift, waitNavigation } = args
  const id = diagnostics.includes(op) || op === 'authorize' ? null : op === 'connect' ? 'profile' : 'connection'
  const fields = ['operation', ...operations[op]]
  if (id) fields.push(id)
  if ((id && !uuid(args[id])) || Object.keys(args).some(k => !fields.includes(k))) return null

  const argv = op === 'authorize' ? ['authorize', '--request'] : ['control', op]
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
  if (op === 'scroll') {
    if (!Number.isSafeInteger(args.deltaY)) return null
    argv.push('--delta-y', String(args.deltaY))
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

const batchCommand = ['control', 'batch', '--json-stdin']
const maxBatchSteps = 16
const maxBatchBytes = 65_536

function batchInput(args) {
  if (Object.keys(args).some(key => !['operation', 'profile', 'connection', 'steps', 'stopOnError'].includes(key)) ||
      (args.profile !== undefined && !uuid(args.profile)) || (args.connection !== undefined && !uuid(args.connection)) ||
      (args.stopOnError !== undefined && typeof args.stopOnError !== 'boolean') ||
      !Array.isArray(args.steps) || args.steps.length < 1 || args.steps.length > maxBatchSteps) return null
  // Swift validates every step and owns sequencing, delays and references.
  const input = JSON.stringify(args)
  return Buffer.byteLength(input, 'utf8') <= maxBatchBytes ? input : null
}

function nativeCLI(argv, { signal, stdin } = {}) {
  const bin = join(homedir(), '.local', 'bin', 'sfa')
  return new Promise(resolve => {
    let result = { code: null, stdout: '' }
    // Batches have per-command deadlines and bounded delays. Explicit consent
    // may wait for a person. Both still observe the DSH cancellation signal.
    const timeout = argv[0] === 'authorize' || argv[1] === 'batch' ? 0 : 90000
    const child = execFile(bin, argv, { signal, timeout, maxBuffer: 2 ** 21 }, (error, stdout) => {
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

function authorizationReply({ code, stdout } = {}) {
  try {
    const receipt = JSON.parse(stdout)
    if (!receipt || typeof receipt.statusDescription !== 'string' || receipt.businessEventSent !== false ||
        (receipt.osStatus !== null && !Number.isInteger(receipt.osStatus))) return fail('INDETERMINATE_RESULT')
    if (receipt.status === 'allowed' && code === 0 && receipt.osStatus === 0) return { status: 'ok', authorization: receipt }
    if (code === 1 && typeof receipt.status === 'string' && Object.hasOwn(authorizationErrors, receipt.status)) {
      return { status: 'error', error: authorizationErrors[receipt.status], authorization: receipt }
    }
  } catch { /* A missing or malformed authorization receipt is indeterminate. */ }
  return fail('INDETERMINATE_RESULT')
}

function batchReply(native, steps) {
  const r = controlReply(native)
  if (r.batch !== true || !Array.isArray(r.steps) || r.steps.length > steps.length ||
      (r.status === 'ok' && r.steps.length !== steps.length) ||
      !r.steps.every((step, index) => step && step.index === index && step.operation === steps[index]?.operation &&
        step.waitMs === (steps[index].waitMs ?? 0) && ['ok', 'error'].includes(step.result?.status))) {
    return fail('INDETERMINATE_RESULT')
  }
  const failures = r.steps.flatMap((step, index) => step.result.status === 'error' ? [index] : [])
  if (!Array.isArray(r.failedSteps) || r.failedSteps.length !== failures.length ||
      !failures.every((step, index) => r.failedSteps[index] === step) || r.failedStep !== failures[0] ||
      (r.status === 'ok' && (failures.length !== 0 || r.error !== undefined)) ||
      (r.status === 'error' && failures.length === 0 && (r.steps.length !== 0 || r.error !== 'INVALID_REQUEST'))) {
    return fail('INDETERMINATE_RESULT')
  }
  return r
}

const commandFields = {
  profile: { type: 'string', description: 'UUID of a running Profile for connect' },
  connection: { type: 'string', description: 'Native connection UUID; can seed a batch with an existing connection' },
  url: { type: 'string' }, target: { type: 'string' }, frame: { type: 'string' },
  x: { type: 'number' }, y: { type: 'number' }, key: { type: 'string' }, text: { type: 'string' },
  paths: { type: 'array', items: { type: 'string' }, description: 'For select-file: 1–20 absolute paths on the Mac' },
  count: { type: 'integer', description: 'Optional click count (1 or 2)' },
  deltaY: { type: 'integer', description: 'Vertical scroll in pixels at x,y. Negative scrolls down, positive up. Use 1–1000 in magnitude.' },
  shift: { type: 'boolean', description: 'For press: hold Shift with a supported key' },
  waitNavigation: { type: 'boolean', description: 'Compatibility flag for a single click or Enter; does not verify navigation' },
}
const parameters = {
  type: 'object', required: ['operation'], additionalProperties: false,
  properties: {
    ...commandFields,
    operation: { type: 'string', enum: [...Object.keys(operations), 'batch'] },
    steps: { type: 'array', description: 'For batch: 1–16 ordered SFA operations', items: {
      type: 'object', required: ['operation'], additionalProperties: false,
      properties: {
        ...commandFields,
        operation: { type: 'string', enum: Object.keys(operations) },
        connection: { type: 'string', description: 'Defaults to the current batch connection; $last.connection reads the preceding successful reply' },
        frame: { type: 'string', description: 'Frame UUID or $last.frame from the preceding successful observe on this connection' },
        waitMs: { type: 'integer', description: '0–60000 ms after this step and before the next one; not a page-readiness check' },
      },
    } },
    stopOnError: { type: 'boolean', description: 'For batch: defaults to true; false can continue after a definite refusal only' },
  },
}

export function createSfaTool({ run = nativeCLI } = {}) {
  return {
    name: 'sfa',
    description: 'Forward one native Safarier control command or execute an ordered JSON batch with per-step waitMs. Call authorize (including in a batch) only at the user\'s explicit request. It asks macOS for Apple Events consent; connect never requests consent implicitly. Connect to a running profile by UUID and pass the returned connection UUID to browser operations. Status, capabilities and authorize need neither UUID. To supply files to an open chooser, use select-file with paths on the Mac. Release keeps the browser open. The tool does not launch or stop browsers, remember connections, or retry.',
    parameters,
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value) }],
    },
    async execute(args, exec) {
      const signal = exec?.signal
      if (signal?.aborted) return fail('CANCELLED')
      try {
        if (args?.operation === 'batch') {
          const stdin = batchInput(args)
          if (stdin === null) return fail('INVALID_REQUEST')
          return batchReply(await run([...batchCommand], { signal, stdin }), args.steps)
        }
        const argv = operationArgs(args)
        if (!argv) return fail('INVALID_REQUEST')
        if (argv[0] === 'authorize') return authorizationReply(await run(argv, { signal }))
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
