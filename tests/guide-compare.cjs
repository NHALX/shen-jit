// Optional visual differential. Use the same Chrome and playwright-core as guide-layout.cjs.
const {chromium} = require('playwright-core')
const {readdirSync, writeFileSync} = require('node:fs')
const {pathToFileURL} = require('node:url')
const assert = require('node:assert/strict')

async function check(browser) {
  const dirs = ['build/guide', 'build/guide-native']
  const pages = await Promise.all(dirs.map(() => browser.newPage({offline: true, reducedMotion: 'reduce'})))
  let compared = 0
  for (const file of readdirSync(dirs[0]).filter(f => f.endsWith('.html'))) {
    await Promise.all(pages.map((p, i) => p.goto(pathToFileURL(dirs[i] + '/' + file).href)))
    for (const width of [1280, 390]) {
      const boxes = await Promise.all(pages.map(async p => {
        await p.setViewportSize({width, height: 950})
        if (file !== 'architecture.html')
          await p.waitForFunction(() => document.querySelector('#toc').open === (innerWidth > 896))
        return p.evaluate(() => [...document.querySelectorAll('main, main *')].map(e => {
          const {x, y, width, height} = e.getBoundingClientRect()
          return [x, y, width, height]
        }))
      }))
      const i = boxes[0].findIndex((box, i) => String(box) !== String(boxes[1][i]))
      assert.equal(i, -1, file + ' at ' + width + 'px, element ' + i + ': ' +
                   boxes[0][i] + ' vs ' + boxes[1][i])
      assert.equal(boxes[0].length, boxes[1].length)
      if (['cli.html', 'libraries.html', 'index.html', 'regex.html', 'buffers.html'].includes(file)) {
        const shots = await Promise.all(pages.map(p => p.screenshot({fullPage: true, animations: 'disabled'})))
        if (!shots[0].equals(shots[1])) {
          shots.forEach((s, i) => writeFileSync('build/' + file + '-' + width + '-' + i + '.png', s))
          throw Error(file + ' at ' + width + 'px differs, see build/*.png')
        }
      }
      compared++
    }
  }
  const page = pages[1]
  await page.setViewportSize({width: 1280, height: 950})
  await page.goto(pathToFileURL('build/guide-native/index.html').href)
  await page.fill('#search-input', 'architecture')
  await page.locator('#search-results a[href="architecture.html"]').click()
  await page.waitForURL('**/architecture.html')
  await page.locator('nav a[href="#journey"]').click()
  await page.waitForURL('**/architecture.html#journey')
  await page.locator('footer a[href="index.html"]').click()
  await page.waitForURL('**/index.html')
  await page.goto(pathToFileURL('build/guide-native/index.html').href + '#install')
  await page.waitForURL('**/getting-started.html#install')
  await page.fill('#search-input', 'buffer.new')
  await page.locator('#search-results a').first().click()
  await page.waitForURL('**/buffers.html#operations')
  // Serve only the generated files at a project subpath. No network or publication.
  const hosted = await browser.newPage()
  const base = 'https://example.invalid/project/'
  await hosted.route('**/*', route => {
    const url = route.request().url()
    if (!url.startsWith(base)) return route.abort()
    return route.fulfill({path: dirs[1] + '/' + url.slice(base.length)})
  })
  await hosted.goto(base + 'index.html')
  await hosted.locator('main a[href="architecture.html"]').click()
  await hosted.waitForURL(base + 'architecture.html')
  await hosted.locator('footer a[href="design.html"]').click()
  await hosted.waitForURL(base + 'design.html')
  await hosted.locator('a.home[href="index.html"]').click()
  await hosted.waitForURL(base + 'index.html')
  await hosted.locator('main a[href="examples.html"]').first().click()
  await hosted.locator('main a[href^="app-"]').first().click()
  await hosted.waitForURL(base + 'app-*.html*')
  assert.equal(await hosted.locator('[aria-current="page"]').getAttribute('href'), 'examples.html')
  assert.ok(await hosted.evaluate(() => window.SHEN_JIT_SEARCH.length))
  console.log(compared + ' layouts, 10 full-page screenshots, bookmark offline search and project subpath passed')
}

chromium.launch({executablePath: process.env.CHROME, args: ['--disable-gpu']}).then(async browser => {
  try { await check(browser) } finally { await browser.close() }
}).catch(error => { console.error(error); process.exitCode = 1 })
