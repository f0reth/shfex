// 変換後の文字列を、エディターの編集に変換する。
import type { Range, TextEdit } from "shfex";
import * as vscode from "vscode";

export function toRange({ start, end }: Range): vscode.Range {
  return new vscode.Range(start.line, start.character, end.line, end.character);
}

/** `source` の行の区切りは LF か CRLF だけとする。エディターの文書は、常にこれを満たす。 */
export function applyEdits(source: string, edits: TextEdit[]): string {
  const lines = [0];
  for (let at = source.indexOf("\n"); at !== -1; at = source.indexOf("\n", at + 1)) lines.push(at + 1);
  const offset = ({ line, character }: Range["start"]) => lines[line]! + character;
  let output = source;
  for (const { start, end, newText } of edits
    .map(({ range, newText }) => ({ start: offset(range.start), end: offset(range.end), newText }))
    .sort((a, b) => b.start - a.start || b.end - a.end)) {
    output = output.slice(0, start) + newText + output.slice(end);
  }
  return output;
}

/** サロゲートペアの後半。 */
const isLowSurrogate = (text: string, offset: number) => (text.charCodeAt(offset) & 0xfc00) === 0xdc00;

function positionAt(text: string, offset: number): vscode.Position {
  const before = text.slice(0, offset);
  return new vscode.Position(before.split("\n").length - 1, offset - (before.lastIndexOf("\n") + 1));
}

/**
 * `source` を `output` にする編集。異なる部分だけを置き換え、カーソルの位置を保つ。
 * エディターは改行コードを文書ごとに 1 つしか持てないため、CRLF が残る出力では CRLF のままとする。
 * エディターで変化がなければ空配列。
 */
export function toTextEdits(source: string, output: string): vscode.TextEdit[] {
  const isCrlf = source.includes("\r\n");
  const edits: vscode.TextEdit[] = [];
  if (isCrlf && output.includes("\n") && !output.includes("\r\n")) {
    edits.push(vscode.TextEdit.setEndOfLine(vscode.EndOfLine.LF));
  }
  const text = isCrlf ? output.replace(/\r?\n/g, "\r\n") : output;
  if (text === source) return edits;

  const shorter = Math.min(source.length, text.length);
  let start = 0;
  while (start < shorter && source[start] === text[start]) start++;
  if (isLowSurrogate(source, start) || isLowSurrogate(text, start)) start--;
  let suffix = 0;
  while (suffix < shorter - start && source.at(-1 - suffix) === text.at(-1 - suffix)) suffix++;
  if (isLowSurrogate(source, source.length - suffix)) suffix--;
  const range = new vscode.Range(positionAt(source, start), positionAt(source, source.length - suffix));
  edits.unshift(vscode.TextEdit.replace(range, text.slice(start, text.length - suffix)));
  return edits;
}
