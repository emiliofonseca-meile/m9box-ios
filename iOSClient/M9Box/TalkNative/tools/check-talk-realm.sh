#!/bin/zsh
# Verifies that nothing of the Conversas (Talk) code uses the default Realm (which is the app database), and that the
# app database lists all its classes explicitly (otherwise it would also pick up the Talk classes).
# Run from anywhere: tools/check-talk-realm.sh   (exit 1 on any finding)
ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
SRC=$ROOT/iOSClient/M9Box/TalkNative/Source
fail=0

# 1. default-Realm entry points of RLMObject/RLMRealm inside the Talk sources
hits=$(grep -rnE "RLMRealm\.default\(\)|\[RLMRealm defaultRealm\]|RLMRealmConfiguration\.(default|setDefault)|\.allObjects\(\)|objectsWhere:|objectsWithPredicate:|\[[A-Za-z]+ allObjects\]|objectForPrimaryKey:|createInDefaultRealm|createOrUpdateInDefaultRealm|try! Realm\(|RealmSwift" "$SRC" --include='*.swift' --include='*.m' | grep -v "objectsInRealm:\[M9TalkRealm" | grep -vE ":[0-9]+:[[:space:]]*(//|\*|-)" || true)
# objects(with:/object(forPrimaryKey: must carry the Talk realm
hits2=$(grep -rnE "\b(NCChatBlock|NCChatMessage|NCThread|NCRoom|TalkAccount|ABContact|NCContact|FederatedCapabilities|ServerCapabilities|NCConversationTag|TalkCapabilities)\.(objects\(with:|object\(forPrimaryKey:)" "$SRC" --include='*.swift' || true)
if [ -n "$hits$hits2" ]; then echo "FAIL: Talk code using the default Realm:"; echo "$hits$hits2"; fail=1; fi

# 2. every Realm Swift Object subclass of the app is listed in realmObjectTypes
db=$ROOT/iOSClient/Data/NCManageDatabase.swift
for c in $(grep -rhE "class [A-Za-z0-9_]+ *: *(Object|EmbeddedObject)\b" --include='*.swift' "$ROOT/iOSClient" | grep -v "M9Box/TalkNative" | sed -E 's/.*class ([A-Za-z0-9_]+).*/\1/' | sort -u); do
  grep -q "$c.self" "$db" || { echo "FAIL: $c is an app Realm class missing from NCManageDatabase.realmObjectTypes"; fail=1; }
done

[ $fail = 0 ] && echo "OK: Talk never touches the default Realm; app Realm classes are explicit."
exit $fail
