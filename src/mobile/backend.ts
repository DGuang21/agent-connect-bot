import { productionRelay } from './presentation';
export async function checkBackend(server = productionRelay) {
  const controller = new AbortController(), timeout = setTimeout(() => controller.abort(), 7000);
  try {
    const response = await fetch(server + '/healthz', { signal: controller.signal });
    const data = await response.json();
    if (!response.ok || data.ok !== true) throw new Error('服务器暂时不可用');
    return true;
  } finally { clearTimeout(timeout); }
}
