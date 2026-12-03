# Adds the M9BoxTalkUITests UI test target (+ its scheme) to the project. Idempotent.
require "xcodeproj"
ROOT = File.expand_path("../../../..", __dir__)
proj = Xcodeproj::Project.open("#{ROOT}/Nextcloud.xcodeproj")
app = proj.targets.find { |t| t.name == "Nextcloud" }
name = "M9BoxTalkUITests"
proj.targets.select { |t| t.name == name }.each(&:remove_from_project)
t = proj.new_target(:ui_test_bundle, name, :ios, "17.0")
t.add_dependency(app)
group = proj.main_group.find_subpath("Tests", true).find_subpath("M9BoxTalk", true)
group.set_path("M9BoxTalk")
ref = group.new_reference("M9BoxTalkUITests.swift")
t.add_file_references([ref])
t.build_configurations.each do |c|
  c.build_settings["GENERATE_INFOPLIST_FILE"] = "YES"
  c.build_settings["PRODUCT_BUNDLE_IDENTIFIER"] = "com.m9network.m9box.UITests.M9BoxTalk"
  c.build_settings["TEST_TARGET_NAME"] = "Nextcloud"
  c.build_settings["SWIFT_VERSION"] = "5.0"
  c.build_settings["PRODUCT_NAME"] = "$(TARGET_NAME)"
  c.build_settings["CODE_SIGNING_ALLOWED"] = "NO"
end
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(t)
scheme.set_launch_target(app)
scheme.save_as(proj.path, name, true)
proj.save
puts "ok"
