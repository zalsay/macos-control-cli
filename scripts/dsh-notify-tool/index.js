import {createConnection} from 'node:net'
export const name = "safarier-dsh-notify-tool"
export const inject = ["tools"]
const fail = error => ({status:'error', error})
const valid = (text, bytes) => typeof text === 'string' && !!text.trim() && Buffer.byteLength(text) <= bytes && !/\p{Cc}/u.test(text)
const errors = new Set(['NOTIFICATIONS_DISABLED','PERMISSION_DENIED','INVALID_REQUEST','RATE_LIMITED','DELIVERY_FAILED'])
export function exchange({title, body}, env, signal) {
  const path = env.SAFARIER_NOTIFY_SOCKET, capability = env.SAFARIER_NOTIFY_CAPABILITY
  if (!path || !capability) return Promise.resolve(fail('MANAGER_UNAVAILABLE'))
  return new Promise(resolve => {
    const socket = createConnection({path, signal}); let reply = '', submitted = false
    const finish = result => {clearTimeout(timer); socket.destroy(); resolve(result)}
    const unavailable = () => finish(fail(submitted ? 'RESULT_UNKNOWN' : 'MANAGER_UNAVAILABLE'))
    const timer = setTimeout(unavailable, 5000)
    socket.on('error', unavailable).on('close', unavailable)
    socket.once('connect', () => {
      const json = Buffer.from(JSON.stringify({capability,title,body})), prefix = Buffer.alloc(4)
      prefix.writeUInt32BE(json.length); submitted = true; socket.write(Buffer.concat([prefix,json]))
    })
    socket.setEncoding('utf8').on('data', chunk => {
      reply += chunk
      if (reply.length > 64) return unavailable()
      if (!reply.endsWith('\n')) return
      const code=reply.slice(0,-1)
      finish(code === 'ACCEPTED' ? {status:'accepted'} : fail(errors.has(code) ? code : 'RESULT_UNKNOWN'))
    })
  })
}
export function createNotifyTool(send = exchange, env = process.env) {
  return {name:'notify', description:'Send a plain-text macOS notification through Safarier AI when requested or useful for human attention. Never include credentials or sensitive data. Accepted means submitted to macOS, not necessarily displayed. Do not retry unknown results.',
    // tools.register takes a compiled JSON Schema, not defineTool's authoring shorthand.
    parameters:{type:'object',properties:{title:{type:'string'},body:{type:'string'}},
      required:['title','body'],additionalProperties:false},
    output:{schema:{type:'object',additionalProperties:true},render:(_args,result)=>[{type:'text',text:JSON.stringify(result)}]},
    async execute(args,exec) {
      if (!exec?.agent?.session?.id) return fail('DSH_SESSION_REQUIRED')
      if (!args || Object.keys(args).length !== 2 || !valid(args.title,128) || !valid(args.body,1024)) return fail('INVALID_REQUEST')
      if (exec.signal?.aborted) return fail('CANCELLED')
      return send(args,env,exec.signal)
    }}
}
// Live session/event is emitted after append; turn-stopping can still be followed by another step.
const turnMessages = new Map([
  ['completed', 'DSH 已完成本轮回复'], ['error', 'DSH 本轮执行失败'],
  ['blocked', 'DSH 本轮未能继续'], ['max-tokens', 'DSH 本轮达到输出上限'],
])
export function createTurnListener(send = payload => exchange(payload, process.env)) {
  const lastTurn = new WeakMap()
  return (session, event) => {
    if (event?.type !== 'turn/end' || !session?.header || session.header.origin === 'subagent' ||
        !Number.isSafeInteger(event.seq) || !Number.isSafeInteger(session.firstLiveSeq) || event.seq < session.firstLiveSeq) return
    const turn = event.data?.turn, body = turnMessages.get(event.data?.reason?.kind)
    if (!body || !Number.isSafeInteger(turn) || turn < 0 || turn <= (lastTurn.get(session) ?? -1)) return
    lastTurn.set(session, turn)
    // Never block the session observer, retry an uncertain result, or forward conversation/error text.
    void Promise.resolve().then(() => send({title:'Safarier AI', body})).catch(() => {})
  }
}
export function apply(ctx) {
  ctx.effect(()=>ctx.tools.register(createNotifyTool()))
  ctx.on('session/event', createTurnListener())
}
