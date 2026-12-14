import Foundation
@main struct Smoke {
 @MainActor static func main() async throws {
   let bridge = try DshNotificationBridge { title, body in title == "test" && body == "body" ? "ACCEPTED" : "INVALID_REQUEST" }
   defer {bridge.stop()}; var env = ProcessInfo.processInfo.environment; bridge.configure(&env)
   try await Task.sleep(nanoseconds: 200_000_000)
   let p = Process(); p.executableURL = URL(fileURLWithPath:"/usr/bin/env"); p.arguments=["node","--input-type=module","-e", "import {exchange} from './scripts/dsh-notify-tool/index.js';import assert from 'node:assert/strict';assert.deepEqual(await exchange({title:'test',body:'body'},process.env),{status:'accepted'});assert.equal((await exchange({title:'test',body:'body'},{...process.env,SAFARIER_NOTIFY_CAPABILITY:'fake'})).status,'error'); console.log('PASS: native bridge accepts valid capability and rejects wrong capability')"]
   p.environment=env; try p.run();while p.isRunning {try await Task.sleep(nanoseconds:50_000_000)};exit(p.terminationStatus)
 }
}
