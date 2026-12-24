// 行単位の unified diff。

/** `a[from]` と `b[to]` が等しい行の組。 */
type Pair = [from: number, to: number];
interface Change { fromStart: number; fromEnd: number; toStart: number; toEnd: number }

const CONTEXT = 3;

/** 行末の改行も含めて分ける。 */
const splitLines = (text: string) => (text === "" ? [] : text.split(/(?<=\n)/));

/** 両方の範囲に 1 回だけ現れる行の組のうち、順序が揃う最長の列。 */
function anchors(a: string[], b: string[], range: Change): Pair[] {
  const seen = new Map<string, { from: number; to: number; count: number }>();
  for (let from = range.fromStart; from < range.fromEnd; from++) {
    const known = seen.get(a[from]!);
    if (known) known.count = Infinity;
    else seen.set(a[from]!, { from, to: -1, count: 0 });
  }
  for (let to = range.toStart; to < range.toEnd; to++) {
    const known = seen.get(b[to]!);
    if (!known) continue;
    known.to = to;
    known.count++;
  }
  // 最長増加部分列。`tails[n]` は、長さ n + 1 の列の末尾のうち `to` が最小のもの。
  interface Node { pair: Pair; previous?: Node }
  const tails: Node[] = [];
  for (const { from, to, count } of seen.values()) {
    if (count !== 1) continue;
    let low = 0;
    let high = tails.length;
    while (low < high) {
      const middle = (low + high) >> 1;
      if (tails[middle]!.pair[1] < to) low = middle + 1;
      else high = middle;
    }
    tails[low] = { pair: [from, to], previous: tails[low - 1] };
  }
  const pairs: Pair[] = [];
  for (let node = tails.at(-1); node; node = node.previous) pairs.push(node.pair);
  return pairs.reverse();
}

/**
 * 変更された範囲を順に `changes` に加える（patience diff）。
 * 最小の差分とは限らないが、全行のインデントが変わる入力でも行数にほぼ比例する時間で終わる。
 */
function compare(a: string[], b: string[], range: Change, changes: Change[]): void {
  let { fromStart, fromEnd, toStart, toEnd } = range;
  while (fromStart < fromEnd && toStart < toEnd && a[fromStart] === b[toStart]) {
    fromStart++;
    toStart++;
  }
  while (fromStart < fromEnd && toStart < toEnd && a[fromEnd - 1] === b[toEnd - 1]) {
    fromEnd--;
    toEnd--;
  }
  if (fromStart === fromEnd && toStart === toEnd) return;
  const pairs = anchors(a, b, { fromStart, fromEnd, toStart, toEnd });
  if (pairs.length === 0) {
    changes.push({ fromStart, fromEnd, toStart, toEnd });
    return;
  }
  for (const [from, to] of [...pairs, [fromEnd, toEnd] as Pair]) {
    compare(a, b, { fromStart, fromEnd: from, toStart, toEnd: to }, changes);
    fromStart = from + 1;
    toStart = to + 1;
  }
}

/** 行番号は 1 始まり。空の範囲は、直前の行の番号で表す。 */
const span = (start: number, end: number) => `${end > start ? start + 1 : start},${end - start}`;

export function unifiedDiff(path: string, before: string, after: string): string {
  const a = splitLines(before);
  const b = splitLines(after);
  const changes: Change[] = [];
  compare(a, b, { fromStart: 0, fromEnd: a.length, toStart: 0, toEnd: b.length }, changes);

  const hunks: Change[][] = [];
  for (const change of changes) {
    const last = hunks.at(-1);
    if (last && change.fromStart - last.at(-1)!.fromEnd <= CONTEXT * 2) last.push(change);
    else hunks.push([change]);
  }

  let output = `--- ${path}\n+++ ${path}\n`;
  const emit = (prefix: string, lines: string[]) => {
    for (const line of lines) {
      output += `${prefix}${line}`;
      if (!line.endsWith("\n")) output += "\n\\ No newline at end of file\n";
    }
  };
  for (const hunk of hunks) {
    const first = hunk[0]!;
    const last = hunk.at(-1)!;
    const leading = Math.min(CONTEXT, first.fromStart);
    const trailing = Math.min(CONTEXT, a.length - last.fromEnd);
    let position = first.fromStart - leading;
    output += `@@ -${span(position, last.fromEnd + trailing)} +${span(first.toStart - leading, last.toEnd + trailing)} @@\n`;
    for (const { fromStart, fromEnd, toStart, toEnd } of hunk) {
      emit(" ", a.slice(position, fromStart));
      emit("-", a.slice(fromStart, fromEnd));
      emit("+", b.slice(toStart, toEnd));
      position = fromEnd;
    }
    emit(" ", a.slice(position, position + trailing));
  }
  return output;
}
