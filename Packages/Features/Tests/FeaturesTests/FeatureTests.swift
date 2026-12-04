import Features
import Testing

struct FeatureTests {
    @Test func featuresAreRegistered() {
        #expect(Feature.allCases.count == 5)
    }
}
