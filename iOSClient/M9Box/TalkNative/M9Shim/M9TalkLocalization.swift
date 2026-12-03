import Foundation

// M9: Conversas strings live in their own table (Talk.strings, Talk.stringsdict) so they never clash with the app's Localizable.
func TalkLocalizedString(_ key: String, tableName: String? = nil, comment: String) -> String {
    Bundle.main.localizedString(forKey: key, value: nil, table: "Talk")
}
