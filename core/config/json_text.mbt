///|
/// JSON の出力。標準ライブラリの `Json::stringify` は、エスケープする文字の直後に
/// 単独の下位サロゲートがあると異常終了する。JS の文字列には単独のサロゲートも含まれうる。

///|
pub fn to_json_text(value : Json) -> String {
  let output = StringBuilder()
  write_json(output, value)
  output.to_string()
}

///|
fn write_json(output : StringBuilder, value : Json) -> Unit {
  match value {
    String(text) => write_json_string(output, text)
    Array(items) => {
      output.write_char('[')
      for i, item in items {
        if i > 0 {
          output.write_char(',')
        }
        write_json(output, item)
      }
      output.write_char(']')
    }
    Object(fields) => {
      output.write_char('{')
      let mut is_first = true
      for key, item in fields {
        if !is_first {
          output.write_char(',')
        }
        is_first = false
        write_json_string(output, key)
        output.write_char(':')
        write_json(output, item)
      }
      output.write_char('}')
    }
    _ => output.write_string(value.stringify())
  }
}

///|
fn write_json_string(output : StringBuilder, text : String) -> Unit {
  output.write_char('"')
  let mut copied = 0
  for i in 0..<text.length() {
    let unit = text[i].to_int()
    if unit >= 0x20 && unit != '"' && unit != '\\' {
      continue
    }
    output.write_view(text[copied:i])
    copied = i + 1
    match unit {
      '"' => output.write_string("\\\"")
      '\\' => output.write_string("\\\\")
      '\n' => output.write_string("\\n")
      '\r' => output.write_string("\\r")
      '\t' => output.write_string("\\t")
      _ => {
        let hex = "0123456789abcdef"
        output.write_string("\\u00")
        output.write_view(hex[unit / 16:unit / 16 + 1])
        output.write_view(hex[unit % 16:unit % 16 + 1])
      }
    }
  }
  output.write_view(text[copied:])
  output.write_char('"')
}
