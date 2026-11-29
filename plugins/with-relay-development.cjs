const { withAndroidManifest, withInfoPlist } = require('expo/config-plugins');

// Explicit opt-in for LAN testing. Production builds retain HTTPS-only access.
module.exports = function withRelayDevelopment(config) {
  const development = process.env.EXPO_PUBLIC_RELAY_DEV === '1';
  config = withInfoPlist(config, value => {
    value.modResults.NSLocalNetworkUsageDescription = '连接同一局域网中的 Agent Connect 中转服务';
    value.modResults.NSAppTransportSecurity = {
      ...value.modResults.NSAppTransportSecurity,
      NSAllowsLocalNetworking: true,
      NSAllowsArbitraryLoads: development,
    };
    return value;
  });
  return withAndroidManifest(config, value => {
    const application = value.modResults.manifest.application?.[0];
    if (application) application.$['android:usesCleartextTraffic'] = String(development);
    return value;
  });
};
