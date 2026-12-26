// 実際の VS Code で拡張機能を動かす（build の後に実行）。
// 使い方: node tests/vscode/run.mjs <desktop|chromium|firefox|webkit> [bench]
import { execFileSync, spawnSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";
import { fixtures, unformatted } from "../../benchmarks/fixtures.mjs";
import { files as testFiles } from "./workspace.mjs";

const [target = "desktop", entry = "suite"] = process.argv.slice(2);
const isDesktop = target === "desktop";
const root = fileURLToPath(new URL("../../", import.meta.url));
const cli = join(root, "packages/shfex/dist/cli.js");
const temporary = realpathSync.native(mkdtempSync(join(tmpdir(), "shfex-vscode-")));
const workspace = join(temporary, "workspace");
const extensionDevelopmentPath = join(root, "packages/vscode");
// Web 版は、拡張機能のディレクトリの下のファイルしか読み込めない。
const testDirectory = join(extensionDevelopmentPath, `.test-${process.pid}`);
const extensionTestsPath = join(testDirectory, `${entry}.js`);

const files =
  entry === "bench"
    ? {
        "bench/100.sh": fixtures["100 lines"](),
        "bench/1000.sh": fixtures["1,000 lines"](),
        "bench/incomplete.sh": fixtures["incomplete, 1,000 lines"](),
        "bench/unformatted-100.sh": unformatted["unformatted, 100 lines"](),
        "bench/unformatted-1000.sh": unformatted["unformatted, 1,000 lines"](),
      }
    : testFiles;

/** 同じファイルと設定に対する CLI の結果。 */
function runCli() {
  const paths = Object.keys(files).filter((path) => path.startsWith("cli/") && /\.(?:sh|bash|bats)$/.test(path));
  const run = (command, ...args) => {
    const directory = join(temporary, command.join(""));
    cpSync(workspace, directory, { recursive: true });
    const { stdout } = spawnSync(process.execPath, [cli, ...command, "--force-exclude", ...args, ...paths], {
      cwd: directory,
      encoding: "utf8",
    });
    return { stdout, read: (path) => readFileSync(join(directory, path), "utf8") };
  };
  const checked = JSON.parse(run(["check"], "--output-format", "json").stdout);
  const formatted = run(["format"]);
  const fixed = run(["check", "--fix"]);
  return paths.map((path) => ({
    path,
    diagnostics: checked.files.find((file) => file.path === path)?.diagnostics ?? [],
    formatted: formatted.read(path),
    fixed: fixed.read(path),
  }));
}

try {
  for (const [path, content] of Object.entries(files)) {
    mkdirSync(dirname(join(workspace, path)), { recursive: true });
    writeFileSync(join(workspace, path), content);
  }
  execFileSync("git", ["init", "-q"], { cwd: workspace });
  if (entry === "suite") writeFileSync(join(workspace, "expected.json"), JSON.stringify(runCli()));

  await build({
    entryPoints: [fileURLToPath(new URL(`./${entry}.ts`, import.meta.url))],
    outfile: extensionTestsPath,
    platform: isDesktop ? "node" : "browser",
    bundle: true,
    format: "cjs",
    external: ["vscode"],
  });

  if (isDesktop) {
    const { runTests } = await import("@vscode/test-electron");
    // チャットの入力欄もエディターなので、フォーカスがあるとコマンドの対象になる。
    mkdirSync(join(temporary, "data/User"), { recursive: true });
    writeFileSync(
      join(temporary, "data/User/settings.json"),
      JSON.stringify({ "chat.disableAIFeatures": true, "workbench.startupEditor": "none" }),
    );
    await runTests({
      version: process.env.VSCODE_VERSION ?? "stable",
      extensionDevelopmentPath,
      extensionTestsPath,
      launchArgs: [workspace, "--disable-extensions", `--user-data-dir=${join(temporary, "data")}`],
    });
  } else {
    const { runTests } = await import("@vscode/test-web");
    await runTests({
      browserType: target,
      headless: true,
      // 複数のブラウザで同時に実行できるようにする。
      port: 3100 + ["chromium", "firefox", "webkit"].indexOf(target),
      quality: "stable",
      extensionDevelopmentPath,
      extensionTestsPath,
      folderPath: workspace,
      testRunnerDataDir: join(root, ".vscode-test-web"),
    });
  }
} catch (error) {
  console.error(error);
  process.exitCode = 1;
} finally {
  rmSync(testDirectory, { recursive: true, force: true });
  rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
}
