import Foundation

extension CostUsageStore {
    /// A linked session can live on another disk than the folder that lists it. One file whose stored identity is
    /// still current vouches for its disk; a few misses mean the disk really has a new device number.
    struct LinkedCodexDevices {
        private static let maximumMisses = 8
        private var confirmed: Set<String> = []
        private var misses: [String: Int] = [:]

        mutating func confirms(
            _ file: CostUsageStoreFile,
            currentIdentity: (String) -> String? = {
                CostUsageScanner.codexFileMetadata(fileURL: URL(fileURLWithPath: $0)).fileId
            }) -> Bool
        {
            guard let device = CostUsageStore.device(from: file.scanState.fileIdentity) else { return false }
            if self.confirmed.contains(device) { return true }
            guard self.misses[device, default: 0] < Self.maximumMisses else { return false }
            guard currentIdentity(file.path) == file.scanState.fileIdentity else {
                self.misses[device, default: 0] += 1
                return false
            }
            self.confirmed.insert(device)
            return true
        }
    }
}
