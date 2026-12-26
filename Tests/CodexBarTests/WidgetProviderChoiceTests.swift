import AppIntents
import CodexBarCore
import Foundation
import Testing
@testable import CodexBarWidget

struct WidgetProviderChoiceTests {
    private static let registryTitles = Dictionary(uniqueKeysWithValues: ProviderDescriptorRegistry.all
        .filter(\.metadata.widgetSelectable)
        .map { ($0.id.rawValue, $0.metadata.displayName) })

    @Test
    func `widget choices and titles match selectable registry providers`() {
        // The title keys preserve the source literals in every test locale.
        let titles = Dictionary(uniqueKeysWithValues: ProviderChoice.caseDisplayRepresentations.map {
            ($0.key.rawValue, $0.value.title.key)
        })
        #expect(Set(ProviderChoice.allCases.map(\.rawValue)) == Set(Self.registryTitles.keys))
        #expect(titles == Self.registryTitles)
    }

    @Test
    func `burn down widget choices and titles match selectable registry providers`() {
        let titles = Dictionary(uniqueKeysWithValues: BurnProviderChoice.caseDisplayRepresentations.map {
            ($0.key.rawValue, $0.value.title.key)
        })
        #expect(Set(BurnProviderChoice.allCases.map(\.rawValue)) == Set(Self.registryTitles.keys))
        #expect(titles == Self.registryTitles)
    }
}
