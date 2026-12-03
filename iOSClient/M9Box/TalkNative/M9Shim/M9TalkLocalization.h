// M9: Conversas strings live in their own table (Talk.strings) so they never clash with the app's Localizable.
#define TalkLocalizedString(key, comment) [[NSBundle mainBundle] localizedStringForKey:(key) value:@"" table:@"Talk"]
