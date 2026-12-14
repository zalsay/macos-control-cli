import Foundation
import SafarierCore
@main struct ReleaseDispatchRegression {
    enum Failure: Error { case closedBeforeDrain, notClosedAfterDrain, unconfirmed, expectedRejection }
    static func main() async throws {
        let client = AutomationRunnerClient(), receipt = ControlReleaseReceipt()
        _ = try await client.takeValidatedReleasedOwner(matching: receipt)
        let endpoint: any AutomationManagerEndpoint = client
        _ = try await endpoint.takeReleasedOwner(matching: receipt)
        let root = RegisteredRunnerChannel {
            let closed = await client.closedBorrowed
            guard closed == 0 else { throw Failure.closedBeforeDrain }
        }
        let registered: any AutomationManagerEndpoint = RegisteredManagerEndpoint(client: client, registered: root, epoch: UUID())
        try await registered.finishRegisteredRelease(matching: receipt)
        do {
            try await registered.finishRegisteredRelease(matching: receipt)
            fatalError("finished registered endpoint must reject a repeat")
        } catch {}
        do {
            _ = try await registered.takeReleasedOwner(matching: receipt)
            fatalError("registered browser must not grant ownership")
        } catch {}
        let finalized = await client.closedBorrowed
        guard finalized == 1 else { throw Failure.notClosedAfterDrain }
        let failedClient = AutomationRunnerClient()
        let failedRoot = RegisteredRunnerChannel { throw Failure.unconfirmed }
        let pending = RegisteredManagerEndpoint(client: failedClient, registered: failedRoot, epoch: UUID())
        do {
            try await pending.finishRegisteredRelease(matching: receipt)
            throw Failure.expectedRejection
        } catch Failure.unconfirmed {}
        let failedClosed = await failedClient.closedBorrowed
        guard failedClosed == 1 else { throw Failure.notClosedAfterDrain }
        let transfers = await client.transfers, borrowedReleases = await client.borrowedReleases, drains = await root.drains
        precondition(transfers == 2 && borrowedReleases == 1 && drains == 1)
        print("PASS: owned release transfers its child; registered release waits for a confirmed drain before closing; unconfirmed drain fails; repeat rejected")
    }
}
