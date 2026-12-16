import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { X509Certificate } from 'node:crypto'
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { selectDevices, validateProfile, deployDevices, certificateTeam } from './mobile-release.mjs'

const device = (id, targetPlatform, extra = {}) => ({
  id, name: id, targetPlatform, emulator: false, isSupported: true, ...extra,
})

test('team inference uses the matching certificate OU, rather than its display-name suffix', () => {
  // Public self-signed fixture only; no private key is stored in the repository.
  const pem = `-----BEGIN CERTIFICATE-----
MIIB4zCCAYmgAwIBAgIUHNqTQ/+zukRribTfsWNxR7Fg4TYwCgYIKoZIzj0EAwIw
RzEwMC4GA1UEAwwnQXBwbGUgRGV2ZWxvcG1lbnQ6IEZpeHR1cmUgKFdST05HMTIz
NDUpMRMwEQYDVQQLDApBQkNERTEyMzQ1MB4XDTI2MTEwMzA5MjMwNloXDTI2MTEw
NDA5MjMwNlowRzEwMC4GA1UEAwwnQXBwbGUgRGV2ZWxvcG1lbnQ6IEZpeHR1cmUg
KFdST05HMTIzNDUpMRMwEQYDVQQLDApBQkNERTEyMzQ1MFkwEwYHKoZIzj0CAQYI
KoZIzj0DAQcDQgAEA8ej/3ZV2IYDlm17Iv4KTgSvTCKNEUENP4odDRcf6i3RlKuB
zNz3fbN1XNlJAWhWv6Fz871Epebdhsrgj5p1NKNTMFEwHQYDVR0OBBYEFOuUpYwu
9Xx2cw+Pf9NUuLesyzAoMB8GA1UdIwQYMBaAFOuUpYwu9Xx2cw+Pf9NUuLesyzAo
MA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDSAAwRQIhANTnKSWwMKoVPqPb
u0ui4k9kKY5/4tlI6YdHPmowNHnTAiByzsQFSc+6VAq7N4d73viFLSn0cgOQzu43
vJqqbLnd7Q==
-----END CERTIFICATE-----`
  const fingerprint = new X509Certificate(pem).fingerprint.replaceAll(':', '')
  assert.equal(certificateTeam(pem, fingerprint), 'ABCDE12345')
  assert.equal(certificateTeam(pem, '0'.repeat(40)), null)
})

test('only supported physical mobile devices are selected, including wireless IDs', () => {
  const devices = [device('phone', 'android-arm64'), device('192.168.1.8:37123', 'android-arm64'),
    device('ipad', 'ios'), device('mac', 'darwin'), device('chrome', 'web-javascript'),
    device('sim', 'ios', { emulator: true }), device('old', 'android-arm', { isSupported: false }),
    device('ipad', 'ios')]
  assert.deepEqual(selectDevices(devices).map(d => d.id), ['phone', '192.168.1.8:37123', 'ipad'])
  assert.deepEqual(selectDevices(devices, { platform: 'ios' }).map(d => d.id), ['ipad'])
  assert.deepEqual(selectDevices(devices, { deviceIds: ['phone'] }).map(d => d.id), ['phone'])
  assert.throws(() => selectDevices(devices, { deviceIds: ['missing'] }), /未连接/)
  assert.throws(() => selectDevices(devices, { platform: 'ios', deviceIds: ['phone'] }), /平台过滤/)
})

test('7-day provisioning must be unexpired, development signed, and include the target device', () => {
  const now = Date.parse('2026-11-03T00:00:00Z')
  const profile = { created: '2026-11-02T00:00:00Z', expires: '2026-11-09T00:00:00Z',
    development: 'true', devices: ['ABC-123'] }
  assert.equal(validateProfile(profile, 'abc-123', now), '2026-11-09T00:00:00.000Z')
  assert.throws(() => validateProfile({ ...profile, expires: '2027-11-02T00:00:00Z' }, 'abc-123', now), /不是 7 日/)
  assert.throws(() => validateProfile(profile, 'another-device', now), /允许此设备/)
  assert.throws(() => validateProfile({ ...profile, development: 'false' }, 'abc-123', now), /开发签名/)
  assert.throws(() => validateProfile(profile, 'abc-123', Date.parse(profile.expires)), /已过期/)
  assert.throws(() => validateProfile({ ...profile, created: 'invalid' }, 'abc-123', now), /日期无效/)
  assert.throws(() => validateProfile(profile, 'abc-123', Date.parse('2026-11-01T00:00:00Z')), /日期无效/)
})

test('a device failure does not stop other devices, and the summary preserves the failure', async () => {
  const calls = []
  const devices = selectDevices([device('phone', 'android-arm64'), device('ipad', 'ios'), device('iphone', 'ios')])
  const results = await deployDevices(devices, {
    android: async d => { calls.push(d.id); throw Error('INSTALL_FAILED_UPDATE_INCOMPATIBLE') },
    ios: async d => { calls.push(d.id); return { artifact: `${d.id}.app`, expiresAt: '2026-11-09T00:00:00Z' } },
  })
  assert.deepEqual(calls, ['phone', 'ipad', 'iphone'])
  assert.deepEqual(results.map(r => r.status), ['failed', 'installed', 'installed'])
  assert.match(results[0].error, /INSTALL_FAILED_UPDATE_INCOMPATIBLE/)
  assert.equal(results[2].artifact, 'iphone.app')
})

test('CLI builds one APK for USB and wireless devices, preserves app config, and records a partial installation failure', () => {
  const directory = mkdtempSync(join(tmpdir(), 'questrace release test '))
  try {
    const scripts = join(directory, 'mobile-release')
    const app = join(directory, 'mobile/flutter_app')
    mkdirSync(scripts, { recursive: true })
    mkdirSync(join(app, 'config'), { recursive: true })
    const config = '{"flavor":"production","apiBaseUrl":"http://existing-server:8080"}\n'
    writeFileSync(join(app, 'config/app_config.json'), config)
    copyFileSync(join(dirname(fileURLToPath(import.meta.url)), 'mobile-release.mjs'), join(scripts, 'mobile-release.mjs'))
    const fake = join(directory, 'fake-tool')
    const callsFile = join(directory, 'calls.jsonl')
    writeFileSync(fake, `#!${process.execPath}
const fs = require('node:fs');
const args = process.argv.slice(2);
fs.appendFileSync(process.env.TEST_CALLS, JSON.stringify(args) + '\\n');
if (args[0] === 'devices') {
  console.log(JSON.stringify([
    {id:'usb-phone',name:'USB phone',targetPlatform:'android-arm64',emulator:false,isSupported:true},
    {id:'192.168.1.20:37123',name:'Wireless tablet',targetPlatform:'android-arm64',emulator:false,isSupported:true}
  ]));
} else if (args[0] === 'build') {
  fs.mkdirSync('build/app/outputs/flutter-apk', {recursive:true});
  fs.writeFileSync('build/app/outputs/flutter-apk/app-release.apk', 'fake-apk');
} else if (args[0] === '-s') {
  if (args[1] === 'usb-phone') {console.error('INSTALL_FAILED_UPDATE_INCOMPATIBLE');process.exit(1)}
  console.log('Success');
} else if (args[0] !== 'pub') {throw Error('Unexpected command: ' + args)}
`)
    chmodSync(fake, 0o755)
    const command = spawnSync(process.execPath, [join(scripts, 'mobile-release.mjs')], {
      env: { ...process.env, FLUTTER_BINARY: fake, ADB_BINARY: fake, TEST_CALLS: callsFile }, encoding: 'utf8',
    })
    assert.equal(command.status, 1, command.stderr)
    const calls = readFileSync(callsFile, 'utf8').trim().split('\n').map(line => JSON.parse(line))
    assert.equal(calls.filter(args => args[0] === 'pub').length, 1)
    const builds = calls.filter(args => args[0] === 'build')
    assert.equal(builds.length, 1)
    assert.ok(builds[0].includes('--release'))
    assert.ok(builds[0].includes('--dart-define=APP_FLAVOR=production'))
    assert.deepEqual(calls.filter(args => args[0] === '-s').map(args => args.slice(0, 4)), [
      ['-s', 'usb-phone', 'install', '-r'], ['-s', '192.168.1.20:37123', 'install', '-r'],
    ])
    assert.equal(readFileSync(join(app, 'config/app_config.json'), 'utf8'), config)
    assert.equal(existsSync(join(app, 'build/.mobile-release.lock')), false)
    const output = join(directory, 'dist/mobile-release', readdirSync(join(directory, 'dist/mobile-release'))[0])
    const summary = JSON.parse(readFileSync(join(output, 'summary.json'), 'utf8'))
    assert.deepEqual(summary.results.map(r => r.status), ['failed', 'installed'])
    assert.match(summary.results[0].error, /INSTALL_FAILED_UPDATE_INCOMPATIBLE/)
    assert.equal(readFileSync(join(output, 'questrace-release.apk'), 'utf8'), 'fake-apk')
    assert.match(readFileSync(join(output, 'build.log'), 'utf8'), /INSTALL_FAILED_UPDATE_INCOMPATIBLE/)
  } finally { rmSync(directory, { recursive: true, force: true }) }
})
