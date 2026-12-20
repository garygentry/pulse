import Foundation
import GlanceCore
import GlanceWidgetsUI
import OSLog
import PulseKit

/// `PulseClient`-backed overview fetcher. The client is built the way the app's connection store builds one
/// (`PulseClient(baseURL:transport:)`, with the client's own ephemeral session and system trust). No credential and
/// no device header are sent. The request races `GlanceTiming.widgetFetchTimeout`.
struct PulseWidgetFetcher: WidgetFetching {
    private static let log = Logger.pulse(.glance)

    /// The overall deadline; `GlanceTiming.widgetFetchTimeout` outside tests.
    var timeout: Duration = GlanceTiming.widgetFetchTimeout

    func overview(for server: MirroredServer, mirror: GroupMirror) async -> Result<OverviewSnapshotV2, GlanceFetchError> {
        let started = ContinuousClock.now
        Self.log.info("glance.widget.fetch.started server=\(server.id.description, privacy: .public)")
        let client = PulseClient(baseURL: server.baseURL, transport: Self.transport(for: mirror))
        let result = await Self.race(client: client, timeout: timeout)
        let elapsed = started.duration(to: .now).components
        let ms = Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
        Self.log.info("""
            glance.widget.fetch.finished outcome=\(Self.outcomeName(result), privacy: .public) \
            ms=\(ms, privacy: .public)
            """)
        return result
    }

    /// Release: HTTPS only. DEBUG: HTTPS plus exactly the loopback endpoints of the mirror's mock servers. A URL the
    /// policy refuses fails as unreachable inside `PulseClient`, without touching the network.
    static func transport(for mirror: GroupMirror) -> TransportPolicy {
        #if DEBUG
        if let mocks = mirror.debugTransport?.mockBaseURLs, !mocks.isEmpty {
            let endpoints = Set(mocks.compactMap { url -> DebugTransportAllowance.LoopbackEndpoint? in
                guard let host = url.host(), let port = url.port else { return nil }
                return DebugTransportAllowance.LoopbackEndpoint(host: host, port: port)
            })
            return .debug(DebugTransportAllowance(loopbackEndpoints: endpoints))
        }
        #endif
        return .httpsOnly
    }

    /// The overview call against a sleeping deadline. The loser is cancelled; expiry is `.timeout`.
    private static func race(client: PulseClient, timeout: Duration) async
        -> Result<OverviewSnapshotV2, GlanceFetchError> {
        await withTaskGroup(of: Result<OverviewSnapshotV2, GlanceFetchError>?.self) { group in
            group.addTask {
                do throws(PulseError) {
                    return .success(try await client.overview())
                } catch {
                    return .failure(GlanceFetchError(error))
                }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return Task.isCancelled ? nil : .failure(.timeout)
            }
            var answer: Result<OverviewSnapshotV2, GlanceFetchError> = .failure(.timeout)
            for await value in group {
                if let value {
                    answer = value
                    break
                }
            }
            group.cancelAll()
            return answer
        }
    }

    private static func outcomeName(_ result: Result<OverviewSnapshotV2, GlanceFetchError>) -> String {
        switch result {
        case .success: "ok"
        case .failure(let error): "\(error)"
        }
    }
}
