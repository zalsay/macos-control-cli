import assert from 'node:assert/strict'
import test from 'node:test'
import { apply, createSfaTool, inject } from './index.js'

const profile = '01234567-89ab-cdef-0123-456789abcdef'
const requestID = '21234567-89ab-cdef-0123-456789abcdef'
const connection = '31234567-89ab-cdef-0123-456789abcdef'
const newConnection = '41234567-89ab-cdef-0123-456789abcdef'
const frame = '51234567-89ab-cdef-0123-456789abcdef'
const success = (extra = {}) => ({ version: 1, requestID, status: 'ok', ...extra })
const failure = error => ({ version: 1, requestID, status: 'error', error })
const reply = payload => ({ code: payload.status === 'ok' ? 0 : 1, stdout: JSON.stringify(payload) })

const connect = { operation: 'connect', profile: profile.toUpperCase() }
const connectArgv = ['control', 'connect', '--profile', connect.profile]
const session = (operation, extra) => ({ operation, connection, ...extra })

function fixture(run) {
  const calls = []
  const tool = createSfaTool({ run: (argv, opts) => {
    calls.push([argv, opts])
    return run(argv, calls.length)
  } })
  return { calls, call: tool.execute }
}

test('every connect reaches SFA, including concurrent and repeated calls', async () => {
  let finish
  const busy = { ...failure('SESSION_BUSY'), detail: { retryable: true } }
  const { calls, call } = fixture((_argv, n) => n === 1
    ? new Promise(resolve => { finish = resolve })
    : reply(n === 2 ? busy : success({ connection: newConnection })))
  const first = call(connect, { agent: { session: { id: 'A' } } })
  const second = call(connect, { agent: { session: { id: 'B' } } })
  assert.deepEqual(await second, busy)
  finish(reply(success({ connection })))
  assert.deepEqual(await first, success({ connection }))
  assert.deepEqual(await call(connect), success({ connection: newConnection }))
  assert.deepEqual(calls.map(([argv]) => argv), [connectArgv, connectArgv, connectArgv])
})

test('regression: RUNNER_EXITED then SESSION_EXPIRED never blocks a new connect', async () => {
  const results = [
    success({ connection }), failure('RUNNER_EXITED'), failure('SESSION_EXPIRED'),
    success({ connection: newConnection }),
  ]
  const { calls, call } = fixture((_argv, n) => reply(results[n - 1]))
  const inputs = [connect, session('observe'), session('release'), connect]
  for (const [i, input] of inputs.entries()) assert.deepEqual(await call(input), results[i])
  assert.deepEqual(calls.map(([argv]) => argv), [
    connectArgv, ['control', 'observe', '--connection', connection],
    ['control', 'release', '--connection', connection], connectArgv,
  ])
})

test('native refusals and release receipts are not rewritten, and connect never launches', async () => {
  const results = [
    failure('RUNNER_EXITED'), failure('PROFILE_ALREADY_RUNNING'), failure('RECOVERY_REQUIRED'),
    success({ controlReleased: { browserRetained: true } }),
  ]
  const { calls, call } = fixture((_argv, n) => reply(results[n - 1]))
  for (const expected of results.slice(0, 3)) assert.deepEqual(await call(connect), expected)
  assert.deepEqual(await call(session('release')), results[3])
  assert.equal(calls.length, 4)
  assert.ok(calls.every(([argv]) => argv[0] === 'control'))
})

test('missing or malformed replies only affect the current call and are not retried', async () => {
  const f = fixture((_argv, n) => {
    if (n === 1) return { code: 1, stdout: '{"partial":' }
    if (n === 2) throw Error('transport failed')
    return reply(success({ connection }))
  })
  assert.deepEqual(await f.call(session('release')), { status: 'error', error: 'INDETERMINATE_RESULT' })
  assert.equal(f.calls.length, 1)
  assert.equal((await f.call(connect)).error, 'INDETERMINATE_RESULT')
  assert.equal(f.calls.length, 2)
  assert.equal((await f.call(connect)).connection, connection)
  assert.equal(f.calls.length, 3)
})

test('forwards a caller-supplied connection without a prior connect and uses stdin for type', async () => {
  const { calls, call } = fixture(() => reply(success()))
  const text = '你好\n--app /not-an-option'
  const { signal } = new AbortController()
  await call(session('type', { frame, text, connection: newConnection }), { signal })
  assert.deepEqual(calls, [[
    ['control', 'type', '--connection', newConnection, '--frame', frame, '--text-stdin'],
    { signal, stdin: text },
  ]])
})

test('maps native arguments without modifying their values', async () => {
  const { calls, call } = fixture(() => reply(success()))
  const examples = [
    ['state', {}, []],
    ['navigate', { url: 'https://example.org/?a=b&x=y' }, ['--url', 'https://example.org/?a=b&x=y']],
    ['click-target', { target: '允许 登录' }, ['--target', '允许 登录']],
    ['click', { frame, x: 5.5, y: 0 }, ['--frame', frame, '--x', '5.5', '--y', '0']],
    ['press', { frame, key: 'Enter' }, ['--frame', frame, '--key', 'Enter']],
  ]
  for (const [op, input, args] of examples) {
    assert.deepEqual(await call(session(op, input)), success())
    assert.deepEqual(calls.at(-1)[0], ['control', op, '--connection', connection, ...args])
  }
})

test('covers the browser control and read-only diagnostic command surface', async () => {
  const t = createSfaTool()
  assert.deepEqual([...t.parameters.operation.enum].sort(), [
    'back', 'cancel', 'capabilities', 'click', 'click-target', 'connect', 'disconnect',
    'mouseDown', 'mouseUp', 'move', 'navigate', 'observe', 'press', 'release',
    'select-file', 'state', 'status', 'type',
  ].sort())
  const { calls, call } = fixture(() => reply(success()))
  for (const operation of ['status', 'capabilities']) {
    assert.deepEqual(await call({ operation }), success())
    assert.deepEqual(calls.at(-1)[0], ['control', operation])
  }
  const examples = [
    ['cancel', {}, []],
    ['disconnect', {}, []],
    ['back', { frame }, ['--frame', frame]],
    ...['move', 'mouseDown', 'mouseUp'].map(op => [op, { frame, x: 5.5, y: 0 }, ['--frame', frame, '--x', '5.5', '--y', '0']]),
    ['click', { frame, x: 1, y: 2, count: 2 }, ['--frame', frame, '--x', '1', '--y', '2', '--count', '2']],
    ['click', { frame, x: 1, y: 2, waitNavigation: true }, ['--frame', frame, '--x', '1', '--y', '2', '--wait-navigation']],
    ['press', { frame, key: 'Tab', shift: true }, ['--frame', frame, '--key', 'Tab', '--shift']],
    ['press', { frame, key: 'Enter', waitNavigation: true }, ['--frame', frame, '--key', 'Enter', '--wait-navigation']],
    ['press', { frame, key: 'Enter', waitNavigation: false, shift: false }, ['--frame', frame, '--key', 'Enter']],
  ]
  for (const [op, input, argv] of examples) {
    assert.deepEqual(await call(session(op, input)), success())
    assert.deepEqual(calls.at(-1)[0], ['control', op, '--connection', connection, ...argv])
  }
})

test('select-file forwards one or more absolute Mac paths as literal repeated arguments', async () => {
  const native = failure('INVALID_REQUEST')
  const { calls, call } = fixture(() => reply(native))
  const first = '/tmp/EP43 成片.mp4'
  const second = '/tmp/a & b/封面.jpg'
  assert.deepEqual(await call(session('select-file', { paths: [first] })), native)
  assert.deepEqual(await call(session('select-file', { paths: [first, second] })), native)
  assert.deepEqual(calls.map(([argv]) => argv), [
    ['control', 'select-file', '--connection', connection, '--path', first],
    ['control', 'select-file', '--connection', connection, '--path', first, '--path', second],
  ])
})

test('rejects malformed tool calls, flag injection and pre-cancelled calls without invoking SFA', async () => {
  const { calls, call } = fixture(() => reply(success()))
  for (const input of [
    { ...connect, owner: 'A' }, { ...connect, startIfNeeded: true }, { ...connect, connection },
    { ...connect, operation: ['connect'] }, { operation: 'observe', profile },
    session('click-target', { target: '--runtime' }),
    session('navigate', { url: 'embedded\0null' }),
    session('click', { frame, x: NaN, y: 1 }),
    session('stop'), { ...connect, operation: 'launch' },
    { operation: 'authorization-request' }, { operation: 'daemon' }, { operation: 'status', connection },
    session('select-file'), session('select-file', { paths: '/tmp/a.mp4' }),
    session('select-file', { paths: [] }), session('select-file', { paths: Array(21).fill('/tmp/a.mp4') }),
    session('select-file', { paths: ['relative.mp4'] }), session('select-file', { paths: ['--runtime'] }),
    session('select-file', { paths: ['/tmp/has\0null.mp4'] }),
    session('click', { frame, x: 0, y: 1, count: '2' }),
    session('press', { frame, key: 'Enter', shift: 'true' }),
    session('press', { frame, key: 'Enter', waitNavigation: 1 }),
  ]) {
    assert.equal((await call(input)).error, 'INVALID_REQUEST')
  }
  const controller = new AbortController()
  controller.abort()
  assert.equal((await call(connect, { signal: controller.signal })).error, 'CANCELLED')
  assert.equal(calls.length, 0)
})

test('registers the sfa tool with caller-supplied profile and connection fields', () => {
  let registered
  apply({ effect: cb => cb(), tools: { register: tool => { registered = tool } } })
  assert.deepEqual(inject, ['tools'])
  assert.equal(registered.name, 'sfa')
  assert.ok(registered.parameters.profile)
  assert.ok(registered.parameters.connection)
  assert.equal(registered.parameters.paths.type, 'array')
  assert.equal(registered.parameters.paths.items.type, 'string')
  assert.equal(registered.parameters.startIfNeeded, undefined)
})
