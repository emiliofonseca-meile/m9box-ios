import Realm

/// M9: the Talk keeps its own Realm file and configuration. Nothing of the Talk may use the default Realm,
/// because the default belongs to the app (Files) database. All the Talk's `RLMObject` queries go through here.
@objcMembers public class M9TalkRealm: NSObject {

    /// Set once by `NCDatabaseManager.init` (file URL, schema version and object classes of the Talk).
    public static var configuration = RLMRealmConfiguration()

    /// Realm of the current thread, same semantics as `RLMRealm.default()`.
    public static var `default`: RLMRealm {
        do {
            return try RLMRealm(configuration: configuration)
        } catch {
            fatalError("M9: Talk Realm could not be opened: \(error)")
        }
    }

    /// Objective-C access.
    @objc public static func defaultRealm() -> RLMRealm { `default` }

    /// Debug check: the app default configuration lists its own classes explicitly, none of them is a Talk class,
    /// and the Talk file is not the app database. (Release builds skip it.)
    public static func assertDefaultRealmIsNotTheTalk() {
        #if DEBUG
        let talkClasses: [AnyClass] = [TalkAccount.self, NCRoom.self, ServerCapabilities.self, FederatedCapabilities.self,
                                       NCChatMessage.self, NCChatBlock.self, NCContact.self, ABContact.self, NCThread.self,
                                       NCConversationTag.self]
        let defaultConfiguration = RLMRealmConfiguration.default()
        assert(defaultConfiguration.objectClasses != nil, "M9: the app database must list its classes explicitly (NCManageDatabase.realmObjectTypes)")
        let defaultClasses = (defaultConfiguration.objectClasses ?? []).compactMap { $0 as? AnyClass }.map { NSStringFromClass($0) }
        for talkClass in talkClasses {
            assert(!defaultClasses.contains(NSStringFromClass(talkClass)), "M9: \(talkClass) leaked into the app database schema")
        }
        assert(defaultConfiguration.fileURL != configuration.fileURL, "M9: the Talk Realm points to the app database file")
        #endif
    }
}
