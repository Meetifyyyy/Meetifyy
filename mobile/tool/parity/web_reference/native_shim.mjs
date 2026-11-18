// Makes the shipped Capacitor bundle run in headless Chrome as it does in the
// app: injects Capacitor's own native-bridge.js and the plugin headers the
// device would inject (plugin_headers.mjs), behind a fake `androidBridge` that
// answers every plugin call the way the native plugins do. The session lives in
// the fake secure storage, so the bundle boots signed in with a throwaway token
// and talks to the mock API (mock_api.mjs). Nothing real is ever used.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

/**
 * @param {object} o
 * @param {string} o.frontend   path to frontend/
 * @param {Array}  o.headers    output of plugin_headers.mjs
 * @param {{top:number,bottom:number}} o.insets  system bar heights (CSS px)
 * @param {boolean} o.signedIn  seed a session in secure storage
 */
export function buildNativeShim({ frontend, headers, insets, signedIn, offline = false }) {
  const bridge = readFileSync(
    join(frontend, 'node_modules/@capacitor/android/capacitor/src/main/assets/native-bridge.js'),
    'utf8',
  );
  const seed = signedIn
    ? {
        'capacitor-storage_mf.session.refresh': JSON.stringify('mock-refresh-token'),
        'capacitor-storage_mf.session.id': JSON.stringify('mock-session'),
      }
    : {};

  // Runs in the page, before any of its scripts.
  const shim = `
(() => {
  const insets = ${JSON.stringify(insets)};
  const store = Object.assign({}, ${JSON.stringify(seed)});
  const answer = (plugin, method, o) => {
    switch (plugin + '.' + method) {
      case 'SecureStorage.internalGetItem': return { data: o.prefixedKey in store ? store[o.prefixedKey] : null };
      case 'SecureStorage.internalSetItem': store[o.prefixedKey] = o.data; return {};
      case 'SecureStorage.internalRemoveItem': { const had = o.prefixedKey in store; delete store[o.prefixedKey]; return { success: had }; }
      case 'SecureStorage.getPrefixedKeys': return { keys: Object.keys(store).filter((k) => k.startsWith(o.prefix || '')) };
      case 'SecureStorage.clearItemsWithPrefix': for (const k of Object.keys(store)) if (k.startsWith(o.prefix || '')) delete store[k]; return {};
      case 'App.getInfo': return { name: 'Meetifyy', id: 'app.meetifyy.dev', build: '1', version: '99.0.0' };
      case 'App.getState': return { isActive: true };
      case 'App.getLaunchUrl': return {};
      case 'App.getAppLanguage': return { value: 'en' };
      case 'Network.getStatus': return ${offline ? "{ connected: false, connectionType: 'none' }" : "{ connected: true, connectionType: 'wifi' }"};
      case 'PushNotifications.checkPermissions': return { receive: 'granted' };
      case 'PushNotifications.requestPermissions': return { receive: 'granted' };
      case 'PushNotifications.listChannels': return { channels: [] };
      case 'PushNotifications.getDeliveredNotifications': return { notifications: [] };
      case 'SystemUi.getInsets': return insets;
      case 'InstagramStories.isAvailable': return { available: false };
      case 'CapacitorCookies.getCookies': return {};
      default: return {};
    }
  };
  window.__nativeCalls = [];
  window.androidBridge = {
    postMessage(json) {
      const call = JSON.parse(json);
      window.__nativeCalls.push(call.pluginId + '.' + call.methodName);
      if (call.callbackId === '-1' || call.methodName === 'addListener') return;
      const header = (window.Capacitor.PluginHeaders || []).find((h) => h.name === call.pluginId);
      const rtype = header && (header.methods.find((m) => m.name === call.methodName) || {}).rtype;
      if (rtype === 'none') return;
      const data = answer(call.pluginId, call.methodName, call.options || {});
      setTimeout(() => window.Capacitor.fromNative({
        callbackId: call.callbackId, pluginId: call.pluginId, methodName: call.methodName, success: true, data,
      }), 0);
    },
  };
  window.Capacitor = { DEBUG: false, isLoggingEnabled: false, Plugins: {} };
  // The native splash has already gone (MainActivity sets this flag as it
  // fades); without it the opening screen waits at opacity 0 for ever.
  window.__meetifyySplashExited = true;
  window.WEBVIEW_SERVER_URL = location.origin;
  // The native plugin sets these as soon as the WebView exists; here the root
  // element appears after this script runs.
  const applyInsets = () => {
    const root = document.documentElement;
    if (!root) return false;
    root.style.setProperty('--status-bar-inset', insets.top + 'px');
    root.style.setProperty('--navigation-bar-inset', insets.bottom + 'px');
    return true;
  };
  if (!applyInsets()) new MutationObserver((_, o) => { if (applyInsets()) o.disconnect(); }).observe(document, { childList: true });
})();
`;
  const pluginJs = headers
    .map(
      ({ name, methods }) => `(function (w) {
  var a = (w.Capacitor = w.Capacitor || {}); var p = (a.Plugins = a.Plugins || {}); var t = (p['${name}'] = {});
  t.addListener = function (e, cb) { return w.Capacitor.addListener('${name}', e, cb); };
${methods
  .filter((m) => m.name !== 'addListener' && m.name !== 'removeListener')
  .map((m) =>
    m.rtype === 'promise'
      ? `  t['${m.name}'] = function (o) { return w.Capacitor.nativePromise('${name}', '${m.name}', o); };`
      : `  t['${m.name}'] = function (o, cb) { return w.Capacitor.nativeCallback('${name}', '${m.name}', o, cb); };`,
  )
  .join('\n')}
})(window);`,
    )
    .join('\n');

  return `${shim}\n${bridge}\n${pluginJs}\nwindow.Capacitor.PluginHeaders = ${JSON.stringify(headers)};\n`;
}
