// ブラウザだけで動く Playground。1 つのスクリプトを検査し、整形と修正の結果で置き換える。
import { createEngine, type Backend, type Diagnostic, type Dialect, type Engine, type Position } from "../../shfex/dist/browser.js";

const EXAMPLE = `#!/bin/bash
count=0
ls *.log | while read -r file
do
    count=$((count+1))
    rm $file
done
echo "$count files removed at \`date\`"
`;

const element = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;
const form = element<HTMLFormElement>("options");
const source = element<HTMLTextAreaElement>("source");
const summary = element("summary");
const list = element("diagnostics");

const option = (name: string) => (form.elements.namedItem(name) as HTMLSelectElement).value;
const dialect = () => option("dialect") as Dialect;

let engine: Engine | undefined;

function offsetAt({ line, character }: Position): number {
  let start = 0;
  for (let i = 0; i < line; i++) start = source.value.indexOf("\n", start) + 1;
  return start + character;
}

function item({ code, message, severity, range }: Diagnostic): HTMLLIElement {
  const button = document.createElement("button");
  button.type = "button";
  const label = document.createElement("span");
  label.className = severity;
  label.textContent = `${severity} ${code}`;
  button.append(`${range.start.line + 1}:${range.start.character + 1} `, label, ` ${message}`);
  button.addEventListener("click", () => {
    source.focus();
    source.setSelectionRange(offsetAt(range.start), offsetAt(range.end));
  });
  const entry = document.createElement("li");
  entry.append(button);
  return entry;
}

function lint(): void {
  if (!engine) return;
  const result = engine.lint(source.value, { dialect: dialect() });
  const count = result.diagnostics.length;
  const shell = result.dialect ? ` (${result.dialect})` : "";
  summary.textContent = `${count === 0 ? "No problems" : count === 1 ? "1 problem" : `${count} problems`}${shell}`;
  list.replaceChildren(...result.diagnostics.map(item));
}

/** 構文エラーなどで変換できなければ、診断だけを表示する。 */
function replace(result: { ok: true; output: string } | { ok: false }): void {
  if (result.ok && result.output !== source.value) source.value = result.output;
  lint();
}

function run(action: () => void): void {
  try {
    action();
  } catch (error) {
    fail(error);
  }
}

function fail(error: unknown): void {
  summary.textContent = (error as Error).message;
  list.replaceChildren();
}

async function load(): Promise<void> {
  engine = undefined;
  const backend = option("backend");
  try {
    const loaded = await createEngine({ backend: backend as Backend });
    // 待っている間に、別のバックエンドが選ばれた。
    if (backend !== option("backend")) return;
    engine = loaded;
    lint();
  } catch (error) {
    if (backend === option("backend")) fail(error);
  }
}

function fix(unsafeFixes: boolean): void {
  if (engine) replace(engine.fix(source.value, { dialect: dialect(), unsafeFixes }));
}

function format(): void {
  if (!engine) return;
  const indent = option("indent");
  const style = indent === "tab" ? {} : ({ indentStyle: "space", indentWidth: Number(indent) } as const);
  replace(engine.format(source.value, { dialect: dialect(), ...style }));
}

source.value ||= EXAMPLE;
source.addEventListener("input", () => run(lint));
form.addEventListener("change", ({ target }) => {
  if ((target as HTMLSelectElement).name === "backend") void load();
  else run(lint);
});
element("format").addEventListener("click", () => run(format));
element("fix").addEventListener("click", () => run(() => fix(false)));
element("unsafe-fix").addEventListener("click", () => run(() => fix(true)));
void load();
