import test from 'node:test'
import assert from 'node:assert/strict'
import {createNotifyTool} from './index.js'
const args={title:'任务完成', body:'报告已生成'}, caller={agent:{session:{id:'example'}}}
test('notify: only a session may send, and payload is plain bounded text',async()=>{
 let sent=0; const tool=createNotifyTool(async()=>{sent++;return {status:'accepted'}})
 assert.equal((await tool.execute(args,{})).error,'DSH_SESSION_REQUIRED')
 for(const bad of [{...args,title:' '},{...args,body:'a'.repeat(1025)},{...args,url:'file:///tmp'},{...args,title:'bad\nheading'}])assert.equal((await tool.execute(bad,caller)).error,'INVALID_REQUEST')
 assert.equal(sent,0);assert.deepEqual(await tool.execute(args,caller),{status:'accepted'});assert.equal(sent,1)
})
test('no manager capability is reported without starting a service',async()=>{
 const tool=createNotifyTool(undefined,{});assert.equal((await tool.execute(args,caller)).error,'MANAGER_UNAVAILABLE')
})

import { createTurnListener } from './index.js'
test('only committed live top-level turn ends notify, once per turn and session', async () => {
  const sent = [], on = createTurnListener(async payload => { sent.push(payload) })
  const session = {header:{}, firstLiveSeq:10}, fork = {header:{parentSession:'original'}, firstLiveSeq:10}
  const evt = (turn,kind,seq=17) => ({type:'turn/end',seq,data:{turn,reason:{kind,error:{message:'private error'}}}})
  on(session,{...evt(1,'completed'),type:'step/end'}); on(session,evt(1,'completed',9))
  on({header:{origin:'subagent'},firstLiveSeq:0},evt(1,'completed'))
  on(session,evt(1,'completed')); on(session,evt(1,'completed')); on(fork,evt(1,'completed'))
  on(session,evt(2,'aborted')); on(session,evt(3,'interrupted')); on(session,evt(4,'forked'))
  on(session,evt(5,'error')); on(session,evt(6,'max-tokens')); on(session,evt(7,'blocked'))
  await new Promise(resolve=>setImmediate(resolve))
  assert.deepEqual(sent.map(x=>x.body),['DSH 已完成本轮回复','DSH 已完成本轮回复','DSH 本轮执行失败','DSH 本轮达到输出上限','DSH 本轮未能继续'])
  assert.ok(sent.every(x=>x.title==='Safarier AI' && Object.keys(x).length===2))
})
test('delivery failure never rejects the DSH event or retries the turn',async()=>{
  let calls=0;const on=createTurnListener(async()=>{calls++;throw Error('offline')})
  const session={header:{},firstLiveSeq:0},event={type:'turn/end',seq:12,data:{turn:1,reason:{kind:'completed'}}}
  assert.equal(on(session,event),undefined);on(session,event)
  await new Promise(resolve=>setImmediate(resolve));assert.equal(calls,1)
})

test('registered notify exposes a model-facing object schema, not DSH authoring shorthand',async()=>{
 const {apply}=await import('./index.js'); let registered
 apply({effect: fn=>fn(), tools:{register:tool=>{registered=tool}},on:()=>{}})
 assert.equal(registered.name,'notify')
 assert.deepEqual(registered.parameters,{
   type:'object',properties:{title:{type:'string'},body:{type:'string'}},
   required:['title','body'],additionalProperties:false,
 })
})
