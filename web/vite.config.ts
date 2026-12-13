import { copyFileSync, cpSync, mkdirSync, readFileSync } from 'node:fs'
import { siApple, siGithub } from 'simple-icons'
import { defineConfig } from 'vite'

// Use the same screenshots and mark as the Mac app.
mkdirSync('public', { recursive: true })
cpSync('../docs/screenshots', 'public/screenshots', { recursive: true })
copyFileSync('../docs/brand/branchy-icon.svg', 'public/icon.svg')
copyFileSync('node_modules/@fontsource-variable/onest/LICENSE', 'public/onest-licence.txt')
copyFileSync('node_modules/three/LICENSE', 'public/three-licence.txt')
const mark = readFileSync('../docs/brand/branchy-menu.svg', 'utf8').match(/d="(M[^"]+)"/)![1]

// Keep the download and release notes on the same verified release as the label.
const feed = readFileSync('../appcast.xml', 'utf8')
const version = feed.match(/<sparkle:shortVersionString>(\d+\.\d+\.\d+)<\/sparkle:shortVersionString>/)?.[1]
const download = feed.match(/<enclosure\b[^>]*\burl="([^"]+)"/)?.[1]
const releases = 'https://github.com/Alexander6060/Branchy/releases'
if (!version || download !== `${releases}/download/v${version}/Branchy-macOS-universal.zip`) {
  throw new Error('Expected a Branchy version and matching macOS download in appcast.xml')
}

export default defineConfig({
  plugins: [{
    name: 'branchy',
    transformIndexHtml: html => html
      .replace('{{mark}}', mark)
      .replace('{{apple}}', siApple.path)
      .replace('{{github}}', siGithub.path)
      .replaceAll('{{version}}', version)
      .replaceAll('{{download}}', download)
      .replaceAll('{{notes}}', `${releases}/tag/v${version}`),
  }],
})
