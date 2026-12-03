#!/usr/bin/env bats
SCRIPT="$BATS_TEST_DIRNAME/../scripts/baseline.sh"

setup() {
  REPO="$(mktemp -d)"; cd "$REPO"
  git init -q -b main; git config user.email t@t; git config user.name t
  echo a > app.js; git add -A; git commit -qm fork
  FORK=$(git rev-parse HEAD)
}
teardown() { rm -rf "$REPO"; }
commit() { git add -A; git commit -qm c; git rev-parse HEAD; }

@test "PR atrasado: a baseline é o ponto onde o PR saiu, não a ponta da base" {
  git switch -q -c pr; echo b > package.json; HEAD_SHA=$(commit)
  git switch -q main; echo c > security.yml; BASE_TIP=$(commit)
  run bash "$SCRIPT" "$REPO" "$BASE_TIP" "$HEAD_SHA"
  [ "$output" = "sha=$FORK" ] || return 1
}

@test "PR em dia com a base: a baseline é a ponta da base" {
  git switch -q -c pr; echo b > package.json; HEAD_SHA=$(commit)
  run bash "$SCRIPT" "$REPO" "$FORK" "$HEAD_SHA"
  [ "$output" = "sha=$FORK" ] || return 1
}

@test "base que não está no clone: falha" {
  run bash "$SCRIPT" "$REPO" "$(printf '%040d' 1)" "$FORK"
  [ "$status" -ne 0 ] || return 1
}

@test "base que não está no clone: não imprime baseline" {
  run bash "$SCRIPT" "$REPO" "$(printf '%040d' 1)" "$FORK"
  [[ "$output" != *"sha="* ]] || return 1
}

@test "históricos sem ancestral comum: falha" {
  git switch -q --orphan solta; echo z > z.txt; ORPHAN=$(commit)
  run bash "$SCRIPT" "$REPO" "$FORK" "$ORPHAN"
  [ "$status" -ne 0 ] || return 1
}

@test "SHA que é opção do git: falha sem criar arquivo" {
  run bash "$SCRIPT" "$REPO" "--output=$REPO/pwned" "$FORK"
  [ ! -e "$REPO/pwned" ] || return 1
}

@test "SHA que é opção do git: falha" {
  run bash "$SCRIPT" "$REPO" "--output=$REPO/pwned" "$FORK"
  [ "$status" -eq 2 ] || return 1
}
