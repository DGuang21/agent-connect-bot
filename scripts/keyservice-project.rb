require 'xcodeproj'
require 'fileutils'
root = File.expand_path('..', __dir__)
directory = File.join(root, 'build/keyservice')
FileUtils.mkdir_p(directory)
project = Xcodeproj::Project.new(File.join(directory, 'AgentKeyService.xcodeproj'))
target = project.new_target(:application, 'AgentKeyService', :osx, '13.0')
['native/macos-keyservice/main.swift', 'modules/agent-device/ios/DeviceKeys.swift'].each do |source|
  target.add_file_references([project.main_group.new_file(File.join(root, source))])
end
target.build_configurations.each do |config|
  config.build_settings.merge!({
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.daguang.agentconnect.keys',
    'PRODUCT_NAME' => 'AgentKeyService', 'SWIFT_VERSION' => '5.0',
    'GENERATE_INFOPLIST_FILE' => 'YES', 'INFOPLIST_KEY_LSUIElement' => 'YES',
    'CODE_SIGN_STYLE' => 'Automatic', 'DEVELOPMENT_TEAM' => ENV.fetch('APPLE_TEAM_ID', '8G3A932HJG'),
    'CODE_SIGN_ENTITLEMENTS' => File.join(root, 'native/macos-keyservice/AgentKeyService.entitlements'),
    'ENABLE_HARDENED_RUNTIME' => 'YES', 'ENABLE_APP_SANDBOX' => 'NO',
    'LD_RUNPATH_SEARCH_PATHS' => '$(inherited) @executable_path/../Frameworks'
  })
end
project.save
