// ビルドした Playground を、実際のブラウザで動かす（build の後に実行）。
// 使い方: node tests/playground/run.mjs [chromium|firefox|webkit]
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { extname } from "node:path";
import * as playwright from "playwright";

const target = /** @type {"chromium" | "firefox" | "webkit"} */ (process.argv[2] ?? "chromium");
const dist = new URL("../../packages/playground/dist/", import.meta.url);
/** @type {Record<string, string>} */
const TYPES = { ".html": "text/html", ".css": "text/css", ".js": "text/javascript", ".wasm": "application/wasm" };

const server = createServer(async ({ url }, response) => {
  // サブディレクトリに置いても動くことを確認する。
  const name = /^\/playground\/([\w.]*)$/.exec(url ?? "")?.[1];
  try {
    if (name === undefined) throw new Error("not found");
    const body = await readFile(new URL(name || "index.html", dist));
    response.writeHead(200, { "content-type": TYPES[extname(name || "index.html")] ?? "text/plain" }).end(body);
  } catch {
    response.writeHead(404).end();
  }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(undefined)));
const { port } = /** @type {import("node:net").AddressInfo} */ (server.address());
const origin = `http://127.0.0.1:${port}`;

const browser = await playwright[target].launch();
try {
  const page = await browser.newPage();
  /** @type {string[]} */
  const problems = [];
  page.on("pageerror", (error) => problems.push(error.message));
  page.on("console", (message) => message.type() === "error" && problems.push(message.text()));
  page.on("request", (request) => {
    if (!request.url().startsWith(origin) && !request.url().startsWith("data:")) problems.push(request.url());
  });
  await page.goto(`${origin}/playground/`);

  const source = page.getByLabel("Shell script");
  const status = page.getByRole("status");
  const diagnostics = page.locator("#diagnostics button");
  const expectStatus = (/** @type {string} */ text) => status.filter({ hasText: text }).waitFor({ timeout: 10_000 });

  await expectStatus("problems (bash)");
  assert.match((await diagnostics.allTextContents()).join("\n"), /5:5 warning SH018 /);

  for (const backend of ["js", "wasm"]) {
    await page.getByLabel("Backend").selectOption(backend);
    await source.fill("#!/bin/sh\nif true\nthen echo `date`; echo $1; fi\n");
    await expectStatus("2 problems (posix)");

    // 診断を選ぶと、該当箇所を選択する。
    await diagnostics.first().click();
    const selected = await source.evaluate((area) => {
      const { value, selectionStart, selectionEnd } = /** @type {HTMLTextAreaElement} */ (area);
      return value.slice(selectionStart, selectionEnd);
    });
    assert.equal(selected, "`date`");

    await page.getByRole("button", { name: "Fix", exact: true }).click();
    assert.equal(await source.inputValue(), "#!/bin/sh\nif true\nthen echo $(date); echo $1; fi\n");
    await page.getByRole("button", { name: "Fix (unsafe)" }).click();
    await expectStatus("No problems (posix)");
    await page.getByLabel("Indentation").selectOption("2");
    await page.getByRole("button", { name: "Format" }).click();
    assert.equal(await source.inputValue(), '#!/bin/sh\nif true; then echo "$(date)"; echo "$1"; fi\n');

    // 構文エラーがあれば、内容を変えない。
    await source.fill("if");
    await page.getByRole("button", { name: "Format" }).click();
    assert.equal(await source.inputValue(), "if");
    await page.getByLabel("Dialect").selectOption("bats");
    await source.fill('@test "a" { b; }\n');
    await expectStatus("No problems (bats)");
    await page.getByLabel("Dialect").selectOption("auto");
  }
  assert.deepEqual(problems, []);
  if (process.env.SCREENSHOT) await page.reload().then(() => expectStatus("problems")).then(() => page.screenshot({ path: process.env.SCREENSHOT }));
  console.log(`the playground works in ${target}`);
} finally {
  await browser.close();
  server.close();
}
