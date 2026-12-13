import { copyFileSync, cpSync, mkdirSync, readFileSync } from 'node:fs'
import { siApple, siGithub } from 'simple-icons'
import { defineConfig } from 'vite'

// Use the same screenshots, mark and release number as the Mac app.
mkdirSync('public', { recursive: true })
cpSync('../docs/screenshots', 'public/screenshots', { recursive: true })
copyFileSync('../docs/brand/branchy-icon.svg', 'public/icon.svg')
copyFileSync('node_modules/@fontsource-variable/onest/LICENSE', 'public/onest-licence.txt')
copyFileSync('node_modules/three/LICENSE', 'public/three-licence.txt')
const mark = readFileSync('../docs/brand/branchy-menu.svg', 'utf8').match(/d="(M[^"]+)"/)![1]
const version = readFileSync('../appcast.xml', 'utf8').match(/<sparkle:shortVersionString>([^<]+)/)![1]

export default defineConfig({
  plugins: [{
    name: 'branchy',
    transformIndexHtml: html => html
      .replace('{{mark}}', mark)
      .replace('{{apple}}', siApple.path)
      .replace('{{github}}', siGithub.path)
      .replaceAll('{{version}}', version),
  }],
})
