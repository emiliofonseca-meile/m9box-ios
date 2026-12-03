#!/bin/zsh
# Re-creates iOSClient/M9Box/TalkNative/{Source,ThirdParty,Unused} from the upstream sources.
#   import-talk.sh copy      <dest>   verbatim selection of talk-ios v25.1.0 (no content change)
#   import-talk.sh transform <dest>   mechanical rewrites (renames, string table, Realm default -> M9TalkRealm, module names)
# Everything else (M9Shim/ and the "M9:" edits inside the copied files) is manual and lives in git as its own commit.
set -e
phase=$1; DEST=$2
UP=/Volumes/External/Repos/Meile/Box/talk-upstream/talk-ios
DEPS=/Users/emiliofonseca/m9-talk/deps      # clones of nextcloud-deps/SlackTextViewController@877bbd3 and DRCellSlideGestureRecognizer@1939fd5
[ -n "$phase" ] && [ -n "$DEST" ] || { echo "usage: $0 copy|transform <dest>"; exit 1; }

if [ "$phase" = copy ]; then
  mkdir -p $DEST/Source $DEST/ThirdParty $DEST/Unused
  rsync -a --exclude='*.lproj' --exclude='AppIcon.icon' --exclude='.DS_Store' $UP/NextcloudTalk/ $DEST/Source/
  for l in en es pt-BR pt-PT; do   # ObjC enum NCPermission (bridging header) clashes with the app's Swift protocol NCPermission
  grep -rlE "\bNCPermission" --include='*.swift' --include='*.h' --include='*.m' . | while IFS= read -r f; do perl -pi -e 's/\bNCPermission/TalkNCPermission/g' "$f"; done
  # own string tables: Talk.strings / Talk.stringsdict (no clash with the app's Localizable)
    mkdir -p $DEST/Source/$l.lproj
    cp $UP/NextcloudTalk/$l.lproj/Localizable.strings $DEST/Source/$l.lproj/Talk.strings
    cp $UP/NextcloudTalk/$l.lproj/Localizable.stringsdict $DEST/Source/$l.lproj/Talk.stringsdict
  done
  cp $UP/NextcloudTalk/Base.lproj/Main.storyboard $DEST/Source/TalkMain.storyboard
  rsync -a $UP/ThirdParty/AppRTC $DEST/ThirdParty/
  rsync -a --exclude='.git*' --exclude=/SlackTextViewController --exclude=Examples --exclude=Screenshots --exclude='File Templates' --exclude='*.podspec' --exclude='Gemfile*' $DEPS/SlackTextViewController/ $DEST/ThirdParty/SlackTextViewController/
  rsync -a --exclude='.git*' --exclude=Assets --exclude='*.xcodeproj' --exclude=DRCellSlideGestureRecognizerDemo --exclude=Playgrounds --exclude='*.podspec' $DEPS/DRCellSlideGestureRecognizer/ $DEST/ThirdParty/DRCellSlideGestureRecognizer/
  cp $UP/LICENSE $DEST/LICENSE.talk-ios
  # ShareExtension sources that the upstream chat also uses in-app (forward message, paste/drop media); the extension itself is not brought
  mkdir -p $DEST/Source/ShareExtension
  cp $UP/ShareExtension/*.swift $UP/ShareExtension/*.xib $DEST/Source/ShareExtension/
  cp $UP/BroadcastUploadExtension/DarwinNotificationCenter.swift $DEST/Source/Screensharing/   # used by NCCallController, lives in the upstream extension
  # not part of the host app (Info.plist, entitlements, privacy, scene/app delegate, login, siri, upstream bridging headers)
  cd $DEST/Source
  rm -f Info.plist NextcloudTalk.entitlements PrivacyInfo.xcprivacy
  mv AppDelegate.swift SceneDelegate.swift NextcloudTalk-Bridging-Header.h NextcloudTalk-Bridging-Header-Extensions.h ../Unused/
  mv Login Siri ../Unused/
  # brand images and imagesets that already exist in the app catalog
  cd Images.xcassets
  rm -rf AppIcon.appiconset app-logo-callkit.imageset launchscreen.imageset loginLogo.imageset logo-action.imageset navigationLogo.imageset navigationLogoDark.imageset talk-20.imageset
  rm -rf file.imageset folder.imageset github.imageset twitter.imageset
  exit 0
fi

if [ "$phase" = transform ]; then
  cd $DEST/Source
  # types/files that clash with the app's own names
  for pair in EmojiTextField:TalkEmojiTextField NCActivityIndicator:TalkActivityIndicator NCNotification:TalkNCNotification NCPushNotification:TalkNCPushNotification ThreadSafeDictionary:TalkThreadSafeDictionary; do
    o=${pair%%:*}; n=${pair##*:}
    grep -rlw "$o" . | while IFS= read -r f; do perl -pi -e "s/\\b$o\\b/$n/g" "$f"; done
    find . -name "$o.swift" | while IFS= read -r f; do mv "$f" "$(dirname "$f")/$n.swift"; done
  done
  # ObjC enum NCPermission (bridging header) clashes with the app's Swift protocol NCPermission
  grep -rlE "\bNCPermission" --include='*.swift' --include='*.h' --include='*.m' . | while IFS= read -r f; do perl -pi -e 's/\bNCPermission/TalkNCPermission/g' "$f"; done
  # ShareConfirmationViewController.isModal collides with the app's UIViewController.isModal
  grep -rlE "\bisModal\b" --include='*.swift' . | while IFS= read -r f; do perl -pi -e 's/\bisModal\b/talkIsModal/g' "$f"; done
  # own string table
  grep -rlE "NSLocalizedString" --include='*.swift' --include='*.m' --include='*.h' . | while IFS= read -r f; do perl -pi -e 's/\bNSLocalizedString\(/TalkLocalizedString(/g' "$f"; done
  grep -rl "NextcloudTalk-Swift.h" . | while IFS= read -r f; do perl -pi -e 's/NextcloudTalk-Swift\.h/Nextcloud-Swift.h/' "$f"; done
  grep -rl 'customModule="NextcloudTalk"' --include='*.xib' --include='*.storyboard' . | while IFS= read -r f; do perl -pi -e 's/customModule="NextcloudTalk"/customModule="Nextcloud"/g' "$f"; done
  grep -rl 'UIStoryboard(name: "Main"' . | while IFS= read -r f; do perl -pi -e 's/UIStoryboard\(name: "Main"/UIStoryboard(name: "TalkMain"/g' "$f"; done
  # Realm: never the default configuration (the default belongs to the app database)
  CLS='NCChatBlock|NCChatMessage|NCThread|NCRoom|TalkAccount|ABContact|NCContact|FederatedCapabilities|ServerCapabilities|NCConversationTag|TalkCapabilities'
  grep -rlE "($CLS)\.(allObjects|objects\(with|object\(forPrimaryKey)|RLMRealm\.default\(\)|\[RLMRealm defaultRealm\]" --include='*.swift' --include='*.m' . | while IFS= read -r f; do
    perl -pi -e "s/\\b($CLS)\\.allObjects\\(\\)/\$1.allObjects(in: M9TalkRealm.default)/g; s/\\b($CLS)\\.objects\\(with:/\$1.objects(in: M9TalkRealm.default, with:/g; s/\\b($CLS)\\.object\\(forPrimaryKey:/\$1.object(in: M9TalkRealm.default, forPrimaryKey:/g; s/\\bRLMRealm\\.default\\(\\)/M9TalkRealm.default/g; s/\\[RLMRealm defaultRealm\\]/[M9TalkRealm defaultRealm]/g" "$f"
  done
  grep -rlE "\[[A-Za-z]+ objectsWhere:" --include='*.m' . | while IFS= read -r f; do perl -pi -e 's/\[([A-Za-z]+) objectsWhere:/[$1 objectsInRealm:[M9TalkRealm defaultRealm] where:/g' "$f"; done
  perl -pi -e 's/return objects\(with: NSPredicate\(format: predicateFormat, arguments: getVaList\(args\)\)\) as! RLMResults<RLMObject>/return objects(in: M9TalkRealm.default, with: NSPredicate(format: predicateFormat, arguments: getVaList(args))) as! RLMResults<RLMObject>/' RLMSupport.swift
  exit 0
fi
