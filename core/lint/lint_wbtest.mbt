///|
test "every rule code has a rule" {
  assert_eq(rules.map(rule => rule.code), [..@diagnostic.rule_codes])
}
