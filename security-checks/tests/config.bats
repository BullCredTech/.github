#!/usr/bin/env bats
SCRIPT="$BATS_TEST_DIRNAME/../scripts/config.sh"

setup() { REPO="$(mktemp -d)"; mkdir -p "$REPO/.github"; }
teardown() { rm -rf "$REPO"; }
cfg() { cat > "$REPO/.github/security-checks.yml"; }

@test "sem arquivo: tudo vazio e config_present=false" {
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"config_present=false"* ]] || return 1
  [[ "$output" == *"license_exceptions="* ]] || return 1
  [[ "$output" == *"skip="* ]] || return 1
}

@test "arquivo válido: emite listas" {
  cfg <<'EOT'
version: 1
docs_paths: ["handbook/**", "notes/**"]
license:
  extra_allowed: ["CC-BY-4.0", "MPL-2.0"]
semgrep:
  extra_configs: ["p/python"]
skip:
  - check: trivy
    reason: "Repo só de documentação"
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"config_present=true"* ]] || return 1
  [[ "$output" == *"docs_paths=handbook/**,notes/**"* ]] || return 1
  [[ "$output" == *"license_extra=CC-BY-4.0;MPL-2.0"* ]] || return 1
  [[ "$output" == *"semgrep_extra=--config p/python"* ]] || return 1
  [[ "$output" == *"skip=trivy"* ]] || return 1
}

@test "versão diferente de 1 falha" {
  cfg <<'EOT'
version: 2
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]
  [[ "$output" == *"version"* ]] || return 1
}

@test "chave desconhecida falha" {
  cfg <<'EOT'
version: 1
desligar_tudo: true
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]
  [[ "$output" == *"desligar_tudo"* ]] || return 1
}

@test "skip sem reason falha" {
  cfg <<'EOT'
version: 1
skip:
  - check: semgrep
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]
  [[ "$output" == *"reason"* ]] || return 1
}

@test "skip do gitleaks não é permitido" {
  cfg <<'EOT'
version: 1
skip:
  - check: gitleaks
    reason: "não quero"
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]
  [[ "$output" == *"gitleaks"* ]] || return 1
}

@test "regra extra do semgrep fora do formato p/ ou r/ falha" {
  cfg <<'EOT'
version: 1
semgrep:
  extra_configs: ["--metrics=off"]
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]
  [[ "$output" == *"extra_configs"* ]] || return 1
}

@test "YAML inválido falha" {
  printf 'version: [1\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]
}

# --- endurecimento ---

falha() { # $1 = trecho esperado na mensagem (opcional)
  [ "$status" -eq 2 ]
  [ -z "$1" ] || [[ "$output" == *"$1"* ]]
}

@test "erro vai só para stderr (stdout vazio)" {
  printf 'version: 2\n' > "$REPO/.github/security-checks.yml"
  out=$(bash "$SCRIPT" "$REPO" 2>/dev/null) && rc=0 || rc=$?
  [ "$rc" -eq 2 ]
  [ -z "$out" ]
}

@test "quebra de linha em docs_paths falha" {
  printf 'version: 1\ndocs_paths: ["a\\nb=c"]\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha "controle"
}
@test "quebra de linha em license.extra_allowed falha" {
  printf 'version: 1\nlicense:\n  extra_allowed: ["MIT\\nskip=trivy"]\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha "controle"
}
@test "quebra de linha em skip[].check falha" {
  printf 'version: 1\nskip:\n  - check: "trivy\\nx=1"\n    reason: "motivo bem longo"\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha "controle"
}
@test "caractere de controle em chave falha" {
  printf 'version: 1\n"a\\nb": 1\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha ""
}

docs() { printf 'version: 1\ndocs_paths: [%s]\n' "$1" > "$REPO/.github/security-checks.yml"; }
@test "docs_paths catch-all ou inválido falha" {
  for e in '"**"' '"*"' '"**/*"' '"*/**"' '""' '"../x"' '"/abs"' '"a,b"' '"a/../b"'; do
    docs "$e"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $e"; return 1; }
  done
}
@test "docs_paths handbook/** passa" {
  docs '"handbook/**"'
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"docs_paths=handbook/**"* ]] || return 1
}

@test "tipos errados falham" {
  for c in \
    'semgrep: {extra_configs: "p/python"}' \
    'semgrep: {extra_configs: {a: b}}' \
    'docs_paths: "docs/**"' \
    'docs_paths: [1]' \
    'license: foo' \
    'semgrep: foo' \
    'license: {extra_allowed: "MIT"}' \
    'skip: foo' \
    'skip: [foo]' \
    'skip: [{check: trivy, reason: "motivo bem longo", foo: 1}]' \
    'skip: [{check: trivy, reason: 42}]'; do
    printf 'version: 1\n%s\n' "$c" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $c"; return 1; }
  done
}
@test "raiz que não é mapa falha" {
  printf -- '- a\n- b\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha ""
}
@test "alias YAML: valor correto ou falha limpa, nunca vazio silencioso" {
  cat > "$REPO/.github/security-checks.yml" <<'EOT'
version: 1
docs_paths: &d ["handbook/**"]
license:
  extra_allowed: ["CC-BY-4.0"]
semgrep:
  extra_configs: ["p/python"]
EOT
  run bash "$SCRIPT" "$REPO"
  if [ "$status" -eq 0 ]; then [[ "$output" == *"docs_paths=handbook/**"* ]] || return 1; else [ "$status" -eq 2 ]; fi
  cat > "$REPO/.github/security-checks.yml" <<'EOT'
version: 1
docs_paths: ["handbook/**"]
license:
  extra_allowed: &d ["CC-BY-4.0"]
semgrep:
  extra_configs: *d
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]
}

@test "reason em branco ou curto falha" {
  for r in '"   "' '"curto"' '"  curto   "'; do
    printf 'version: 1\nskip:\n  - check: trivy\n    reason: %s\n' "$r" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $r"; return 1; }
  done
}

@test "semgrep extra_configs com .., barra final ou longo demais falha" {
  long="p/$(printf 'a%.0s' $(seq 1 100))"
  for e in '"p/../x"' '"r/"' '"p/x/"' "\"$long\""; do
    printf 'version: 1\nsemgrep:\n  extra_configs: [%s]\n' "$e" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $e"; return 1; }
  done
}

@test "version string \"1\" falha" {
  printf 'version: "1"\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha "version"
}

@test "license.extra_allowed inválidos falham, válidos passam" {
  for e in '"MIT;GPL-3.0"' '"*"' '""' '"A,B"' '"a b"'; do
    printf 'version: 1\nlicense:\n  extra_allowed: [%s]\n' "$e" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $e"; return 1; }
  done
  printf 'version: 1\nlicense:\n  extra_allowed: ["CC-BY-4.0", "LicenseRef-Bull-1", "GPL-2.0+"]\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"license_extra=CC-BY-4.0;LicenseRef-Bull-1;GPL-2.0+"* ]] || return 1
}

@test "skip duplicado é deduplicado" {
  cfg <<'EOT'
version: 1
skip:
  - {check: trivy, reason: "motivo bem longo"}
  - {check: trivy, reason: "outro motivo longo"}
  - {check: license, reason: "motivo bem longo"}
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"skip=license,trivy"* ]] || return 1
}

@test "arquivo symlink falha" {
  printf 'version: 1\n' > "$REPO/real.yml"
  ln -s "$REPO/real.yml" "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha "symlink"
}

@test "arquivo vazio falha" {
  : > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha "vazio"
}

@test "funciona em qualquer raiz (diretório temporário fora de repo)" {
  d="$(mktemp -d)"; mkdir "$d/.github"; printf 'version: 1\n' > "$d/.github/security-checks.yml"
  run bash "$SCRIPT" "$d"; rm -rf "$d"
  [ "$status" -eq 0 ]
  [[ "$output" == *"config_present=true"* ]] || return 1
}

@test "docs_paths só aceita dir/** (segmentos literais + **)" {
  for e in '"s*"' '"*.js"' '"**/handbook/**"' '"handbook"' '"handbook/*"' '"**/*.md"' '"handbook/**/x"' '"a/./b/**"'; do
    docs "$e"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $e"; return 1; }
  done
  docs '"notes/**", "a/b-c/d_e.f/**"'
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
}

@test "extra_allowed aceita ids SPDX com -only e -or-later" {
  cfg <<'EOT'
version: 1
license:
  extra_allowed: ["GPL-2.0-or-later", "LGPL-3.0-only", "AGPL-3.0-or-later", "GPL-2.0+"]
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"license_extra=GPL-2.0-or-later;LGPL-3.0-only;AGPL-3.0-or-later;GPL-2.0+"* ]] || return 1
}

# --- license.python: versão do Python do check por projeto ---

linha() { printf '%s\n' "$output" | grep -qx -- "$1"; }

@test "license.python: emite caminho=versão na ordem declarada" {
  cfg <<'EOT'
version: 1
license:
  python:
    - path: src/ml/modelo-a
      version: "3.10"
    - path: .
      version: "3.11"
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  linha "license_python=src/ml/modelo-a=3.10;.=3.11"
}

@test "license.python ausente: license_python vazio, com e sem arquivo" {
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  linha "license_python="
  printf 'version: 1\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  linha "license_python="
}

@test "license.python: versão sem aspas (o YAML lê 3.10 como 3.1) falha com a dica" {
  printf 'version: 1\nlicense:\n  python:\n    - path: svc\n      version: 3.10\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"; falha "aspas"
}

@test "license.python: versão fora de 3.9 a 3.14 falha" {
  for v in '"3.8"' '"3"' '"3.10.1"' '"2.7"' '"3.15"' '"3.1"' '" 3.10"' '"3.10 "' '""' '"3.x"'; do
    printf 'version: 1\nlicense:\n  python:\n    - path: svc\n      version: %s\n' "$v" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $v"; return 1; }
  done
  for v in 3.9 3.10 3.12 3.14; do
    printf 'version: 1\nlicense:\n  python:\n    - path: svc\n      version: "%s"\n' "$v" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 0 ] || { echo "recusou: $v"; return 1; }
  done
}

@test "license.python: caminho inválido falha" {
  for p in '"../x"' '"/abs"' '"a/../b"' '"a/./b"' '"a/"' '"a//b"' '"a/*"' '"*"' '""' '"a b"' '"a;b"' '"a=b"' '"./a"' '".."' '"a,b"'; do
    printf 'version: 1\nlicense:\n  python:\n    - path: %s\n      version: "3.10"\n' "$p" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $p"; return 1; }
  done
  for p in svc src/ml/modelo_2_1 . a.b/c-d; do
    printf 'version: 1\nlicense:\n  python:\n    - path: "%s"\n      version: "3.10"\n' "$p" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 0 ] || { echo "recusou: $p"; return 1; }
  done
}

@test "license.python: caminho repetido falha" {
  cfg <<'EOT'
version: 1
license:
  python:
    - {path: svc, version: "3.10"}
    - {path: svc, version: "3.11"}
EOT
  run bash "$SCRIPT" "$REPO"; falha "repetido"
}

@test "license.python: tipos errados, item incompleto e chave desconhecida falham" {
  for c in \
    'license: {python: "3.10"}' \
    'license: {python: {path: svc, version: "3.10"}}' \
    'license: {python: [svc]}' \
    'license: {python: [{path: svc}]}' \
    'license: {python: [{version: "3.10"}]}' \
    'license: {python: [{path: 1, version: "3.10"}]}' \
    'license: {python: [{path: [svc], version: "3.10"}]}' \
    'license: {python: [{path: svc, version: "3.10", reason: "motivo bem longo"}]}'; do
    printf 'version: 1\n%s\n' "$c" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "passou: $c"; return 1; }
  done
}

@test "license.exceptions: emite JSON numa linha, com motivo que tem ; e =" {
  cfg <<'EOT'
version: 1
license:
  exceptions:
    - ecosystem: npm
      package: jsonify
      version: "0.0.1"
      license: "Public Domain"
      reason: "Public Domain; código morto (só carrega sem JSON nativo), a=b"
    - ecosystem: pypi
      package: Foo_Bar.baz
      version: 1.2.3rc1
      license: Proprietary
      reason: pacote interno
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *'license_exceptions=[{"ecosystem":"npm","package":"jsonify","version":"0.0.1","license":"Public Domain","reason":"Public Domain; código morto (só carrega sem JSON nativo), a=b"},{"ecosystem":"pypi","package":"Foo_Bar.baz","version":"1.2.3rc1","license":"Proprietary","reason":"pacote interno"}]'* ]] || return 1
  [ "$(printf '%s\n' "$output" | grep -c '^license_exceptions=')" -eq 1 ]
}

@test "license.exceptions ausente: license_exceptions vazio" {
  printf 'version: 1\nlicense:\n  extra_allowed: ["MPL-2.0"]\n' > "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nlicense_exceptions=\n'* ]] || return 1
}

# item de license.exceptions com um campo trocado ($1 = campos no formato de mapa YAML em linha)
exc_item() { printf 'version: 1\nlicense:\n  exceptions:\n    - {%s}\n' "$1" > "$REPO/.github/security-checks.yml"; }
OK_ITEM='ecosystem: npm, package: jsonify, version: "0.0.1", license: "Public Domain", reason: motivo'

@test "license.exceptions: item válido de referência passa" {
  exc_item "$OK_ITEM"
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
}

@test "license.exceptions: campo faltando ou em branco falha" {
  for item in 'package: jsonify, version: "0.0.1", license: "Public Domain", reason: motivo' \
    'ecosystem: npm, version: "0.0.1", license: "Public Domain", reason: motivo' \
    'ecosystem: npm, package: jsonify, license: "Public Domain", reason: motivo' \
    'ecosystem: npm, package: jsonify, version: "0.0.1", reason: motivo' \
    'ecosystem: npm, package: jsonify, version: "0.0.1", license: "Public Domain"' \
    'ecosystem: npm, package: jsonify, version: "0.0.1", license: "Public Domain", reason: "  "'; do
    exc_item "$item"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "aceitou: $item"; return 1; }
    [[ "$output" == *"license.exceptions"* ]] || return 1
  done
}

@test "license.exceptions: license vazio ou opaco falha" {
  for l in '""' '"  "' 'UNKNOWN' '"n/a"' '"SEE LICENSE IN LICENSE"' '"see licence in COPYING"'; do
    exc_item "ecosystem: npm, package: jsonify, version: \"0.0.1\", license: $l, reason: motivo"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "aceitou: $l"; return 1; }
    [[ "$output" == *"license vazio ou opaco"* ]] || return 1
  done
}

@test "license.exceptions: ecosystem fora de npm e pypi falha; escopo só no npm" {
  for e in pip NPM go '""'; do
    exc_item "ecosystem: $e, package: jsonify, version: \"0.0.1\", license: MIT, reason: motivo"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "aceitou: $e"; return 1; }
    [[ "$output" == *"ecosystem"* ]] || return 1
  done
  exc_item 'ecosystem: pypi, package: "@scope/x", version: "1.0", license: MIT, reason: motivo'
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]; [[ "$output" == *"package inválido para pypi"* ]] || return 1
  exc_item 'ecosystem: npm, package: "@scope/x", version: "1.0.0", license: MIT, reason: motivo'
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
}

@test "license.exceptions: versão com range, curinga ou sem aspas falha" {
  for v in '"^0.0.1"' '"~0.0.1"' '">=0.0.1"' '"0.0.x"' '"0.X"' '"*"' '"latest"' '"0.0.1 || 0.0.2"' '"1.0.0 - 2.0.0"' '""' '1.0'; do
    exc_item "ecosystem: npm, package: jsonify, version: $v, license: MIT, reason: motivo"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "aceitou: $v"; return 1; }
    [[ "$output" == *"version"* ]] || return 1
  done
}

@test "license.exceptions: package inválido falha" {
  for p in '"a b"' '"../x"' '"@Escopo/x"' '"x;y"' '"@scope/"' '"-x"' '""'; do
    exc_item "ecosystem: npm, package: $p, version: \"1.0.0\", license: MIT, reason: motivo"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "aceitou: $p"; return 1; }
    [[ "$output" == *"package"* ]] || return 1
  done
}

@test "license.exceptions: item repetido no mesmo ecossistema falha; em outro passa" {
  cfg <<'EOT'
version: 1
license:
  exceptions:
    - {ecosystem: npm, package: jsonify, version: "0.0.1", license: MIT, reason: um}
    - {ecosystem: npm, package: jsonify, version: "0.0.1", license: MIT, reason: dois}
EOT
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]; [[ "$output" == *"repetido: npm jsonify@0.0.1"* ]] || return 1
  sed -i.bak '$s/ecosystem: npm/ecosystem: pypi/' "$REPO/.github/security-checks.yml"
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 0 ]
}

@test "license.exceptions: chave desconhecida e tipos errados falham" {
  for c in 'exceptions: {package: jsonify}' 'exceptions: ["jsonify@0.0.1"]' \
    'exceptions: [{ecosystem: npm, package: jsonify, version: "0.0.1", license: MIT, reason: x, extra: y}]' \
    'exceptions: [{ecosystem: npm, package: [jsonify], version: "0.0.1", license: MIT, reason: x}]' \
    'exceptions: [{ecosystem: npm, package: jsonify, version: "0.0.1", license: [MIT], reason: x}]'; do
    printf 'version: 1\nlicense:\n  %s\n' "$c" > "$REPO/.github/security-checks.yml"
    run bash "$SCRIPT" "$REPO"
    [ "$status" -eq 2 ] || { echo "aceitou: $c"; return 1; }
    [[ "$output" == *"license.exceptions"* ]] || return 1
  done
}

@test "license.exceptions: quebra de linha no motivo falha" {
  exc_item 'ecosystem: npm, package: jsonify, version: "0.0.1", license: MIT, reason: "a\nlicense_extra=GPL-3.0"'
  run bash "$SCRIPT" "$REPO"
  [ "$status" -eq 2 ]
  [[ "$output" != *"license_extra=GPL"* ]] || return 1
}
