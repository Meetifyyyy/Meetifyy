// Usage: node plugin_headers.mjs <frontend-dir> > plugin-headers.json
// Builds window.Capacitor.PluginHeaders exactly as Capacitor's JSExport does on
// the device: one {name, methods: [{name, rtype}]} per registered plugin, from
// the @CapacitorPlugin / @PluginMethod annotations in the plugins' Java sources
// (Capacitor's four built-ins, the npm plugins in capacitor.plugins.json, and
// the app's own plugins), each with the public methods it inherits from
// Capacitor's base Plugin class (PluginHandle indexes Class.getMethods()).
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';

const frontend = process.argv[2];
if (!frontend) throw new Error('usage: node plugin_headers.mjs <frontend-dir>');

const javaFiles = (dir) =>
  readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? javaFiles(path) : name.endsWith('.java') ? [path] : [];
  });

const core = join(frontend, 'node_modules/@capacitor/android/capacitor/src/main/java/com/getcapacitor/plugin');
const sources = [
  ...['CapacitorCookies', 'WebView', 'CapacitorHttp', 'SystemBars'].map((n) => join(core, `${n}.java`)),
  ...JSON.parse(readFileSync(join(frontend, 'android/app/src/main/assets/capacitor.plugins.json'), 'utf8')).flatMap(
    ({ pkg, classpath }) => {
      const file = `${classpath.split('.').pop()}.java`;
      return javaFiles(join(frontend, 'node_modules', pkg, 'android/src')).filter((p) => p.endsWith(`/${file}`));
    },
  ),
  ...javaFiles(join(frontend, 'android/app/src/main/java')).filter((p) =>
    readFileSync(p, 'utf8').includes('@CapacitorPlugin'),
  ),
];

const pluginMethods = (src) => {
  const methods = [];
  const re = /@PluginMethod(?:\s*\(([^)]*)\))?\s+(?:@\w+\s+)*public\s+\w+\s+(\w+)\s*\(/g;
  for (let m; (m = re.exec(src)); ) {
    const args = m[1] ?? '';
    const rtype = /RETURN_CALLBACK/.test(args) ? 'callback' : /RETURN_NONE/.test(args) ? 'none' : 'promise';
    methods.push({ name: m[2], rtype });
  }
  return methods;
};
const base = pluginMethods(
  readFileSync(join(frontend, 'node_modules/@capacitor/android/capacitor/src/main/java/com/getcapacitor/Plugin.java'), 'utf8'),
);
if (!base.some((m) => m.name === 'addListener')) throw new Error('base Plugin methods not found');

const headers = sources.map((path) => {
  const src = readFileSync(path, 'utf8');
  // PluginHandle: the annotation's name, else the class's simple name.
  const block = /@CapacitorPlugin([\s\S]*?)\bclass\s+(\w+)/.exec(src);
  if (!block) throw new Error(`no @CapacitorPlugin in ${path}`);
  const name = /\bname\s*=\s*"([^"]+)"/.exec(block[1])?.[1] ?? block[2];
  const own = pluginMethods(src);
  if (!own.length) throw new Error(`no @PluginMethod in ${path}`);
  const methods = [...own, ...base.filter((b) => !own.some((m) => m.name === b.name))];
  return { name, methods };
});
process.stdout.write(JSON.stringify(headers, null, 1) + '\n');
