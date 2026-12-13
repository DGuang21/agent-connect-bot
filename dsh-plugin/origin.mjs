export const agentNames = {
  kimi: 'Kimi Code',
  codex: 'Codex',
  'codex-local': 'Codex',
  claude: 'Claude Code',
  qoder: 'Qoder',
  'qoder-web': 'Qoder',
  deepseek: 'DSH',
};
export function originOf(row, device) {
  const local = device.remoteId === 'localhost';
  return {
    local,
    // DSH session selectors can omit the top-level agentAvailable flag.
    online: device.status === 'online',
    device: local ? '本机' : device.name || row.provider,
    deviceId: local ? 'localhost' : row.deviceId,
    id: row.deviceId,
    provider: row.provider,
    agent: agentNames[row.provider] || row.provider,
  };
}
