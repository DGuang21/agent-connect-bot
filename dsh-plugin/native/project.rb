require 'xcodeproj'
require 'fileutils'
require 'json'

root = File.expand_path('../..', __dir__)
directory = File.join(root, 'build/dsh-native')
FileUtils.mkdir_p(directory)
project = Xcodeproj::Project.new(File.join(directory, 'DSHWorker.xcodeproj'))
target = project.new_target(:application, 'DSHWorker', :osx, '14.0')
sources = %w[AccountStore ProtocolHost ProtocolEngine HubState ConversationCache LocalRuntime DeviceAuthorization AIAccessServer ArtifactFiles DeepSeekBalance QoderSessions ClaudeSessions ClaudeSessionLifecycle QoderWeb QoderCookies QoderEventStream CodexPayload ChatFormatting TokenStatistics TokenStore TokenQuickSources TokenPricing TokenHistory RunningAgents DSHUsage]
paths = sources.map { |name| File.join(root, "native/macos/#{name}.swift") }
paths += [File.join(__dir__, 'Worker.swift'), File.join(__dir__, 'DesktopTools.swift'), File.join(__dir__, 'DeviceKeys.swift'), File.join(__dir__, 'PluginCredential.swift')]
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
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS' => '$(inherited) DSH_PLUGIN',
    'ARCHS' => 'arm64 x86_64', 'ONLY_ACTIVE_ARCH' => 'NO',
    'CODE_SIGNING_ALLOWED' => 'NO', 'DEBUG_INFORMATION_FORMAT' => 'dwarf',
    'DEPLOYMENT_POSTPROCESSING' => 'YES', 'STRIP_INSTALLED_PRODUCT' => 'YES', 'STRIP_STYLE' => 'debugging'
  })
end
project.save
