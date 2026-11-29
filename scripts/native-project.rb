require 'xcodeproj'
require 'fileutils'
root = File.expand_path('..', __dir__)
suffix = ENV.fetch('AGENT_CONNECT_BUILD_TAG', '')
raise 'Invalid build tag' unless suffix.empty? || suffix.match?(/\A[a-z0-9-]+\z/)
name = 'native' + (suffix.empty? ? '' : '-' + suffix)
directory = File.join(root, 'build/' + name + '-project')
FileUtils.mkdir_p(directory)
project = Xcodeproj::Project.new(File.join(directory, 'AgentConnect.xcodeproj'))
target = project.new_target(:application, 'AgentConnect', :osx, '14.0')
(Dir[File.join(root, 'native/macos/*.swift')] + [File.join(root, 'modules/agent-device/ios/DeviceKeys.swift')]).each do |source|
  target.add_file_references([project.main_group.new_file(source)])
end
target.resources_build_phase.add_file_reference(project.main_group.new_file(File.join(root, 'build/' + name + '-assets/agent-protocol.js')))
target.resources_build_phase.add_file_reference(project.main_group.new_file(File.join(root, 'build/' + name + '-assets/AgentConnect.icns')))
target.resources_build_phase.add_file_reference(project.main_group.new_file(File.join(root, 'build/' + name + '-assets/dsh-remote-client.cjs')))
Dir[File.join(root, 'native/macos/BrandAssets/*')].each { |asset| target.resources_build_phase.add_file_reference(project.main_group.new_file(asset)) }
target.build_configurations.each do |config|
  config.build_settings.merge!({
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.daguang.agentconnect', 'PRODUCT_NAME' => 'Agent Connect',
    'SWIFT_VERSION' => '5.0', 'SWIFT_STRICT_CONCURRENCY' => 'minimal',
    'GENERATE_INFOPLIST_FILE' => 'YES', 'INFOPLIST_KEY_CFBundleDisplayName' => 'Agent Connect',
    'INFOPLIST_KEY_CFBundleIconFile' => 'AgentConnect',
    'INFOPLIST_KEY_LSApplicationCategoryType' => 'public.app-category.developer-tools',
    'MARKETING_VERSION' => '0.4.0', 'CURRENT_PROJECT_VERSION' => '4',
    'CODE_SIGN_STYLE' => 'Automatic', 'DEVELOPMENT_TEAM' => ENV.fetch('APPLE_TEAM_ID', '8G3A932HJG'),
    'CODE_SIGN_ENTITLEMENTS' => File.join(root, 'native/macos/AgentConnect.entitlements'),
    'ENABLE_HARDENED_RUNTIME' => 'YES', 'ENABLE_APP_SANDBOX' => 'NO',
    'LD_RUNPATH_SEARCH_PATHS' => '$(inherited) @executable_path/../Frameworks'
  })
end
# SwiftTerm (MIT) renders the local shell. Pinned to the 1.99 minor series.
swiftterm = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
swiftterm.repositoryURL = 'https://github.com/migueldeicaza/SwiftTerm.git'
swiftterm.requirement = { 'kind' => 'upToNextMinorVersion', 'minimumVersion' => '1.99.4' }
project.root_object.package_references << swiftterm
dependency = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
dependency.package = swiftterm
dependency.product_name = 'SwiftTerm'
target.package_product_dependencies << dependency
framework = project.new(Xcodeproj::Project::Object::PBXBuildFile)
framework.product_ref = dependency
target.frameworks_build_phase.files << framework
project.save
