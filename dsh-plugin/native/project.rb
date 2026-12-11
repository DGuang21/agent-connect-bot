require 'xcodeproj'
require 'fileutils'
require 'json'

root = File.expand_path('../..', __dir__)
directory = File.join(root, 'build/dsh-native')
FileUtils.mkdir_p(directory)
project = Xcodeproj::Project.new(File.join(directory, 'DSHWorker.xcodeproj'))
target = project.new_target(:application, 'DSHWorker', :osx, '14.0')
sources = %w[ProtocolHost ProtocolEngine HubState ConversationCache LocalRuntime DeviceAuthorization AIAccessServer ArtifactFiles DeepSeekBalance QoderSessions ClaudeSessions ClaudeSessionLifecycle QoderWeb QoderEventStream CodexPayload ChatFormatting TokenStatistics TokenStore TokenQuickSources TokenPricing TokenHistory RunningAgents DSHUsage]
paths = sources.map { |name| File.join(root, "native/macos/#{name}.swift") }
paths += [File.join(__dir__, 'Worker.swift'), File.join(root, 'modules/agent-device/ios/DeviceKeys.swift')]
target.add_file_references(paths.map { |path| project.main_group.new_file(path) })
%w[agent-protocol.js dsh-remote-client.cjs].each do |file|
  target.resources_build_phase.add_file_reference(project.main_group.new_file(File.join(directory, file)))
end
target.build_configurations.each do |config|
  config.build_settings.merge!({
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.daguang.agentconnect.dsh',
    'SWIFT_VERSION' => '5.0', 'GENERATE_INFOPLIST_FILE' => 'YES',
    'INFOPLIST_KEY_LSUIElement' => 'YES', 'MARKETING_VERSION' => JSON.parse(File.read(File.join(__dir__, '../package.json'))).fetch('version'),
    'CURRENT_PROJECT_VERSION' => '1', 'ENABLE_HARDENED_RUNTIME' => 'YES',
    'DEVELOPMENT_TEAM' => ENV.fetch('APPLE_TEAM_ID', '8G3A932HJG'),
    'CODE_SIGN_ENTITLEMENTS' => File.join(root, 'native/macos/AgentConnect.entitlements'),
    'CODE_SIGN_STYLE' => 'Automatic'
  })
end
project.save
