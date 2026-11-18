#!/usr/bin/env node
/**
 * Generates the Flutter app's icon set from the icons the website actually renders.
 *
 *   node mobile/tool/icons/generate_icons.mjs          # write
 *   node mobile/tool/icons/generate_icons.mjs --check  # fail if the output is stale
 *
 * Sources (all from frontend/src, discovered, not listed by hand):
 *   - every component exported by shared/components/icons/index.jsx (the app's
 *     central Hugeicons set),
 *   - every Heroicon imported anywhere under frontend/src (24 outline/solid,
 *     20/16 solid),
 *   - the hand-drawn navigation icons in layout/CampusIcon.jsx, CrewIcon.jsx
 *     and MessageIcon.jsx.
 *
 * Each icon is rendered with React's server renderer from the frontend's own
 * node_modules, so the paths are exactly the SVG the website draws. It is
 * rendered twice with different `strokeWidth` props: an element whose stroke
 * follows the prop is marked `inheritsStrokeWidth` (a call site can change it,
 * as on the web); one that keeps its own width is fixed.
 *
 * Output:
 *   packages/meetifyy_ui/lib/src/icons/meetifyy_icons.g.dart  (path data)
 *   mobile/tool/icons/icons-manifest.json                      (what came from where)
 * Beyond plain shapes the generator understands, and proves, three things the
 * web relies on:
 *   - cut-out masks (a white full-size rect plus black shapes): emitted as
 *     `cutouts`, painted with BlendMode.dstOut inside one layer;
 *   - a circle filled and stroked in one colour whose radius shrinks as the
 *     stroke grows (the Campus tassel): it is exactly a disc of radius
 *     r + strokeWidth/2 at every width, so it is emitted as that disc;
 *   - stylesheet rules that restyle icon parts (CSS_OVERRIDES): a static render
 *     cannot see them, so they are applied here, and the generator fails if
 *     the quoted rule is no longer in its stylesheet.
 * Anything else it cannot draw faithfully (gradients, transforms, other masks)
 * is listed under "complex" in the manifest, written as SVG to
 * packages/meetifyy_ui/assets/icons/, and the run fails unless --allow-complex.
 */

import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import fs from 'node:fs';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const mobile = path.resolve(here, '..', '..');
const repo = path.resolve(mobile, '..');
const frontend = path.join(repo, 'frontend');
const src = path.join(frontend, 'src');
const requireFromFrontend = createRequire(path.join(frontend, 'package.json'));
const esbuild = requireFromFrontend('esbuild');

const OUT_DART = path.join(mobile, 'packages/meetifyy_ui/lib/src/icons/meetifyy_icons.g.dart');
const OUT_MANIFEST = path.join(here, 'icons-manifest.json');
const OUT_COMPLEX_DIR = path.join(mobile, 'packages/meetifyy_ui/assets/icons');
const LAYOUT_ICON_FILES = ['layout/CampusIcon.jsx', 'layout/CrewIcon.jsx', 'layout/MessageIcon.jsx'];
const HEROICON_SETS = {
  '@heroicons/react/24/outline': 'Outline',
  '@heroicons/react/24/solid': 'Solid',
  '@heroicons/react/20/solid': 'Solid20',
  '@heroicons/react/16/solid': 'Solid16',
};
const ALIASES = {
  '@core': 'src/core',
  '@platform': 'src/platform',
  '@config': 'src/config',
  '@stores': 'src/shared/stores',
  '@shared': 'src/shared',
  '@layout': 'src/layout',
  '@features': 'src/features',
  '@styles': 'src/styles',
  '@constants': 'src/constants',
  '@assets': 'src/assets',
};
const PROBE_STROKE = 3.25; // a width no icon uses, to tell inherited strokes from fixed ones

/*
 * Stylesheet rules that restyle parts of an icon. Each quotes its rule; the run
 * fails if the rule is no longer in the file, so a change on the web is noticed.
 * `child` is the 1-based position among the <svg>'s children (CSS nth-child).
 */
const CSS_OVERRIDES = [
  {
    css: 'layout/CrewIcon.module.css',
    rule: '.crew > path:nth-child(2) { stroke-width: 2; }',
    icons: ['navCrewOutline', 'navCrewSolid'],
    child: 2,
    apply: (el) => ({ ...el, strokeWidth: 2, inheritsStrokeWidth: false }),
  },
  {
    css: 'layout/CrewIcon.module.css',
    rule: '.solid > path:nth-child(2) { stroke: var(--color-bg-white); }',
    icons: ['navCrewSolid'],
    child: 2,
    apply: (el) => ({ ...el, stroke: { kind: 'token', name: 'color-bg-white', argb: '0xFFFFFFFF' } }),
  },
];

const normaliseCss = (text) =>
  text
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/\s+/g, ' ')
    .replace(/\s*([{};:>])\s*/g, '$1')
    .trim();

function checkCssOverrides() {
  for (const o of CSS_OVERRIDES) {
    const text = normaliseCss(fs.readFileSync(path.join(src, o.css), 'utf8'));
    if (!text.includes(normaliseCss(o.rule))) {
      throw new Error(`${o.css} no longer contains "${o.rule}"; update CSS_OVERRIDES to match the web`);
    }
  }
}

// ---------------------------------------------------------------------------
// Discovery

function walk(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.name === 'node_modules' || entry.name === '__tests__') continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, out);
    else if (/\.(jsx?|tsx?)$/.test(entry.name)) out.push(full);
  }
  return out;
}

function discoverHeroicons() {
  const found = new Map(); // `${module}:${name}` -> { module, name }
  const importRe = /import\s*\{([^}]*)\}\s*from\s*['"](@heroicons\/react\/[^'"]+)['"]/g;
  for (const file of walk(src)) {
    const text = fs.readFileSync(file, 'utf8');
    for (const match of text.matchAll(importRe)) {
      const module = match[2];
      if (!HEROICON_SETS[module]) throw new Error(`unhandled Heroicons set ${module} in ${file}`);
      for (const raw of match[1].split(',')) {
        const name = raw.replace(/\s+as\s+\w+/, '').trim();
        if (name) found.set(`${module}:${name}`, { module, name });
      }
    }
  }
  return [...found.values()].sort((a, b) => `${a.module}${a.name}`.localeCompare(`${b.module}${b.name}`));
}

// ---------------------------------------------------------------------------
// Bundle and render

const cssModulePlugin = {
  name: 'css-as-class-proxy',
  setup(build) {
    build.onResolve({ filter: /\.css$/ }, (args) => ({ path: args.path, namespace: 'css-proxy' }));
    build.onLoad({ filter: /.*/, namespace: 'css-proxy' }, () => ({
      contents: 'export default new Proxy({}, { get: (_t, key) => String(key) });',
      loader: 'js',
    }));
  },
};

async function loadModules(heroicons) {
  const lines = [
    `export * as shared from ${JSON.stringify(path.join(src, 'shared/components/icons/index.jsx'))};`,
    ...LAYOUT_ICON_FILES.map((f, i) => `export * as layout${i} from ${JSON.stringify(path.join(src, f))};`),
    ...Object.keys(HEROICON_SETS).map((m, i) => `export * as hero${i} from ${JSON.stringify(m)};`),
    `export { default as React } from 'react';`,
    `export { renderToStaticMarkup } from 'react-dom/server';`,
  ];
  const result = await esbuild.build({
    stdin: { contents: lines.join('\n'), resolveDir: frontend, loader: 'js' },
    bundle: true,
    write: false,
    platform: 'node',
    format: 'cjs',
    jsx: 'automatic',
    loader: { '.js': 'jsx', '.jsx': 'jsx', '.png': 'empty', '.webp': 'empty', '.svg': 'empty' },
    alias: Object.fromEntries(Object.entries(ALIASES).map(([k, v]) => [k, path.join(frontend, v)])),
    nodePaths: [path.join(frontend, 'node_modules')],
    define: { 'process.env.NODE_ENV': '"production"', 'import.meta.env': '{}' },
    plugins: [cssModulePlugin],
    logLevel: 'silent',
  });
  const code = result.outputFiles[0].text;
  const module = { exports: {} };
  const nodeRequire = createRequire(import.meta.url);
  new Function('module', 'exports', 'require', code)(module, module.exports, nodeRequire);
  const mod = module.exports;
  const heroByModule = Object.fromEntries(Object.keys(HEROICON_SETS).map((m, i) => [m, mod[`hero${i}`]]));
  return { mod, heroByModule, heroicons };
}

function isComponent(value) {
  return typeof value === 'function' || (value && typeof value === 'object' && value.$$typeof);
}

function render(mod, Component, props) {
  return mod.renderToStaticMarkup(mod.React.createElement(Component, props));
}

// ---------------------------------------------------------------------------
// SVG parsing (the markup is React's own output, so a small parser is enough)

const ENTITIES = { '&amp;': '&', '&quot;': '"', '&#x27;': "'", '&#39;': "'", '&lt;': '<', '&gt;': '>' };
const decode = (s) => s.replace(/&(amp|quot|#x27|#39|lt|gt);/g, (m) => ENTITIES[m]);

function parseSvg(markup) {
  const root = { tag: '#root', attrs: {}, children: [] };
  const stack = [root];
  const tagRe = /<(\/?)([a-zA-Z][\w:-]*)((?:\s+[\w:-]+="[^"]*")*)\s*(\/?)>/g;
  for (const m of markup.matchAll(tagRe)) {
    const [, closing, tag, rawAttrs, selfClosing] = m;
    if (closing) {
      stack.pop();
      continue;
    }
    const attrs = {};
    for (const a of rawAttrs.matchAll(/([\w:-]+)="([^"]*)"/g)) attrs[a[1]] = decode(a[2]);
    const node = { tag, attrs, children: [] };
    stack[stack.length - 1].children.push(node);
    if (!selfClosing) stack.push(node);
  }
  const svg = root.children.find((n) => n.tag === 'svg');
  if (!svg) throw new Error(`no <svg> in: ${markup.slice(0, 120)}`);
  return svg;
}

const SHAPES = new Set(['path', 'circle', 'ellipse', 'rect', 'line', 'polyline', 'polygon']);
const INHERITED = ['fill', 'stroke', 'stroke-width', 'stroke-linecap', 'stroke-linejoin', 'stroke-miterlimit', 'fill-rule', 'clip-rule'];

const num = (v, d = 0) => (v === undefined ? d : Number.parseFloat(v));
const fmt = (n) => Number(n.toFixed(4)).toString();

function shapeToPath(tag, a) {
  switch (tag) {
    case 'path':
      return a.d;
    case 'circle':
    case 'ellipse': {
      const cx = num(a.cx), cy = num(a.cy);
      const rx = tag === 'circle' ? num(a.r) : num(a.rx);
      const ry = tag === 'circle' ? num(a.r) : num(a.ry);
      return `M${fmt(cx - rx)} ${fmt(cy)}A${fmt(rx)} ${fmt(ry)} 0 1 0 ${fmt(cx + rx)} ${fmt(cy)}A${fmt(rx)} ${fmt(ry)} 0 1 0 ${fmt(cx - rx)} ${fmt(cy)}Z`;
    }
    case 'rect': {
      const x = num(a.x), y = num(a.y), w = num(a.width), h = num(a.height);
      let rx = a.rx !== undefined ? num(a.rx) : a.ry !== undefined ? num(a.ry) : 0;
      let ry = a.ry !== undefined ? num(a.ry) : rx;
      rx = Math.min(rx, w / 2);
      ry = Math.min(ry, h / 2);
      if (!rx && !ry) return `M${fmt(x)} ${fmt(y)}H${fmt(x + w)}V${fmt(y + h)}H${fmt(x)}Z`;
      return [
        `M${fmt(x + rx)} ${fmt(y)}`,
        `H${fmt(x + w - rx)}A${fmt(rx)} ${fmt(ry)} 0 0 1 ${fmt(x + w)} ${fmt(y + ry)}`,
        `V${fmt(y + h - ry)}A${fmt(rx)} ${fmt(ry)} 0 0 1 ${fmt(x + w - rx)} ${fmt(y + h)}`,
        `H${fmt(x + rx)}A${fmt(rx)} ${fmt(ry)} 0 0 1 ${fmt(x)} ${fmt(y + h - ry)}`,
        `V${fmt(y + ry)}A${fmt(rx)} ${fmt(ry)} 0 0 1 ${fmt(x + rx)} ${fmt(y)}Z`,
      ].join('');
    }
    case 'line':
      return `M${fmt(num(a.x1))} ${fmt(num(a.y1))}L${fmt(num(a.x2))} ${fmt(num(a.y2))}`;
    case 'polyline':
    case 'polygon': {
      const pts = (a.points || '').trim().split(/[\s,]+/).map(Number);
      let d = '';
      for (let i = 0; i + 1 < pts.length; i += 2) d += `${i === 0 ? 'M' : 'L'}${fmt(pts[i])} ${fmt(pts[i + 1])}`;
      return tag === 'polygon' ? `${d}Z` : d;
    }
    default:
      throw new Error(`not a shape: ${tag}`);
  }
}

const isWhite = (v) => ['#fff', '#ffffff', 'white'].includes((v || '').toLowerCase());
const isBlackOrNone = (v) => v === undefined || ['#000', '#000000', 'black', 'none'].includes(v.toLowerCase());

/**
 * A luminance mask of the form "white rect over the whole view box, then black
 * shapes" keeps everything except those shapes: returns them as cut-outs, or
 * null if the mask is anything else.
 */
function cutoutsOf(mask, viewBox) {
  const [vx, vy, vw, vh] = viewBox;
  const [first, ...rest] = mask.children;
  if (!first || first.tag !== 'rect' || !isWhite(first.attrs.fill)) return null;
  const covers =
    num(first.attrs.x) <= vx && num(first.attrs.y) <= vy &&
    num(first.attrs.x) + num(first.attrs.width) >= vx + vw && num(first.attrs.y) + num(first.attrs.height) >= vy + vh;
  if (!covers || rest.length === 0) return null;
  if ((mask.attrs.maskUnits || 'objectBoundingBox') !== 'userSpaceOnUse') return null;
  const shapes = [];
  for (const node of rest) {
    const a = node.attrs;
    if (!SHAPES.has(node.tag) || a.transform || a.mask || !isBlackOrNone(a.fill) || !isBlackOrNone(a.stroke)) return null;
    shapes.push({
      d: shapeToPath(node.tag, a),
      fill: a.fill && a.fill !== 'none',
      stroke: a.stroke && a.stroke !== 'none',
      strokeWidth: num(a['stroke-width'], 1),
      cap: a['stroke-linecap'] || 'butt',
      join: a['stroke-linejoin'] || 'miter',
      evenOdd: (a['fill-rule'] || 'nonzero') === 'evenodd',
    });
  }
  return shapes;
}

/** Flattens the SVG into drawable elements, or returns a reason it is complex. */
function flatten(svg) {
  const reasons = [];
  const elements = [];
  const viewBox = (svg.attrs.viewBox || '0 0 24 24').split(/[\s,]+/).map(Number);
  const masks = new Map();
  for (const defs of svg.children.filter((n) => n.tag === 'defs')) {
    for (const node of defs.children) {
      if (node.tag === 'mask' && node.attrs.id) masks.set(node.attrs.id, node);
      else reasons.push(`<${node.tag}> in <defs>`);
    }
  }
  const visit = (node, inherited, opacity) => {
    const a = node.attrs;
    if (node.tag === 'defs') return;
    if (a.transform) reasons.push(`transform on <${node.tag}>`);
    if (a['clip-path'] || a.filter) reasons.push(`clip/filter on <${node.tag}>`);
    let cutouts = [];
    if (a.mask) {
      const id = /^url\(#([^)]+)\)$/.exec(a.mask)?.[1];
      const found = id && masks.has(id) ? cutoutsOf(masks.get(id), viewBox) : null;
      if (found) cutouts = found;
      else reasons.push(`unsupported mask on <${node.tag}>`);
    }
    for (const [key, value] of Object.entries(a)) if (key !== 'mask' && /url\(/.test(value)) reasons.push('url() reference');
    const own = { ...inherited };
    for (const key of INHERITED) if (a[key] !== undefined) own[key] = a[key];
    if (a.color !== undefined) own.color = a.color;
    const op = opacity * num(a.opacity, 1);
    if (node.tag === 'svg' || node.tag === 'g') {
      for (const child of node.children) visit(child, own, op);
      return;
    }
    if (!SHAPES.has(node.tag)) {
      if (node.tag !== 'title' && node.tag !== 'desc') reasons.push(`<${node.tag}>`);
      return;
    }
    elements.push({
      d: shapeToPath(node.tag, a),
      circle: node.tag === 'circle' ? { cx: num(a.cx), cy: num(a.cy), r: num(a.r) } : null,
      cutouts,
      attrs: own,
      opacity: op,
      fillOpacity: num(a['fill-opacity'], 1),
      strokeOpacity: num(a['stroke-opacity'], 1),
    });
  };
  visit(svg, { fill: 'black' }, 1);
  return { elements, reasons: [...new Set(reasons)], directChildren: svg.children.filter((n) => n.tag !== 'defs') };
}

const circlePath = (cx, cy, r) =>
  `M${fmt(cx - r)} ${fmt(cy)}A${fmt(r)} ${fmt(r)} 0 1 0 ${fmt(cx + r)} ${fmt(cy)}A${fmt(r)} ${fmt(r)} 0 1 0 ${fmt(cx - r)} ${fmt(cy)}Z`;

function hexToArgb(value) {
  const hex = value.trim().toLowerCase();
  if (/^#[0-9a-f]{6}$/.test(hex)) return `0xFF${hex.slice(1).toUpperCase()}`;
  if (/^#[0-9a-f]{3}$/.test(hex)) return `0xFF${[...hex.slice(1)].map((c) => c + c).join('').toUpperCase()}`;
  return null;
}

function paintOf(value) {
  if (value === undefined || value === 'none' || value === 'transparent') return { kind: 'none' };
  if (value === 'currentColor') return { kind: 'current' };
  // A theme colour, e.g. var(--color-bg-white, #ffffff): resolved per theme in
  // Flutter (IconPaint.token), with the CSS fallback kept for safety.
  const token = /^var\(--([\w-]+)\s*,\s*([^)]+)\)$/.exec(value.trim());
  if (token && hexToArgb(token[2])) return { kind: 'token', name: token[1], argb: hexToArgb(token[2]) };
  const hex = value.trim().toLowerCase();
  if (/^#[0-9a-f]{6}$/.test(hex)) return { kind: 'color', argb: `0xFF${hex.slice(1).toUpperCase()}` };
  if (/^#[0-9a-f]{3}$/.test(hex)) return { kind: 'color', argb: `0xFF${[...hex.slice(1)].map((c) => c + c).join('').toUpperCase()}` };
  if (hex === 'black') return { kind: 'color', argb: '0xFF000000' };
  if (hex === 'white') return { kind: 'color', argb: '0xFFFFFFFF' };
  return { kind: 'unsupported', value };
}

/** Builds one icon's data from its two renders. */
function describe(markupDefault, markupProbe) {
  const svgA = parseSvg(markupDefault);
  const svgB = parseSvg(markupProbe);
  const a = flatten(svgA);
  const b = flatten(svgB);
  const viewBox = (svgA.attrs.viewBox || '0 0 24 24').split(/[\s,]+/).map(Number);
  const reasons = [...a.reasons];
  if (a.elements.length !== b.elements.length) reasons.push('structure changes with strokeWidth');
  const elements = a.elements.map((el, i) => {
    // Inherited from the <svg>/<g> ancestors (SVG's initial fill is black).
    const fill = paintOf(el.attrs.fill);
    const stroke = paintOf(el.attrs.stroke);
    for (const p of [fill, stroke]) if (p.kind === 'unsupported') reasons.push(`colour ${p.value}`);
    const widthA = num(el.attrs['stroke-width'], 1);
    const other = b.elements[i];
    const widthB = other ? num(other.attrs['stroke-width'], 1) : widthA;
    let d = el.d;
    let finalStroke = stroke;
    if (other && other.d !== el.d) {
      // Geometry that moves with the stroke width. The one provable case: a
      // circle filled and stroked in one colour whose outer edge r + w/2 stays
      // put, which is a disc of that radius at every width.
      const ca = el.circle;
      const cb = other.circle;
      const sameColour = fill.kind === stroke.kind && fill.argb === stroke.argb && fill.name === stroke.name;
      if (ca && cb && ca.cx === cb.cx && ca.cy === cb.cy && sameColour &&
          Math.abs(ca.r + widthA / 2 - (cb.r + widthB / 2)) < 1e-9) {
        d = circlePath(ca.cx, ca.cy, ca.r + widthA / 2);
        finalStroke = { kind: 'none' };
      } else {
        reasons.push('geometry changes with strokeWidth');
      }
    }
    return {
      d,
      fill,
      stroke: finalStroke,
      cutouts: el.cutouts,
      strokeWidth: widthA,
      inheritsStrokeWidth: finalStroke.kind !== 'none' && widthA !== widthB,
      cap: el.attrs['stroke-linecap'] || 'butt',
      join: el.attrs['stroke-linejoin'] || 'miter',
      miterLimit: num(el.attrs['stroke-miterlimit'], 4),
      evenOdd: (el.attrs['fill-rule'] || 'nonzero') === 'evenodd',
      opacity: el.opacity,
      fillOpacity: el.fillOpacity,
      strokeOpacity: el.strokeOpacity,
    };
  });
  const inherited = elements.filter((e) => e.inheritsStrokeWidth).map((e) => e.strokeWidth);
  return {
    viewBox,
    defaultStrokeWidth: inherited.length ? inherited[0] : null,
    elements,
    directChildren: a.directChildren,
    reasons: [...new Set(reasons)],
  };
}

/** Applies the CSS_OVERRIDES that target [entry]. */
function applyCssOverrides(entry) {
  for (const o of CSS_OVERRIDES) {
    if (!o.icons.includes(entry.dartName)) continue;
    const { elements, directChildren } = entry.data;
    if (directChildren.length !== elements.length || directChildren[o.child - 1]?.tag !== 'path') {
      throw new Error(`${entry.dartName}: "${o.rule}" no longer matches the icon's structure`);
    }
    elements[o.child - 1] = o.apply(elements[o.child - 1]);
  }
  const inherited = entry.data.elements.filter((e) => e.inheritsStrokeWidth).map((e) => e.strokeWidth);
  entry.data.defaultStrokeWidth = inherited.length ? inherited[0] : null;
}

// ---------------------------------------------------------------------------
// Naming and Dart output

const lowerFirst = (s) => s.charAt(0).toLowerCase() + s.slice(1);
const dartString = (s) => `'${s.replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/\$/g, '\\$')}'`;

function dartPaint(p) {
  if (p.kind === 'none') return 'IconPaint.none';
  if (p.kind === 'current') return 'IconPaint.current';
  if (p.kind === 'token') return `IconPaint.token(${dartString(p.name)}, Color(${p.argb}))`;
  return `IconPaint.color(Color(${p.argb}))`;
}

const CAPS = { butt: 'StrokeCap.butt', round: 'StrokeCap.round', square: 'StrokeCap.square' };
const JOINS = { miter: 'StrokeJoin.miter', round: 'StrokeJoin.round', bevel: 'StrokeJoin.bevel' };

function dartIcon(entry) {
  const els = entry.data.elements.map((e) => {
    const parts = [`d: ${dartString(e.d)}`];
    if (e.fill.kind !== 'none') parts.push(`fill: ${dartPaint(e.fill)}`);
    if (e.stroke.kind !== 'none') {
      parts.push(`stroke: ${dartPaint(e.stroke)}`, `strokeWidth: ${fmt(e.strokeWidth)}`);
      if (e.inheritsStrokeWidth) parts.push('inheritsStrokeWidth: true');
      if (e.cap !== 'butt') parts.push(`cap: ${CAPS[e.cap]}`);
      if (e.join !== 'miter') parts.push(`join: ${JOINS[e.join]}`);
      if (e.miterLimit !== 4) parts.push(`miterLimit: ${fmt(e.miterLimit)}`);
    }
    if (e.evenOdd) parts.push('evenOdd: true');
    if (e.opacity !== 1) parts.push(`opacity: ${fmt(e.opacity)}`);
    if (e.fillOpacity !== 1) parts.push(`fillOpacity: ${fmt(e.fillOpacity)}`);
    if (e.strokeOpacity !== 1) parts.push(`strokeOpacity: ${fmt(e.strokeOpacity)}`);
    if (e.cutouts && e.cutouts.length) {
      const cuts = e.cutouts.map((c) => {
        const cp = [`d: ${dartString(c.d)}`];
        if (c.fill) cp.push('fill: true');
        if (c.stroke) {
          cp.push('stroke: true', `strokeWidth: ${fmt(c.strokeWidth)}`);
          if (c.cap !== 'butt') cp.push(`cap: ${CAPS[c.cap]}`);
          if (c.join !== 'miter') cp.push(`join: ${JOINS[c.join]}`);
        }
        if (c.evenOdd) cp.push('evenOdd: true');
        return `IconCutout(${cp.join(', ')})`;
      });
      parts.push(`cutouts: [${cuts.join(', ')}]`);
    }
    return `      IconElement(${parts.join(', ')}),`;
  });
  const [x, y, w, h] = entry.data.viewBox;
  return [
    `  /// \`${entry.source}\` · ${entry.export}`,
    `  static const ${entry.dartName} = IconPathData(`,
    `    name: ${dartString(entry.dartName)},`,
    `    viewBox: Rect.fromLTWH(${fmt(x)}, ${fmt(y)}, ${fmt(w)}, ${fmt(h)}),`,
    ...(entry.data.defaultStrokeWidth !== null ? [`    defaultStrokeWidth: ${fmt(entry.data.defaultStrokeWidth)},`] : []),
    '    elements: [',
    ...els,
    '    ],',
    '  );',
  ].join('\n');
}

// ---------------------------------------------------------------------------

async function main() {
  const check = process.argv.includes('--check');
  const allowComplex = process.argv.includes('--allow-complex');
  checkCssOverrides();
  const heroicons = discoverHeroicons();
  const { mod, heroByModule } = await loadModules(heroicons);

  const entries = [];
  const add = (source, exportName, Component, dartName, defaults = {}) => {
    const a = render(mod, Component, { ...defaults });
    const b = render(mod, Component, { ...defaults, strokeWidth: PROBE_STROKE });
    entries.push({ source, export: exportName, dartName, data: describe(a, b) });
  };

  for (const [name, value] of Object.entries(mod.shared).sort(([x], [y]) => x.localeCompare(y))) {
    if (isComponent(value)) add('shared/components/icons/index.jsx', name, value, lowerFirst(name));
  }
  LAYOUT_ICON_FILES.forEach((file, i) => {
    for (const [name, value] of Object.entries(mod[`layout${i}`]).sort(([x], [y]) => x.localeCompare(y))) {
      if (isComponent(value)) add(file, name, value, `nav${name}`);
    }
  });
  for (const { module, name } of heroicons) {
    const Component = heroByModule[module][name];
    if (!Component) throw new Error(`${module} has no ${name}`);
    add(module, name, Component, `hero${name.replace(/Icon$/, '')}${HEROICON_SETS[module]}`);
  }

  for (const e of entries) applyCssOverrides(e);
  for (const o of CSS_OVERRIDES) {
    for (const name of o.icons) {
      if (!entries.some((e) => e.dartName === name)) throw new Error(`CSS_OVERRIDES names unknown icon ${name}`);
    }
  }

  const seen = new Set();
  for (const e of entries) {
    if (seen.has(e.dartName)) throw new Error(`duplicate icon name ${e.dartName}`);
    seen.add(e.dartName);
  }

  const simple = entries.filter((e) => e.data.reasons.length === 0);
  const complex = entries.filter((e) => e.data.reasons.length > 0);

  const dart = [
    '// GENERATED by mobile/tool/icons/generate_icons.mjs from the icons the website',
    '// renders (frontend/src). Do not edit; run the generator. See mobile/docs/05-design-system.md §5.',
    '',
    "import 'dart:ui';",
    '',
    "import 'icon_path_data.dart';",
    '',
    '/// Every icon the app draws, as path data identical to the website\'s SVG.',
    'abstract final class MeetifyyIcons {',
    simple.map(dartIcon).join('\n\n'),
    '',
    '  /// Every icon above, in name order (tests and the Component Lab).',
    '  static const all = <IconPathData>[',
    ...simple.map((e) => `    ${e.dartName},`),
    '  ];',
    '}',
    '',
  ].join('\n');

  const manifest = {
    generator: 'mobile/tool/icons/generate_icons.mjs',
    counts: { total: entries.length, pathData: simple.length, complex: complex.length },
    icons: simple.map((e) => ({ dart: e.dartName, source: e.source, export: e.export })),
    complex: complex.map((e) => ({ dart: e.dartName, source: e.source, export: e.export, reasons: e.data.reasons })),
  };
  const manifestText = `${JSON.stringify(manifest, null, 2)}\n`;

  if (check) {
    const stale = [];
    if (!fs.existsSync(OUT_DART) || fs.readFileSync(OUT_DART, 'utf8') !== dart) stale.push(OUT_DART);
    if (!fs.existsSync(OUT_MANIFEST) || fs.readFileSync(OUT_MANIFEST, 'utf8') !== manifestText) stale.push(OUT_MANIFEST);
    if (stale.length) {
      console.error(`icons are stale; run node mobile/tool/icons/generate_icons.mjs\n  ${stale.join('\n  ')}`);
      process.exit(1);
    }
    console.log(`icons up to date (${simple.length} path-data, ${complex.length} complex)`);
    return;
  }

  fs.mkdirSync(path.dirname(OUT_DART), { recursive: true });
  fs.writeFileSync(OUT_DART, dart);
  fs.writeFileSync(OUT_MANIFEST, manifestText);
  if (complex.length) {
    fs.mkdirSync(OUT_COMPLEX_DIR, { recursive: true });
    for (const e of complex) {
      const Component = e.source.startsWith('@heroicons')
        ? heroByModule[e.source][e.export]
        : e.source.startsWith('shared/')
          ? mod.shared[e.export]
          : mod[`layout${LAYOUT_ICON_FILES.indexOf(e.source)}`][e.export];
      fs.writeFileSync(path.join(OUT_COMPLEX_DIR, `${e.dartName}.svg`), render(mod, Component, {}));
    }
  }
  console.log(`wrote ${simple.length} path-data icons and ${complex.length} complex icons`);
  for (const e of complex) console.log(`  complex: ${e.dartName} (${e.data.reasons.join(', ')})`);
  if (complex.length && !allowComplex) {
    console.error('complex icons need a decision (painter support or a vector asset); rerun with --allow-complex to accept');
    process.exit(1);
  }
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
