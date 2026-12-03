# Adds iOSClient/M9Box/TalkNative to the Nextcloud target (idempotent: removes the group first).
require "xcodeproj"

ROOT = File.expand_path("../../../..", __dir__) # worktree root
proj = Xcodeproj::Project.open("#{ROOT}/Nextcloud.xcodeproj")
target = proj.targets.find { |t| t.name == "Nextcloud" }
m9 = proj.main_group.recursive_children_groups.find { |g| g.display_name == "M9Box" }

# ---- reset: drop previous TalkNative group and its build files
if (old = m9.children.find { |c| c.display_name == "TalkNative" })
  files = old.recursive_children.select { |c| c.is_a?(Xcodeproj::Project::Object::PBXFileReference) || c.is_a?(Xcodeproj::Project::Object::PBXVariantGroup) }
  target.source_build_phase.files.dup.each { |bf| bf.remove_from_project if files.include?(bf.file_ref) }
  target.resources_build_phase.files.dup.each { |bf| bf.remove_from_project if files.include?(bf.file_ref) }
  old.remove_from_project
end

base = "#{ROOT}/iOSClient/M9Box/TalkNative"
tn = m9.new_group("TalkNative", "TalkNative", :group)

SKIP_SOURCES = [] # relative to base; filled by the EXCLUDE env if needed
# Kept in the tree, not compiled: E2EE of calls (vodozemac, "TalkOlm" package) is out of the first phase, see M9Shim/M9OlmUnavailable.swift
# Source/User Interface/Extensions/UIPageViewControllerExtension.swift: identical to the extension the app already has
exclude = ["Source/WebRTC/CallEncryptionVodozemac.swift", "Source/User Interface/Extensions/UIPageViewControllerExtension.swift"] + (ENV["TALK_EXCLUDE"] || "").split(",")

def add_dir(group, dir, target, base, exclude)
  Dir.children(dir).sort.each do |name|
    next if name.start_with?(".")
    path = File.join(dir, name)
    rel = path.sub("#{base}/", "")
    if File.directory?(path)
      if name.end_with?(".xcassets")
        ref = group.new_reference(name)
        ref.last_known_file_type = "folder.assetcatalog"
        target.resources_build_phase.add_file_reference(ref, true)
      elsif name.end_with?(".lproj")
        next # handled separately
      else
        next if name == "Unused"
        sub = group.new_group(name, name, :group)
        add_dir(sub, path, target, base, exclude)
      end
    else
      ext = File.extname(name)
      case ext
      when ".swift", ".m"
        ref = group.new_reference(name)
        target.source_build_phase.add_file_reference(ref, true) unless exclude.any? { |e| rel.start_with?(e) }
      when ".h"
        group.new_reference(name)
      when ".xib", ".storyboard"
        ref = group.new_reference(name)
        target.resources_build_phase.add_file_reference(ref, true) unless exclude.any? { |e| rel.start_with?(e) }
      end
    end
  end
end
add_dir(tn, base, target, base, exclude)

# ---- Talk.strings / Talk.stringsdict (own table, no clash with Localizable)
%w[Talk.strings Talk.stringsdict].each do |table|
  vg = tn.new_variant_group(table)
  %w[en es pt-BR pt-PT].each do |l|
    f = "Source/#{l}.lproj/#{table}"
    next unless File.exist?("#{base}/#{f}")
    ref = vg.new_reference("#{base}/#{f}")
    ref.name = l
    ref.path = "Source/#{l}.lproj/#{table}"
  end
  target.resources_build_phase.add_file_reference(vg, true)
end
proj.root_object.known_regions |= %w[en es pt-BR pt-PT]

# ---- Swift packages
PKGS = [
  ["CocoaLumberjack", "https://github.com/CocoaLumberjack/CocoaLumberjack.git", { kind: "upToNextMinorVersion", minimumVersion: "3.9.1" }, %w[CocoaLumberjack CocoaLumberjackSwift]],
  ["CDMarkdownKit", "https://github.com/nextcloud-deps/CDMarkdownKit.git", { kind: "revision", revision: "632cd89fb53fcb6bf04d53219e984bdf279ea19a" }, %w[CDMarkdownKit]],
  ["SDWebImage", "https://github.com/SDWebImage/SDWebImage.git", { kind: "exactVersion", version: "5.20.1" }, %w[SDWebImage]],
  ["SDWebImageSVGKitPlugin", "https://github.com/nextcloud-deps/SDWebImageSVGKitPlugin.git", { kind: "revision", revision: "96e726d65e1894fff44df55c6d53e3b9c373ca78" }, %w[SDWebImageSVGKitPlugin]],
  ["Dynamic", "https://github.com/mhdhejazi/Dynamic.git", { kind: "upToNextMajorVersion", minimumVersion: "1.0.0" }, %w[Dynamic]],
  ["DebouncedOnChange", "https://github.com/Tunous/DebouncedOnChange", { kind: "upToNextMajorVersion", minimumVersion: "2.0.0" }, %w[DebouncedOnChange]],
  ["SwiftyAttributes", "https://github.com/eddiekaiger/SwiftyAttributes.git", { kind: "revision", revision: "1ae513a1617309455a115c3fc2d558f744b43788" }, %w[SwiftyAttributes]],
  ["SwiftyRSA", "https://github.com/nextcloud-deps/SwiftyRSA", { kind: "revision", revision: "36f9963a83a602bd2ea57ff3ccf600d6284d91e4" }, %w[SwiftyRSA]],
  ["TOCropViewController", "https://github.com/TimOliver/TOCropViewController", { kind: "exactVersion", version: "3.0.0" }, %w[TOCropViewController]],
  ["Toast-Swift", "https://github.com/scalessec/Toast-Swift", { kind: "revision", revision: "d780ff8fe55659b4fddf1fbfaf930d967f35d9ea" }, %w[Toast]],
  ["JDStatusBarNotification", "https://github.com/calimarkus/JDStatusBarNotification.git", { kind: "exactVersion", version: "2.0.9" }, %w[JDStatusBarNotification]],
  ["UICKeyChainStore", "https://github.com/kishikawakatsumi/UICKeyChainStore", { kind: "exactVersion", version: "2.2.1" }, %w[UICKeyChainStore]],
  ["MBProgressHUD", "https://github.com/matej/MBProgressHUD", { kind: "exactVersion", version: "1.2.0" }, %w[MBProgressHUD]],
  ["libPhoneNumber-iOS", "https://github.com/iziz/libPhoneNumber-iOS", { kind: "exactVersion", version: "1.2.0" }, %w[libPhoneNumber]],
  ["SwiftyGif", "https://github.com/alexiscreuzot/SwiftyGif", { kind: "upToNextMajorVersion", minimumVersion: "5.4.5" }, %w[SwiftyGif]],
  ["SwiftyXMLParser", "https://github.com/yahoojapan/SwiftyXMLParser", { kind: "upToNextMajorVersion", minimumVersion: "5.6.0" }, %w[SwiftyXMLParser]],
  ["swiftui-introspect", "https://github.com/siteline/swiftui-introspect", { kind: "upToNextMajorVersion", minimumVersion: "1.3.0" }, %w[SwiftUIIntrospect]],
  ["talk-clients-webrtc", "https://github.com/nextcloud-releases/talk-clients-webrtc", { kind: "revision", revision: "9aaf90b0e8d651742156ce038fe36d8ec10a5ef0" }, %w[WebRTC]],
]

PKGS.each do |name, url, req, products|
  ref = proj.root_object.package_references.find { |r| r.repositoryURL.to_s.sub(/\.git$/, "") == url.sub(/\.git$/, "") }
  unless ref
    ref = proj.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
    ref.repositoryURL = url
    ref.requirement = req.transform_keys(&:to_s)
    proj.root_object.package_references << ref
  end
  products.each do |prod|
    next if target.package_product_dependencies.any? { |d| d.product_name == prod }
    dep = proj.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
    dep.package = ref
    dep.product_name = prod
    target.package_product_dependencies << dep
    bf = proj.new(Xcodeproj::Project::Object::PBXBuildFile)
    bf.product_ref = dep
    target.frameworks_build_phase.files << bf
  end
end

# ---- build settings
target.build_configurations.each do |c|
  hs = Array(c.build_settings["HEADER_SEARCH_PATHS"] || ["$(inherited)"])
  ["$(SRCROOT)/iOSClient/M9Box/TalkNative/Source/**", "$(SRCROOT)/iOSClient/M9Box/TalkNative/ThirdParty/**"].each { |p| hs << p unless hs.include?(p) }
  c.build_settings["HEADER_SEARCH_PATHS"] = hs
  # The WebRTC xcframework of talk-clients-webrtc has no x86_64 simulator slice (arm64 simulators only)
  c.build_settings["EXCLUDED_ARCHS[sdk=iphonesimulator*]"] = "x86_64"
end

proj.save
puts "ok: #{target.source_build_phase.files.size} sources"
