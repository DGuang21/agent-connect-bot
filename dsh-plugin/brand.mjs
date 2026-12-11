import claude from './brand/claude.png';
import codex from './brand/codex.png';
import deepseek from './brand/deepseek.png';
import hermes from './brand/hermes.png';
import kimi from './brand/kimi.png';
import openclaw from './brand/openclaw.png';
import qoder from './brand/qoder.png';

// Official marks from native/macos/BrandAssets (see docs/brand-assets.md), scaled to 32 px.
const marks = { claude, codex, deepseek, hermes, kimi, openclaw, qoder };
export function brandIcon(provider) {
  const key = String(provider || 'deepseek')
    .replace(/-local$/, '')
    .replace(/-web$/, '')
    .replace(/^dsh$/, 'deepseek');
  return marks[key];
}
// Bonjour hosts end in ".local"; the sidebar tag keeps the readable name only.
export const shortDevice = (name) => String(name || '').replace(/\.local\.?$/i, '');
