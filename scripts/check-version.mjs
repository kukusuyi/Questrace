import { appendFileSync, readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const desktopVersion = JSON.parse(
  readFileSync(resolve(root, 'desktop/package.json'), 'utf8'),
).version
const frontendVersion = JSON.parse(
  readFileSync(resolve(root, 'frontend/package.json'), 'utf8'),
).version
const flutterManifest = readFileSync(
  resolve(root, 'mobile/flutter_app/pubspec.yaml'),
  'utf8',
)
const flutterVersion = flutterManifest.match(/^version:\s*([^+\s]+)(?:\+\d+)?$/m)?.[1]
const readJSON = (file) => JSON.parse(readFileSync(resolve(root, file), 'utf8'))
const frontendLock = readJSON('frontend/package-lock.json')
const desktopLock = readJSON('desktop/package-lock.json')
const apiSpec = readFileSync(resolve(root, 'backend/internal/openapi/spec.go'), 'utf8')
const apiVersion = apiSpec.match(/"version"\s*:\s*"([^"]+)"/)?.[1]
const expectedVersion = process.argv[2] || desktopVersion

const versions = {
  'desktop/package.json': desktopVersion,
  'frontend/package.json': frontendVersion,
  'mobile/flutter_app/pubspec.yaml': flutterVersion,
  'frontend/package-lock.json': frontendLock.version,
  'frontend/package-lock.json root package': frontendLock.packages?.['']?.version,
  'desktop/package-lock.json': desktopLock.version,
  'desktop/package-lock.json root package': desktopLock.packages?.['']?.version,
  'backend/internal/openapi/spec.go': apiVersion,
}

for (const [file, version] of Object.entries(versions)) {
  if (version !== expectedVersion) {
    throw new Error(`${file} has version ${version ?? '<missing>'}; expected ${expectedVersion}`)
  }
}

if (process.env.GITHUB_OUTPUT) {
  appendFileSync(process.env.GITHUB_OUTPUT, `version=${expectedVersion}\n`)
}

console.log(`Questrace version ${expectedVersion} is consistent across all packages.`)
