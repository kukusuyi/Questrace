// Requires ImageMagick, macOS iconutil and @resvg/resvg-js (via NODE_PATH).
import {createRequire} from 'node:module'
import {readFileSync, writeFileSync, mkdirSync, mkdtempSync, rmSync} from 'node:fs'
import {resolve, join, dirname} from 'node:path'
import {tmpdir} from 'node:os'
import {spawnSync} from 'node:child_process'

const require = createRequire(import.meta.url)
const {Resvg} = require('@resvg/resvg-js')
const root = resolve(import.meta.dirname, '..')
const source = readFileSync(join(root, 'assets/branding/app-icon.svg'), 'utf8')
const temporary = mkdtempSync(join(tmpdir(), 'questrace-icons-'))
function run(command, args) {
  const result = spawnSync(command, args, {stdio: 'inherit'})
  if (result.error) throw result.error
  if (result.status !== 0) throw Error(`${command} failed`)
}
function render(svg, file) {
  writeFileSync(file, new Resvg(svg, {fitTo: {mode: 'width', value: 1024}}).render().asPng())
}
function resize(input, file, size, opaque = false) {
  mkdirSync(dirname(file), {recursive: true})
  run('magick', [input, '-resize', `${size}x${size}`, '-strip', ...(opaque ? ['-alpha', 'off', `PNG24:${file}`] : [`PNG32:${file}`])])
}
try {
  const full = join(temporary, 'full.png')
  const square = join(temporary, 'square.png')
  const foreground = join(temporary, 'foreground.png')
  render(source, full)
  // iOS applies its own corner mask and requires opaque app icons.
  render(source.replace('rx="232" fill="url(#background)"', 'fill="url(#background)"'), square)
  // Keep the notebook inside Android's adaptive-icon safe area.
  render(source.replace(/  <rect width="1024" height="1024"[^\n]+\n/, '')
    .replace('<g transform="rotate(-11 520 525)">', '<g transform="translate(112.64 112.64) scale(.78)"><g transform="rotate(-11 520 525)">')
    .replace('</svg>', '</g></svg>'), foreground)
  const desktop = join(root, 'desktop/assets')
  resize(full, join(desktop, 'icon.png'), 1024)
  resize(full, join(desktop, 'tray.png'), 64)
  run('magick', [full, '-define', 'icon:auto-resize=256,128,64,48,32,16', join(desktop, 'icon.ico')])
  const iconset = join(temporary, 'icon.iconset')
  for (const size of [16, 32, 128, 256, 512]) {
    resize(full, join(iconset, `icon_${size}x${size}.png`), size)
    resize(full, join(iconset, `icon_${size}x${size}@2x.png`), size * 2)
  }
  run('iconutil', ['-c', 'icns', iconset, '-o', join(desktop, 'icon.icns')])
  const mobile = join(root, 'mobile/flutter_app')
  resize(square, join(mobile, 'assets/app_icon.png'), 1024, true)
  const ios = join(mobile, 'ios/Runner/Assets.xcassets/AppIcon.appiconset')
  const images = JSON.parse(readFileSync(join(ios, 'Contents.json'))).images
  for (const entry of images) {
    const size = Number(entry.size.split('x')[0]) * Number(entry.scale.replace('x', ''))
    resize(square, join(ios, entry.filename), size, true)
  }
  const android = join(mobile, 'android/app/src/main/res')
  for (const [density, scale] of Object.entries({mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4})) {
    resize(full, join(android, `mipmap-${density}/ic_launcher.png`), 48 * scale)
    resize(foreground, join(android, `mipmap-${density}/ic_launcher_foreground.png`), 108 * scale)
  }
  console.log('Generated desktop, iOS and Android icons from assets/branding/app-icon.svg')
} finally {
  rmSync(temporary, {recursive: true, force: true})
}
