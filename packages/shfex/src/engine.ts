import type { LoadedCore } from "./loader.js";
import type { Engine } from "./types.js";

/** コアは、呼び出し側の誤りを `{ error }`、実装の誤りを `{ internalError }` で返す。 */
function decode<T extends object>(json: string): T {
  const response = JSON.parse(json) as T | { error: string } | { internalError: string };
  if ("error" in response) throw new TypeError(response.error as string);
  if ("internalError" in response) {
    throw new Error(`internal error: ${response.internalError as string}`);
  }
  return response as T;
}

/** 文字列以外を FFI に渡すと、バックエンドごとに異なる結果や例外になる。 */
function checkSource(source: unknown): string {
  if (typeof source !== "string") throw new TypeError("source must be a string");
  return source;
}

function encode(value: unknown): string {
  // undefined や関数では、型定義と異なり undefined が返る。
  const json = JSON.stringify(value) as string | undefined;
  if (json === undefined) throw new TypeError("input must be a JSON object");
  // `JSON.stringify` は単独のサロゲートを `\ud800` の形にするが、`@json.parse` はこれを拒否する。
  // エスケープされていない文字なら受け付ける。
  return json.replace(/\\\\|\\u(d[89a-f][0-9a-f]{2})/gi, (match, hex?: string) =>
    hex === undefined ? match : String.fromCharCode(parseInt(hex, 16)),
  );
}

export function toEngine({ backend, core }: LoadedCore): Engine {
  return {
    backend,
    lint: (source, options = {}) => decode(core.lint(checkSource(source), encode(options))),
    format: (source, options = {}) => decode(core.format(checkSource(source), encode(options))),
    fix: (source, options = {}) => decode(core.fix(checkSource(source), encode(options))),
    resolveConfig: (request) => decode(core.resolveConfig(encode(request))),
  };
}
