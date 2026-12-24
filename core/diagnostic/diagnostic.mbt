///|
/// 診断と修正候補。位置はソースのオフセットで持ち、JSON にするときに行と桁へ変換する。

///|
#derive(Eq, Debug)
pub(all) enum Severity {
  Error
  Warning
  Info
}

///|
/// `start` から `end` までを `text` に置き換える。
#derive(Eq, Debug)
pub(all) struct Edit {
  start : Int32
  end : Int32
  text : String
}

///|
/// 1 つの修正候補。`edits` はすべて同時に適用する。
#derive(Eq, Debug)
pub(all) struct Fix {
  title : String
  safe : Bool
  edits : Array[Edit]
}

///|
#derive(Eq, Debug)
pub(all) struct Diagnostic {
  code : String
  message : String
  severity : Severity
  start : Int32
  end : Int32
  /// 先頭を推奨とする。
  fixes : Array[Fix]
}

///|
/// 8章の Diagnostic の配列。
pub fn to_json(diagnostics : Array[Diagnostic], source : String) -> Json {
  let lines = @syntax.LineIndex::new(source)
  let range = (start, end) => {
    ({ "start": position(lines, start), "end": position(lines, end) } : Json)
  }
  Json::array(
    diagnostics.map(diagnostic => {
      let fixes = diagnostic.fixes.map(fix => {
        let edits = fix.edits.map(edit => {
          (
            {
              "range": range(edit.start, edit.end),
              "newText": Json::string(edit.text),
            } : Json)
        })
        (
          {
            "title": Json::string(fix.title),
            "safety": if fix.safe {
              "safe"
            } else {
              "unsafe"
            },
            "edits": Json::array(edits),
          } : Json)
      })
      (
        {
          "code": Json::string(diagnostic.code),
          "message": Json::string(diagnostic.message),
          "severity": match diagnostic.severity {
            Error => "error"
            Warning => "warning"
            Info => "info"
          },
          "range": range(diagnostic.start, diagnostic.end),
          "fixes": Json::array(fixes),
        } : Json)
    }),
  )
}

///|
fn position(lines : @syntax.LineIndex, offset : Int32) -> Json {
  let (line, character) = lines.position(offset)
  {
    "line": Json::number(line.to_double()),
    "character": Json::number(character.to_double()),
  }
}

///|
/// 利用者の誤りではなく実装の誤り。処理中の結果は返さない。
pub(all) suberror InternalError {
  InternalError(String)
}
