#!/usr/bin/env node
// Build on this computer, then install on already authorized USB / wireless devices.
import { spawn } from 'node:child_process'
import { X509Certificate } from 'node:crypto'
import {
  closeSync, copyFileSync, existsSync, mkdirSync, openSync, readFileSync,
  rmSync, writeFileSync, appendFileSync, realpathSync,
} from 'node:fs'
import { homedir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const app = join(root, 'mobile/flutter_app')
const day = 24 * 60 * 60 * 1000

export function selectDevices(devices, { platform = 'all', deviceIds = [] } = {}) {
  const selected = new Map()
  for (const device of devices) {
    if (device.emulator !== false || device.isSupported !== true) continue
    const kind = device.targetPlatform === 'ios' ? 'ios'
      : /^android(?:-|$)/.test(device.targetPlatform ?? '') ? 'android' : null
    if (!kind || (platform !== 'all' && platform !== kind)) continue
    if (deviceIds.length && !deviceIds.includes(device.id)) continue
    selected.set(device.id, { ...device, kind })
  }
  for (const id of deviceIds) {
    if (!selected.has(id)) throw Error(`指定设备 ${id} 未连接、未授权、不是受支持的真机，或被平台过滤。`)
  }
  return [...selected.values()]
}

export function validateProfile({ created, expires, devices, development }, deviceId, now = Date.now()) {
  const start = Date.parse(created)
  const end = Date.parse(expires)
  if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start || start > now + 60_000) {
    throw Error('iOS 描述文件的签发日期或到期日期无效。')
  }
  if (end <= now) throw Error('iOS 描述文件已过期，请在 Xcode 更新个人团队签名。')
  if (end - start > 7 * day + 60_000) {
    throw Error('当前描述文件不是 7 日签名。请使用 Xcode 的 Personal Team；脚本不会修改 Apple 签发的有效期。')
  }
  if (development !== 'true' || !devices.some(id => id.toLowerCase() === deviceId.toLowerCase())) {
    throw Error('当前描述文件不是允许此设备安装的开发签名。')
  }
  return new Date(end).toISOString()
}

export async function deployDevices(devices, handlers) {
  const results = []
  for (const device of devices) {
    console.log(`\n[${device.kind}] ${device.name} (${device.id})`)
    try {
      results.push({ id: device.id, name: device.name, platform: device.kind,
        status: 'installed', ...await handlers[device.kind](device) })
      console.log(`✓ ${device.name} 已安装 Release`)
    } catch (error) {
      results.push({ id: device.id, name: device.name, platform: device.kind,
        status: 'failed', error: error.message })
      console.error(`✗ ${device.name}: ${error.message}`)
    }
  }
  return results
}

function options(args) {
  const result = { deviceIds: [] }
  for (let i = 0; i < args.length; i++) {
    const arg = args[i]
    if (['--list', '--dry-run', '--help'].includes(arg)) result[arg.slice(2)] = true
    else if (['--config', '--platform', '--device'].includes(arg)) {
      const value = args[++i]
      if (!value || value.startsWith('--')) throw Error(`${arg} 缺少参数。`)
      if (arg === '--device') result.deviceIds.push(value)
      else result[arg.slice(2)] = value
    } else throw Error(`未知参数：${arg}`)
  }
  return result
}

function loadConfig(cli) {
  const path = resolve(root, cli.config ?? 'mobile-release/mobile-release.local.json')
  if (cli.config && !existsSync(path)) throw Error(`配置文件不存在：${path}`)
  const local = existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : {}
  const allowed = ['platform', 'deviceIds', 'deviceTimeout', 'iosTeamId', 'iosBundleId', 'androidWirelessEndpoints']
  for (const key of Object.keys(local)) {
    if (!allowed.includes(key)) throw Error(`未知配置项：${key}`)
  }
  const config = { platform: 'all', deviceIds: [], deviceTimeout: 30,
    androidWirelessEndpoints: [], ...local }
  if (cli.platform) config.platform = cli.platform
  if (cli.deviceIds.length) config.deviceIds = cli.deviceIds
  if (!['all', 'android', 'ios'].includes(config.platform)) throw Error('platform 必须是 all、android 或 ios。')
  if (!Number.isInteger(config.deviceTimeout) || config.deviceTimeout < 1 || config.deviceTimeout > 120) {
    throw Error('deviceTimeout 必须是 1–120 秒。')
  }
  for (const key of ['deviceIds', 'androidWirelessEndpoints']) {
    if (!Array.isArray(config[key]) || config[key].some(v => typeof v !== 'string' || !v || v.startsWith('-'))) {
      throw Error(`${key} 必须是非空字符串数组，且不能以 - 开头。`)
    }
  }
  if (config.iosTeamId && !/^[A-Z0-9]{10}$/.test(config.iosTeamId)) throw Error('iosTeamId 应为 10 位大写字母／数字。')
  if (config.iosBundleId && !/^[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+$/.test(config.iosBundleId)) {
    throw Error('iosBundleId 不是有效的 Bundle Identifier。')
  }
  for (const endpoint of config.androidWirelessEndpoints) {
    if (!/^(?:[a-zA-Z0-9._-]+|\[[a-fA-F0-9:]+\]):\d{1,5}$/.test(endpoint)
      || Number(endpoint.slice(endpoint.lastIndexOf(':') + 1)) > 65535
      || Number(endpoint.slice(endpoint.lastIndexOf(':') + 1)) < 1) {
      throw Error(`无线 ADB 地址无效：${endpoint}，请填写 IP:连接端口。`)
    }
  }
  return config
}

function findAdb() {
  if (process.env.ADB_BINARY) return process.env.ADB_BINARY
  const sdks = [process.env.ANDROID_SDK_ROOT, process.env.ANDROID_HOME,
    join(homedir(), 'Library/Android/sdk'), join(homedir(), 'Android/Sdk')]
  for (const sdk of sdks.filter(Boolean)) {
    const binary = join(sdk, 'platform-tools/adb')
    if (existsSync(binary)) return binary
  }
  return 'adb'
}

function runner(logFile) {
  return (command, args, { capture = false, timeout = 0, cwd = app } = {}) => new Promise((accept, reject) => {
    const label = [command, ...args].map(s => JSON.stringify(s)).join(' ')
    console.log(`> ${label}`)
    if (logFile) appendFileSync(logFile, `\n> ${label}\n`)
    const child = spawn(command, args, { cwd, env: process.env, stdio: ['ignore', 'pipe', 'pipe'] })
    let stdout = '', stderr = '', timedOut = false
    const timer = timeout ? setTimeout(() => { timedOut = true; child.kill('SIGTERM') }, timeout) : null
    child.stdout.on('data', chunk => {
      stdout = capture ? stdout + chunk : (stdout + chunk).slice(-12000)
      if (!capture) process.stdout.write(chunk)
      if (logFile) appendFileSync(logFile, chunk)
    })
    child.stderr.on('data', chunk => {
      stderr = (stderr + chunk).slice(-12000)
      if (!capture) process.stderr.write(chunk)
      if (logFile) appendFileSync(logFile, chunk)
    })
    child.on('error', error => { clearTimeout(timer); reject(Error(`${command} 无法启动：${error.message}`)) })
    child.on('close', (code, signal) => {
      clearTimeout(timer)
      if (code !== 0) reject(Error(`${command} ${timedOut ? '超时' : `执行失败 (${signal ?? code})`}。\n${(stderr || stdout).slice(-4000)}`))
      else accept(stdout.trim())
    })
  })
}

export function certificateTeam(pem, identityFingerprint) {
  const certificate = new X509Certificate(pem)
  if (certificate.fingerprint.replaceAll(':', '').toUpperCase() !== identityFingerprint.toUpperCase()) return null
  // The suffix in the certificate's display name is NOT necessarily the Team ID.
  return certificate.subject.match(/^OU=([A-Z0-9]{10})$/m)?.[1] ?? null
}

async function resolveTeam(config, run) {
  if (config.iosTeamId) return config.iosTeamId
  const project = readFileSync(join(app, 'ios/Runner.xcodeproj/project.pbxproj'), 'utf8')
  const projectTeams = [...new Set([...project.matchAll(/DEVELOPMENT_TEAM\s*=\s*"?([A-Z0-9]{10})"?\s*;/g)].map(m => m[1]))]
  if (projectTeams.length === 1) return projectTeams[0]
  const identities = await run('/usr/bin/security', ['find-identity', '-v', '-p', 'codesigning'], { capture: true })
  const teams = new Set()
  for (const match of identities.matchAll(/^\s*\d+\)\s+([A-Fa-f0-9]{40})\s+"((?:Apple Development|iPhone Developer):[^"\n]+)"/gm)) {
    const certificates = await run('/usr/bin/security', ['find-certificate', '-a', '-c', match[2], '-p'], { capture: true })
    for (const pem of certificates.match(/-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----/g) ?? []) {
      const team = certificateTeam(pem, match[1])
      if (team) teams.add(team)
    }
  }
  if (teams.size === 1) return [...teams][0]
  throw Error('无法唯一确定 iOS 签名团队。请先在 Xcode 登录 Apple ID、为 Runner 选择 Personal Team 并完成首次真机签名，或配置 iosTeamId。')
}

function once(operation) {
  let promise
  return () => promise ??= operation()
}

async function main() {
  const cli = options(process.argv.slice(2))
  if (cli.help) {
    console.log(`用法：node mobile-release/mobile-release.mjs [--list | --dry-run] [--platform all|android|ios]
  [--device 真机ID]（可重复） [--config 配置文件]
默认构建并安装到全部已授权、已连接的 Android / iPhone / iPad 真机。
--list / --dry-run 仅发现设备；如配置了无线 ADB 地址，会尝试重连。
配置示例：mobile-release/mobile-release.example.json；说明：mobile-release/README.md`)
    return
  }
  if (process.platform === 'win32') throw Error('请在 macOS 运行双击入口；Linux 可用 Node 命令构建 Android。')
  const config = loadConfig(cli)
  const flutter = process.env.FLUTTER_BINARY || 'flutter'
  const adb = findAdb()
  const preview = cli.list || cli['dry-run']
  const output = join(root, 'dist/mobile-release', new Date().toISOString().replace(/[:.]/g, '-'))
  if (!preview) mkdirSync(output, { recursive: true })
  const run = runner(preview ? null : join(output, 'build.log'))
  const preliminary = []
  if (config.platform !== 'ios') {
    for (const endpoint of config.androidWirelessEndpoints) {
      try {
        const response = await run(adb, ['connect', endpoint], { capture: true, timeout: 20_000 })
        if (!/(?:already )?connected to /i.test(response)) throw Error(response)
      } catch (error) {
        preliminary.push({ id: endpoint, platform: 'android', status: 'failed', error: error.message })
        console.error(`无线设备 ${endpoint} 重连失败：${error.message}`)
      }
    }
  }
  console.log('\n正在发现已授权的 USB／无线真机…')
  const devices = selectDevices(JSON.parse(await run(flutter,
    ['devices', '--machine', '--device-timeout', String(config.deviceTimeout)],
    { capture: true, timeout: (config.deviceTimeout + 60) * 1000 })), config)
  for (const device of devices) console.log(`  ${device.kind}: ${device.name} [${device.id}]`)
  if (!devices.length) throw Error('未发现符合条件的已授权真机。请解锁设备，检查 USB 信任／无线配对、网络与开发者模式，再运行 --list。')
  if (preview) {
    console.log(`\n预览完成：${devices.length} 台真机；实际运行时 Android 构建 Release APK，iOS 构建并校验 7 日 Release 开发签名，再逐台安装。`)
    if (preliminary.length) process.exitCode = 1
    return
  }

  const lock = join(app, 'build/.mobile-release.lock')
  mkdirSync(dirname(lock), { recursive: true })
  let lockFd
  try { lockFd = openSync(lock, 'wx') } catch (error) {
    if (error.code === 'EEXIST') throw Error(`另一个构建可能正在运行。若确认上次构建已退出，请删除 ${lock} 后重试。`)
    throw error
  }
  closeSync(lockFd)
  writeFileSync(lock, String(process.pid))
  try {
    const configPath = join(app, 'config/app_config.json')
    if (!existsSync(configPath)) writeFileSync(configPath, JSON.stringify({ flavor: 'production', apiBaseUrl: '' }, null, 2) + '\n')
    const prepare = once(() => run(flutter, ['pub', 'get']))
    const apk = join(output, 'questrace-release.apk')
    const androidBuild = once(async () => {
      await prepare()
      console.log(existsSync(join(app, 'android/key.properties'))
        ? '\nAndroid 使用现有 release keystore。'
        : '\nAndroid 未配置 release keystore：使用项目现有的 debug 证书签署 Release 模式测试包。')
      await run(flutter, ['build', 'apk', '--release', '--dart-define=APP_FLAVOR=production'])
      copyFileSync(join(app, 'build/app/outputs/flutter-apk/app-release.apk'), apk)
    })
    const iosPrepare = once(async () => {
      if (process.platform !== 'darwin') throw Error('iPhone／iPad 构建需要 macOS 与 Xcode。')
      const team = await resolveTeam(config, run)
      await prepare()
      await run(flutter, ['build', 'ios', '--release', '--no-codesign', '--config-only', '--dart-define=APP_FLAVOR=production'])
      return team
    })
    const results = preliminary.concat(await deployDevices(devices, {
      android: async device => {
        await androidBuild()
        // -r preserves app data. Never uninstall automatically on signature mismatch.
        await run(adb, ['-s', device.id, 'install', '-r', apk], { timeout: 180_000 })
        return { artifact: apk }
      },
      ios: async device => {
        const team = await iosPrepare()
        const directory = join(output, `ios-${device.id.replace(/[^a-zA-Z0-9-]/g, '_')}`)
        const args = ['-workspace', 'Runner.xcworkspace', '-scheme', 'Runner',
          '-configuration', 'Release', '-sdk', 'iphoneos', '-destination', `id=${device.id}`,
          '-destination-timeout', String(config.deviceTimeout), '-derivedDataPath', join(app, 'build/mobile-release/DerivedData'),
          '-allowProvisioningUpdates', '-allowProvisioningDeviceRegistration',
          'CODE_SIGN_STYLE=Automatic', 'CODE_SIGN_IDENTITY=Apple Development', `DEVELOPMENT_TEAM=${team}`,
          ...(config.iosBundleId ? [`PRODUCT_BUNDLE_IDENTIFIER=${config.iosBundleId}`] : [])]
        await run('xcodebuild', [...args, 'build'], { cwd: join(app, 'ios') })
        const settings = JSON.parse(await run('xcodebuild', [...args, '-showBuildSettings', '-json'], { capture: true, cwd: join(app, 'ios') }))
          .find(entry => entry.target === 'Runner')?.buildSettings
        if (!settings?.TARGET_BUILD_DIR || !settings?.FULL_PRODUCT_NAME) throw Error('Xcode 未返回 Runner 产物路径。')
        const builtApp = join(settings.TARGET_BUILD_DIR, settings.FULL_PRODUCT_NAME)
        mkdirSync(directory, { recursive: true })
        const profile = join(directory, 'profile.plist')
        await run('/usr/bin/security', ['cms', '-D', '-i', join(builtApp, 'embedded.mobileprovision'), '-o', profile], { capture: true })
        const extract = key => run('/usr/bin/plutil', ['-extract', key, 'raw', '-o', '-', profile], { capture: true })
        const profileDevices = JSON.parse(await run('/usr/bin/plutil', ['-extract', 'ProvisionedDevices', 'json', '-o', '-', profile], { capture: true }))
        const expiresAt = validateProfile({ created: await extract('CreationDate'), expires: await extract('ExpirationDate'),
          devices: profileDevices, development: await extract('Entitlements.get-task-allow') }, device.id)
        console.log(`7 日签名校验通过，到期时间：${new Date(expiresAt).toLocaleString('zh-CN')}（本机时区）`)
        // Preserve each device's signed bundle before the next device changes provisioning.
        const signedApp = join(directory, 'Runner.app')
        await run('/usr/bin/ditto', [builtApp, signedApp])
        await run('xcrun', ['devicectl', 'device', 'install', 'app', '--device', device.id, signedApp, '--timeout', '180'], { timeout: 190_000 })
        rmSync(profile)
        return { artifact: signedApp, expiresAt }
      },
    }))
    writeFileSync(join(output, 'summary.json'), JSON.stringify({ createdAt: new Date().toISOString(), results }, null, 2) + '\n')
    console.log('\n构建安装结果：')
    for (const result of results) console.log(`  ${result.status === 'installed' ? '✓' : '✗'} ${result.name ?? result.id}${result.expiresAt ? `（到期 ${result.expiresAt}）` : ''}`)
    console.log(`产物、日志与汇总：${output}`)
    console.log('安装成功后可直接在设备桌面打开应用。')
    if (results.some(result => result.status === 'failed')) process.exitCode = 1
  } finally { rmSync(lock, { force: true }) }
}

if (process.argv[1] && import.meta.url === pathToFileURL(realpathSync(resolve(process.argv[1]))).href) {
  main().catch(error => { console.error(`\n构建未完成：${error.message}`); process.exitCode = 1 })
}
