Pod::Spec.new do |s|
  s.name = 'AgentDevice'
  s.version = '0.1.0'
  s.summary = 'Agent Connect device identity and local OAuth callback'
  s.description = s.summary
  s.author = 'Agent Connect'
  s.homepage = 'https://localhost'
  s.license = { :type => 'Private' }
  s.platforms = { :ios => '16.4' }
  s.source = { :git => '' }
  s.static_framework = true
  s.dependency 'ExpoModulesCore'
  s.swift_version = '5.0'
  s.source_files = '**/*.swift'
  s.frameworks = 'Security', 'Network', 'AuthenticationServices'
end
