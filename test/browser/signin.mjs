// The sign-in on the Worker: a person asks for the email in Chromium, and
// opens its link. "wrangler dev" does not send the email: it writes the text
// to a file, and the path to its log. So the script shows that the email of
// the VM gets to the binding EMAIL (worker.js, sendmail.js). It exits with 1
// at the first fault.
//
//   npx wrangler dev > wrangler.log 2>&1 &
//   node test/browser/signin.mjs http://localhost:8787 wrangler.log
//
// CHROMIUM is the path of a Chromium.

import { readFileSync } from "node:fs"
import { setTimeout as sleep } from "node:timers/promises"
import assert from "node:assert/strict"
import { chromium } from "playwright-core"

const [site, log] = process.argv.slice(2)
// A new address for each run: one address gets 5 emails a day at most.
const person = `person-${Date.now()}@example.com`

// The log after its first `start` characters, with no colors.
const read = (start = 0) => readFileSync(log, "utf8").replace(/\x1b\[[0-9;]*m/g, "").slice(start)

// The text of the email that the log has after `start`.
async function email(start) {
  for (let i = 0; i < 100; i++) {
    const [, to, file] = read(start).match(/^To: (.*)\n(?:.*\n)*?Text: (\S+)$/m) ?? []
    if (file) return { to, text: readFileSync(file, "utf8") }
    await sleep(100)
  }
  assert.fail("The binding EMAIL got no email.")
}

const browser = await chromium.launch({ executablePath: process.env.CHROMIUM })
const page = await browser.newPage()
const live = () => page.waitForSelector(".phx-connected")

await page.goto(`${site}/users/log-in`)
await live()
const start = read().length
await page.fill("#login-email input[type=email]", person)
await page.click("#login-email button")

const { to, text } = await email(start)
assert.equal(to, person)
await page.waitForSelector(`text=We sent a link to ${person}`)

// The link has the host of the app (MAIL_URL), so only its path is used.
const [link] = text.match(/https?:\/\/\S+\/users\/log-in\/[\w-]+/)
await page.goto(site + new URL(link).pathname)
await live()
await page.locator("form button").first().click()
await page.waitForURL((url) => !url.pathname.includes("/log-in/"))

await page.goto(`${site}/users/settings`)
await page.waitForSelector(`text=You are signed in as ${person}`)
console.log("The email got to the binding EMAIL, and its link signed the person in.")
await browser.close()
