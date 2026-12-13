// Run against the offline guide with playwright-core and the runner's Chrome.
const {chromium} = require('playwright-core')
const {readdirSync} = require('node:fs')
const {pathToFileURL} = require('node:url')

async function check(browser, dir = 'build/guide') {
  const page = await browser.newPage({offline: true, reducedMotion: 'reduce'})
  const widths = [1280, 897, 768, 625, 624, 480, 390, 320]
  let tables = 0
  for (const file of readdirSync(dir).filter(f => f.endsWith('.html'))) {
    await page.goto(pathToFileURL(dir + '/' + file).href)
    const count = await page.locator('main table').count()
    tables += count
    for (const width of widths) {
      await page.setViewportSize({width, height: 950})
      const problem = await page.evaluate(() => {
        if (document.documentElement.scrollWidth > innerWidth) return 'page'
        for (const [i, table] of [...document.querySelectorAll('main table')].entries()) {
          const cells = table.querySelectorAll('th, td, td code')
          if (table.parentElement.scrollWidth > table.parentElement.clientWidth ||
              [...cells].some(c => c.clientWidth && c.scrollWidth > c.clientWidth + 1))
            return 'table ' + (i + 1)
        }
      })
      if (problem) throw Error(file + ' at ' + width + 'px overflows horizontally in ' + problem)
    }
  }
  if (!tables) throw Error('No guide tables found')
  console.log(tables + ' tables fit at ' + widths.length + ' widths')
}

async function main() {
  const browser = await chromium.launch({executablePath: process.env.CHROME})
  try {
    await check(browser, process.argv[2])
  } finally {
    await browser.close()
  }
}
main().catch(error => { console.error(error); process.exitCode = 1 })
