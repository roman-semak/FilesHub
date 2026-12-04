import Features
import Testing

@Suite struct FeatureTests {
    @Test func featuresAreRegistered() {
        #expect(Feature.allCases.count == 5)
    }
}
