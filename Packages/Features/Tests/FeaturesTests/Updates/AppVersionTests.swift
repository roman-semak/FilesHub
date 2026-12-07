import Features
import Testing

struct AppVersionTests {
    private func version(_ text: String) throws -> AppVersion {
        try #require(AppVersion(text))
    }

    @Test func comparesNumericPartsAsNumbers() throws {
        #expect(try version("1.2.0") < version("1.10.0"))
        #expect(try version("1.10.0") > version("1.9.9"))
        #expect(try version("2.0.0") > version("1.99.99"))
    }

    @Test func ignoresLeadingV() throws {
        #expect(try version("v1.2.0") == version("1.2.0"))
        #expect(try version("V1.3") > version("v1.2.9"))
    }

    @Test func missingPartsCountAsZero() throws {
        #expect(try version("1.2") == version("1.2.0"))
        #expect(try version("1") == version("1.0.0"))
        #expect(try version("1.2").hashValue == version("1.2.0.0").hashValue)
    }

    @Test func buildMetadataIsIgnored() throws {
        #expect(try version("1.2.3+45") == version("1.2.3+99"))
    }

    @Test func preReleaseIsOlderThanFinal() throws {
        #expect(try version("1.0.0-rc.1") < version("1.0.0"))
        #expect(try version("1.0.0-beta") < version("1.0.0"))
        #expect(try version("1.0.0") > version("1.0.0-rc.1"))
        #expect(try version("1.0.0-rc.1").isPreRelease)
        #expect(try !version("1.0.0").isPreRelease)
    }

    @Test func preReleaseIdentifiersFollowSemVerOrder() throws {
        let ordered = [
            "1.0.0-alpha",
            "1.0.0-alpha.1",
            "1.0.0-alpha.beta",
            "1.0.0-beta",
            "1.0.0-beta.2",
            "1.0.0-beta.11",
            "1.0.0-rc.1",
            "1.0.0",
        ]
        let parsed = try ordered.map(version)
        #expect(parsed == parsed.sorted())
        #expect(Set(parsed).count == ordered.count)
    }

    @Test func preReleaseOfNewerCoreBeatsOlderFinal() throws {
        #expect(try version("1.1.0-beta.1") > version("1.0.0"))
    }

    @Test(arguments: ["", "v", "abc", "1.x.0", "1..2", "1.2.3-", "1.2.3-a..b", "+1", "-1.0", "1.-2"])
    func rejectsMalformedInput(text: String) {
        #expect(AppVersion(text) == nil)
    }
}
