import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The folder that holds the saved cost scans.
package enum CostUsageCacheLocation {
    private static let isolatedRoot = TestFixtureScratch.root
        .appendingPathComponent("cost-cache-tests-\(UUID().uuidString)", isDirectory: true)

    package static func defaultRoot(fileManager: FileManager = .default) -> URL {
        // Cost scans in tests reach this without naming a folder; they must not fill or clear the app's own cache.
        if TestProcessSafety.isRunningUnderTests() {
            return self.isolatedRoot
        }
        return fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent(JonesStateRoot.path("CodexBar"), isDirectory: true) // JONES(trial-identity)
    }
}

extension CostUsageFetcher {
    /// Tests that name no client get one that never downloads the live price list.
    static var defaultModelsDevClient: ModelsDevClient {
        guard TestProcessSafety.isRunningUnderTests() else { return ModelsDevClient() }
        return ModelsDevClient(transport: OfflineModelsDevTransport())
    }
}

struct OfflineModelsDevTransport: ModelsDevHTTPTransport {
    func data(for _: URLRequest) async throws -> (Data, URLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}
