// dist/core.js は MoonBit の JS バックエンドの成果物。
export function lint(source: string, options: string): string;
export function format(source: string, options: string): string;
export function fix(source: string, options: string): string;
export function resolveConfig(request: string): string;
