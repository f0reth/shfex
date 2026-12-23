#!/usr/bin/env bash
# バックアップを作成して、結果を通知する 🚀
保存先="/var/backups/日本語 フォルダー"
mkdir -p "$保存先" || { echo 'ディレクトリを作成できません ❌' >&2; exit 1; }
for file in *.txt; do
	cp "$file" "$保存先/${file%.txt}_控え.txt" && echo "コピー完了：$file ✅"
done
printf '%s\n' "naïve café — e\u0301 結合文字: é" '𠮷野家 👨‍👩‍👧‍👦' # サロゲートペアと結合文字
echo "合計: $(ls "$保存先" | wc -l) 件"
