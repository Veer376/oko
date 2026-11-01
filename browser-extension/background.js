/** Copyright (c) 2026 Companion contributors. SPDX-License-Identifier: Apache-2.0 */
import { ExtensionExecutor, ExecutorError } from './executor.js';
const HOST = 'com.macvoicecompanion.browser';
const uuid = value => typeof value === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
let profileId, executor, enabled = false, port, reconnect, status = 'initializing';
const connections = new Map(), desiredConnections = new Map(), retryTimers = new Map();
// MV3 service-worker modules cannot use top-level await. Register listeners
// synchronously below; their work joins this one initialization owner.
const initialized = (async () => {
  const stored = await chrome.storage.local.get(['profileId', 'enabled']);
  profileId = uuid(stored.profileId) ? stored.profileId : crypto.randomUUID();
  if (profileId !== stored.profileId) await chrome.storage.local.set({ profileId });
  enabled = stored.enabled === true; status = enabled ? 'connecting' : 'not_paired';
  const navigationGranted = await chrome.permissions.contains({ permissions: ['webNavigation'] });
  executor = new ExtensionExecutor(chrome, profileId, { navigationGranted });
  await chrome.alarms.create('companion-native-reconnect', { periodInMinutes: 0.5 });
  if (enabled) nativeConnect();
})();
void initialized.catch(() => { status = 'initialization_failed'; });
function safeCode(error) { return error instanceof ExecutorError ? error.code : 'browser_operation_failed'; }
function send(socket, message) { if (socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify(message)); }
function validRegistration(value) {
  if (!value || !uuid(value.id) || typeof value.secret !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(value.secret)) return false;
  try { const url = new URL(value.endpoint); return url.protocol === 'ws:' && url.hostname === '127.0.0.1' && !!url.port && /^\/extension\/[A-Za-z0-9_-]{43}$/.test(url.pathname) && !url.search && !url.hash && !url.username && !url.password; } catch { return false; }
}
function closeConnection(id) {
  const connection = connections.get(id); if (!connection) return;
  connections.delete(id); clearTimeout(connection.timer); connection.socket.close();
  void executor.disconnect(id).catch(() => { status = 'cleanup_unconfirmed'; });
}
function connectRegistration(registration) {
  if (!enabled || !validRegistration(registration)) return;
  clearTimeout(retryTimers.get(registration.id)); retryTimers.delete(registration.id);
  const existing = connections.get(registration.id);
  if (existing && existing.endpoint === registration.endpoint && existing.secret === registration.secret) return;
  if (existing) { closeConnection(registration.id); return; }
  const socket = new WebSocket(registration.endpoint);
  const connection = { socket, endpoint: registration.endpoint, secret: registration.secret, ready: false, timer: setTimeout(() => socket.close(), 10000) };
  connections.set(registration.id, connection);
  socket.onopen = () => send(socket, { type: 'hello', version: 1, secret: registration.secret, profileId });
  socket.onmessage = event => {
    if (typeof event.data !== 'string' || event.data.length > 16 * 1024 * 1024) { socket.close(); return; }
    let message; try { message = JSON.parse(event.data); } catch { socket.close(); return; }
    if (!connection.ready) {
      if (message?.type !== 'ready' || message.version !== 1 || connections.get(registration.id) !== connection) { socket.close(); return; }
      try { executor.register(registration.id, value => send(socket, value)); } catch { socket.close(); return; }
      connection.ready = true; clearTimeout(connection.timer); status = 'connected'; return;
    }
    if (connections.get(registration.id) !== connection) return;
    if (!Number.isSafeInteger(message?.id) || typeof message.method !== 'string') { socket.close(); return; }
    void executor.dispatch(registration.id, message).then(result => send(socket, { id: message.id, result }), error => send(socket, { id: message.id, error: { code: safeCode(error) } }));
  };
  socket.onerror = () => { status = 'connection_unavailable'; };
  socket.onclose = () => {
    clearTimeout(connection.timer);
    if (connections.get(registration.id) === connection) connections.delete(registration.id);
    void executor.disconnect(registration.id).then(() => {
      if (enabled && desiredConnections.has(registration.id) && !connections.has(registration.id)) retryTimers.set(registration.id, setTimeout(() => connectRegistration(desiredConnections.get(registration.id)), 3000));
    }, () => { status = 'cleanup_unconfirmed'; });
  };
}
function nativeConnect() {
  if (port) return port;
  try { port = chrome.runtime.connectNative(HOST); } catch { status = 'native_host_unavailable'; return; }
  const current = port;
  current.onMessage.addListener(message => {
    if (port !== current) return;
    if (message?.type === 'status') { if (['not_paired', 'paired', 'profile_mismatch', 'invalid_request', 'pairing_closed'].includes(message.code)) status = message.code; return; }
    if (message?.type !== 'connections' || message.version !== 1 || message.profileId !== profileId || !Array.isArray(message.connections)) return;
    const incoming = message.connections.filter(validRegistration).slice(0, 64), ids = new Set(incoming.map(item => item.id));
    desiredConnections.clear(); for (const item of incoming) desiredConnections.set(item.id, item);
    for (const [id, timer] of retryTimers) if (!ids.has(id)) { clearTimeout(timer); retryTimers.delete(id); }
    for (const id of connections.keys()) if (!ids.has(id)) closeConnection(id);
    if (enabled) for (const registration of incoming) connectRegistration(registration);
    if (enabled && !incoming.length) status = 'paired';
  });
  current.onDisconnect.addListener(() => {
    // Read lastError to acknowledge it, without exposing host diagnostics.
    void chrome.runtime.lastError; if (port !== current) return;
    port = undefined; status = 'native_host_unavailable'; desiredConnections.clear();
    for (const timer of retryTimers.values()) clearTimeout(timer); retryTimers.clear();
    for (const id of [...connections.keys()]) closeConnection(id);
    clearTimeout(reconnect); if (enabled) reconnect = setTimeout(nativeConnect, 3000);
  });
  try { current.postMessage({ type: 'hello', version: 1, profileId }); } catch { status = 'native_host_unavailable'; } return current;
}
async function runtimeMessage(message) {
  if (message?.action === 'status') return { status, enabled, connections: [...connections.values()].filter(item => item.ready).length };
  if (message?.action === 'pair') {
    enabled = true; await chrome.storage.local.set({ enabled: true });
    const native = nativeConnect();
    if (native) { try { native.postMessage({ type: 'pair', profileId }); } catch { status = 'native_host_unavailable'; } }
    return { status: native ? 'pairing_requested' : 'native_host_unavailable' };
  }
  if (message?.action === 'disconnect') {
    enabled = false; await chrome.storage.local.set({ enabled: false }); clearTimeout(reconnect); desiredConnections.clear();
    for (const timer of retryTimers.values()) clearTimeout(timer); retryTimers.clear();
    try {
      await executor.disconnectAll();
      for (const connection of connections.values()) { clearTimeout(connection.timer); connection.socket.close(); }
      connections.clear(); status = 'disconnected';
    } catch { status = 'cleanup_unconfirmed'; }
    return { status };
  }
  return { status: 'invalid_request' };
}
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.id !== chrome.runtime.id || !sender.url?.startsWith('chrome-extension://' + chrome.runtime.id + '/')) { reply({ status: 'invalid_sender' }); return false; }
  void initialized.then(() => runtimeMessage(message)).then(reply, () => reply({ status: 'initialization_failed' }));
  return true;
});
chrome.alarms.onAlarm.addListener(alarm => {
  if (alarm.name === 'companion-native-reconnect') void initialized.then(() => { if (enabled && !port) nativeConnect(); }).catch(() => {});
});

// Chrome owns the grant. A popup can disappear during its permission dialog;
// background readiness must not depend on that popup surviving to reload us.
async function refreshPopupPermission() {
  await initialized;
  const granted = await chrome.permissions.contains({ permissions: ['webNavigation'] });
  if (granted) executor.enableNavigationTracking(); else executor.disableNavigationTracking();
}
for (const event of [chrome.permissions.onAdded, chrome.permissions.onRemoved]) {
  event?.addListener(change => {
    if (change.permissions?.includes('webNavigation')) void refreshPopupPermission().catch(() => { executor?.disableNavigationTracking(); });
  });
}
