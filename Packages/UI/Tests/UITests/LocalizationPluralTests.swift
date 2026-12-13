import Foundation
import Testing
@testable import UI

/// Plural variations of the UI catalog, checked against the compiled `uk` and `en` tables.
/// (`scripts/check-localizations.sh` checks that the catalogs are complete; this checks they work.)
///
/// Older SwiftPM (`swift test` with Xcode 26) copies string catalogs without compiling them, so there
/// are no tables to read; `xcodebuild test` always compiles them.
@Suite(.enabled(if: UIResources.bundle.path(forResource: "uk", ofType: "lproj") != nil))
struct LocalizationPluralTests {
    private func table(_ language: String) throws -> Bundle {
        let path = try #require(UIResources.bundle.path(forResource: language, ofType: "lproj"))
        return try #require(Bundle(path: path))
    }

    private func uk(_ count: Int) throws -> String {
        try String(localized: "Delete \(count) items", bundle: table("uk"), locale: Locale(identifier: "uk"))
    }

    @Test("Ukrainian picks one, few and many by the count")
    func ukrainianForms() throws {
        #expect(try uk(1) == "Видалити 1 елемент")
        #expect(try uk(21) == "Видалити 21 елемент")
        #expect(try uk(2) == "Видалити 2 елементи")
        #expect(try uk(24) == "Видалити 24 елементи")
        #expect(try uk(5) == "Видалити 5 елементів")
        #expect(try uk(11) == "Видалити 11 елементів")
        #expect(try uk(12) == "Видалити 12 елементів")
    }

    @Test("English says item for one and items for the rest")
    func englishForms() throws {
        let enBundle = try table("en")
        let one = String(localized: "Delete \(1) items", bundle: enBundle, locale: Locale(identifier: "en"))
        let two = String(localized: "Delete \(2) items", bundle: enBundle, locale: Locale(identifier: "en"))
        #expect(one == "Delete 1 item")
        #expect(two == "Delete 2 items")
    }

    @Test("A count in the middle of a sentence agrees with the noun it counts")
    func substitution() throws {
        let locale = Locale(identifier: "uk")
        let ukBundle = try table("uk")
        let one = String(localized: "Renamed \(1) of \(21) items.", bundle: ukBundle, locale: locale)
        let few = String(localized: "Renamed \(1) of \(3) items.", bundle: ukBundle, locale: locale)
        #expect(one == "Перейменовано 1 з 21 елемента.")
        #expect(few == "Перейменовано 1 з 3 елементів.")
        let two = String(localized: "Comparing… \(2) items in \(5) folders", bundle: ukBundle, locale: locale)
        #expect(two == "Порівняння… 2 елементи у 5 папках")
        let enBundle = try table("en")
        let single = String(
            localized: "Renamed \(1) of \(1) items.",
            bundle: enBundle,
            locale: Locale(identifier: "en")
        )
        #expect(single == "Renamed 1 of 1 item.")
    }
}
