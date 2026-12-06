import Foundation

/// The package's resource bundle, exposed to tests: `Bundle.module` is generated per target and is
/// not visible from the test target, so tests that check translations read it through here.
enum UIResources {
    static var bundle: Bundle {
        .module
    }
}
