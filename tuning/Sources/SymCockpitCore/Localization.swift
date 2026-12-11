import Foundation

/// Product-owned lookup (COPY-1). The English source text is the key; the
/// compiled `Localizable.xcstrings` in this target's `Bundle.module` supplies
/// the German translation when the system language is German. App, UI and
/// Core all route user-facing copy through here, so there is one catalog.
///
/// Always pass literal English text, never an interpolated value: arguments
/// belong in the key as `%@` or `%d` (`L("%d of %d", a, b)`), so the catalog
/// matches the same sentence in both languages and `check-strings.py` can
/// verify every key. Pre-format decimals and units to a `String` and pass
/// them as `%@`.
public func L(_ key: String) -> String {
    NSLocalizedString(key, bundle: stringsBundle, comment: "")
}

#if SWIFT_PACKAGE
private let stringsBundle = Bundle.module
#else
// ponytail: the XcodeGen mirror (tuning/project.yml) builds Core as a static
// library without a resource bundle, so it looks in the app bundle and shows
// English unless that app copies the catalog. Shipped builds are SwiftPM.
private let stringsBundle = Bundle.main
#endif

/// ``L(_:)`` with format arguments substituted into the translated text.
public func L(_ key: String, _ arguments: any CVarArg...) -> String {
    String(format: L(key), arguments: arguments)
}
