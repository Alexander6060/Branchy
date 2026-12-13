const preview = document.querySelector<HTMLAnchorElement>('.preview')!
const screenshot = preview.querySelector('img')!
const dialog = document.querySelector('dialog')!
const views = document.querySelectorAll<HTMLButtonElement>('.views button')
const descriptions = {
  changes: screenshot.alt,
  history: 'Atlas commit graph with the feature/search branch selected and commit details on the right',
  worktrees: 'The current Atlas checkout and two linked worktrees with their folder paths and change counts',
}

for (const button of views) {
  button.addEventListener('click', () => {
    const view = button.dataset.view as keyof typeof descriptions
    for (const item of views) {
      item.setAttribute('aria-pressed', String(item === button))
      document.getElementById(item.dataset.view!)!.hidden = item !== button
    }
    preview.href = screenshot.src = '/screenshots/' + view + '.png'
    screenshot.alt = descriptions[view]
    preview.setAttribute('aria-label', 'Enlarge ' + button.textContent + ' screenshot')
  })
}

preview.addEventListener('click', event => {
  if (event.metaKey || event.ctrlKey || event.shiftKey) return
  event.preventDefault()
  dialog.querySelector('div')!.replaceChildren(screenshot.cloneNode())
  dialog.showModal()
})
dialog.addEventListener('click', event => {
  if (event.target === dialog) dialog.close()
})

// Each example keeps its own draft for this visit, without writing to storage.
const draft = document.querySelector<HTMLInputElement>('#draft')!
const trees = document.querySelectorAll<HTMLButtonElement>('.trees button')
let selected = trees[0]
for (const tree of trees) {
  tree.addEventListener('click', () => {
    selected.dataset.draft = draft.value
    selected.setAttribute('aria-pressed', 'false')
    selected = tree
    selected.setAttribute('aria-pressed', 'true')
    draft.value = selected.dataset.draft!
  })
}

const canvas = document.querySelector('canvas')!
const motion = matchMedia('(prefers-reduced-motion: reduce)')
if (!motion.matches && canvas.getContext('webgl2', { alpha: true, antialias: true })) {
  import('./graph')
    .then(({ drawGraph }) => drawGraph(canvas, motion))
    .catch(() => canvas.classList.add('still'))
} else {
  canvas.classList.add('still')
}
