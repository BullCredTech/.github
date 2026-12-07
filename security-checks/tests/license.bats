#!/usr/bin/env bats
SCRIPT="$BATS_TEST_DIRNAME/../scripts/license.sh"
setup() { REPO="$(mktemp -d)"; SHIMS="$(mktemp -d)"; }
teardown() { rm -rf "$REPO" "$SHIMS"; }

@test "detect: monorepo com node, python, go e flutter" {
  mkdir -p "$REPO/apis/a" "$REPO/lambdas/b" "$REPO/svc" "$REPO/app" "$REPO/apis/a/node_modules/x"
  echo '{}' > "$REPO/apis/a/package.json"; echo '{}' > "$REPO/apis/a/package-lock.json"
  echo '{}' > "$REPO/apis/a/node_modules/x/package.json"
  echo 'x' > "$REPO/lambdas/b/requirements.txt"
  echo 'module m' > "$REPO/svc/go.mod"
  echo 'name: app' > "$REPO/app/pubspec.yaml"
  run bash "$SCRIPT" detect "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"node=true"* ]] || return 1; [[ "$output" == *"python=true"* ]] || return 1
  [[ "$output" == *"go=true"* ]] || return 1; [[ "$output" == *"flutter=true"* ]] || return 1
}

@test "detect: repo sem dependência" {
  echo "# docs" > "$REPO/README.md"
  run bash "$SCRIPT" detect "$REPO"
  [[ "$output" == *"node=false"* ]] || return 1; [[ "$output" == *"python=false"* ]] || return 1
  [[ "$output" == *"go=false"* ]] || return 1; [[ "$output" == *"flutter=false"* ]] || return 1
}

@test "detect ignora a pasta .org-security" {
  mkdir -p "$REPO/.org-security/x"; echo '{}' > "$REPO/.org-security/x/package.json"
  run bash "$SCRIPT" detect "$REPO"
  [[ "$output" == *"node=false"* ]] || return 1
}

@test "check: repo sem subprojeto não falha" {
  echo "# docs" > "$REPO/README.md"
  run bash "$SCRIPT" check "$REPO" "$BATS_TEST_DIRNAME/../license-allowlist.txt" ""
  [ "$status" -eq 0 ]
  [[ "$output" == *"nada a verificar"* ]] || return 1
}

@test "comando inválido sai com 2" {
  run bash "$SCRIPT" foo "$REPO"
  [ "$status" -eq 2 ]
}

ALLOW="$BATS_TEST_DIRNAME/../license-allowlist.txt"
WS="$BATS_TEST_DIRNAME/../scripts/workspaces.js"
shim() { printf '#!/bin/sh\n%s\n' "$2" > "$SHIMS/$1"; chmod +x "$SHIMS/$1"; }
mkpkg() { mkdir -p "$REPO/$1"; printf '{"name":"%s","version":"%s"}' "$2" "$3" > "$REPO/$1/package.json"; }
# npm falso: ci ok; query imprime o conteúdo de $SHIMS/query.json
shim_npm() { shim npm 'case "$1" in query) cat "'"$SHIMS"'/query.json" ;; *) exit 0 ;; esac'; }
node_proj() { # $1 = dir relativo; cria package.json + lockfile
  mkdir -p "$REPO/$1"; printf '{"name":"p","version":"1.0.0"}' > "$REPO/$1/package.json"; echo '{}' > "$REPO/$1/package-lock.json"
}
ws_root() { # raiz com workspaces packages/*, um workspace "a" sem lockfile
  mkdir -p "$REPO/packages/a"
  printf '{"name":"root","version":"1.0.0","private":true,"workspaces":["packages/*"],"dependencies":{"x":"1"}}' > "$REPO/package.json"
  echo '{}' > "$REPO/package-lock.json"
  printf '{"name":"a","version":"2.0.0","dependencies":{"y":"1"}}' > "$REPO/packages/a/package.json"
}

# ---------- workspaces.js ----------
@test "declared: array, objeto, ausente, vazio" {
  printf '{"workspaces":["a/*"]}' > "$REPO/package.json"; run node "$WS" declared "$REPO"; [ "$output" = true ]
  printf '{"workspaces":{"packages":["a/*"]}}' > "$REPO/package.json"; run node "$WS" declared "$REPO"; [ "$output" = true ]
  printf '{"name":"x"}' > "$REPO/package.json"; run node "$WS" declared "$REPO"; [ "$output" = false ]
  printf '{"workspaces":[]}' > "$REPO/package.json"; run node "$WS" declared "$REPO"; [ "$output" = false ]
}

@test "declared: JSON inválido ou workspaces malformado falha (nunca 'sem workspaces')" {
  printf '{nao e json' > "$REPO/package.json"; run node "$WS" declared "$REPO"; [ "$status" -eq 1 ]
  for w in '5' '"packages/*"' '{"nope":1}' '[1,2]' '{"packages":"x"}'; do
    printf '{"workspaces":%s}' "$w" > "$REPO/package.json"
    run node "$WS" declared "$REPO"
    [ "$status" -eq 1 ] || { echo "passou: $w"; return 1; }
  done
  rm -f "$REPO/package.json"; run node "$WS" declared "$REPO"; [ "$status" -eq 1 ]
}

@test "npmdirs e yarndirs leem a resposta do gerenciador" {
  run bash -c "echo '[{\"path\":\"$REPO/packages/a\"},{\"location\":\"packages/b\",\"path\":\"/mangled\"}]' | node '$WS' npmdirs '$REPO'"
  [ "$status" -eq 0 ]; [ "$output" = "$REPO/packages/a"$'\n'"$REPO/packages/b" ]
  run bash -c "printf 'yarn workspaces v1.22.22\n{\"a\":{\"location\":\"packages/a\"}}\nDone in 0.01s.\n' | node '$WS' yarndirs '$REPO'"
  [ "$status" -eq 0 ]; [ "$output" = "$REPO/packages/a" ]
  run bash -c "echo 'lixo' | node '$WS' npmdirs '$REPO'"; [ "$status" -eq 1 ]
  run bash -c "echo 'lixo' | node '$WS' yarndirs '$REPO'"; [ "$status" -eq 1 ]
}

@test "hasdeps: dependencies/optionalDependencies, e falha com JSON inválido" {
  printf '{"name":"x"}' > "$REPO/package.json"; run node "$WS" hasdeps "$REPO"; [ "$output" = false ]
  printf '{"dependencies":{}}' > "$REPO/package.json"; run node "$WS" hasdeps "$REPO"; [ "$output" = false ]
  printf '{"dependencies":{"a":"1"}}' > "$REPO/package.json"; run node "$WS" hasdeps "$REPO"; [ "$output" = true ]
  printf '{"optionalDependencies":{"a":"1"}}' > "$REPO/package.json"; run node "$WS" hasdeps "$REPO"; [ "$output" = true ]
  printf '{"devDependencies":{"a":"1"}}' > "$REPO/package.json"; run node "$WS" hasdeps "$REPO"; [ "$output" = false ]
  printf 'quebrado' > "$REPO/package.json"; run node "$WS" hasdeps "$REPO"; [ "$status" -eq 1 ]
}

# ---------- npmwalk (sem rede: node_modules montado à mão) ----------
LIC="$BATS_TEST_DIRNAME/../scripts/licenses.py"
nm() { mkdir -p "$1"; printf '{"name":"%s","version":"%s"%s}' "$2" "$3" "$4" > "$1/package.json"; }
walk_fixture() {
  OUT="$(mktemp -d)"
  printf '{"name":"root","version":"1.0.0","workspaces":["packages/*"],"dependencies":{"a":"1"}}' > "$REPO/package.json"
  N="$REPO/node_modules"
  nm "$N/a" a 1.0.0 ',"license":"MIT"'
  nm "$N/@s/b" @s/b 1.0.0 ',"license":"Apache-2.0"'
  nm "$N/c" c 1.0.0 ',"licenses":[{"type":"MIT"},{"type":"BSD-3-Clause"}]'
  nm "$N/d" d 1.0.0 ',"license":{"type":"ISC"}'
  nm "$N/e" e 1.0.0 ''
  nm "$N/p" p 1.0.0 ',"private":true'
  nm "$N/a/node_modules/is-odd" is-odd 2.0.0 ',"license":"GPL-3.0"'
  nm "$REPO/packages/w" w 1.0.0 ',"license":"UNLICENSED"'
  ln -s ../packages/w "$N/w"
  nm "$REPO/packages/w/node_modules/wdep" wdep 1.0.0 ',"license":"MIT"'
  nm "$OUT/pkg" out-pkg 1.0.0 ',"license":"AGPL-3.0"'
  ln -s "$OUT/pkg" "$N/out-pkg"
  mkdir -p "$N/.bin" "$N/.cache/x"; echo '{}' > "$N/.package-lock.json"; echo '{"name":"lixo"}' > "$N/.cache/x/package.json"
}

@test "npmwalk: percorre aninhados, escopo, licenses legado, objeto, sem licença; pula workspace e raiz" {
  walk_fixture
  run bash "$SCRIPT" npmwalk "$REPO" --expect "$REPO/packages/w"
  rm -rf "$OUT"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"Name":"is-odd","Version":"2.0.0","Path":"node_modules/a/node_modules/is-odd","License":"GPL-3.0"'* ]] || return 1
  [[ "$output" == *'"Name":"@s/b"'* ]] || return 1
  [[ "$output" == *'"License":"MIT OR BSD-3-Clause"'* ]] || return 1
  [[ "$output" == *'"Name":"d","Version":"1.0.0","Path":"node_modules/d","License":"ISC"'* ]] || return 1
  [[ "$output" == *'"Name":"e","Version":"1.0.0","Path":"node_modules/e","License":""'* ]] || return 1
  [[ "$output" == *'"Name":"p"'* ]] || return 1
  [[ "$output" == *'"Name":"wdep"'* ]] || return 1
  [[ "$output" == *'"Name":"out-pkg"'* ]] || return 1
  [[ "$output" != *'"Name":"w"'* ]] || return 1
  [[ "$output" != *'"Name":"root"'* ]] || return 1
  [[ "$output" != *'lixo'* ]] || return 1
}

@test "npmwalk + licenses.py npm: GPL aninhado, symlink para fora e sem licença reprovam" {
  walk_fixture
  bash "$SCRIPT" npmwalk "$REPO" --expect "$REPO/packages/w" > "$REPO/inv.json"
  run python3 "$LIC" npm --allow "MIT;Apache-2.0;BSD-3-Clause;ISC" < "$REPO/inv.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"is-odd"* ]] || return 1; [[ "$output" == *"out-pkg"* ]] || return 1
  [[ "$output" == *"sem licença declarada: e@1.0.0"* ]] || return 1
  [[ "$output" == *"peça exceção"* ]] || return 1
  rm -rf "$REPO/node_modules/a/node_modules/is-odd" "$REPO/node_modules/out-pkg" "$REPO/node_modules/e" "$REPO/node_modules/p"
  bash "$SCRIPT" npmwalk "$REPO" --expect "$REPO/packages/w" > "$REPO/inv.json"
  run python3 "$LIC" npm --allow "MIT;Apache-2.0;BSD-3-Clause;ISC" < "$REPO/inv.json"
  rm -rf "$OUT"
  [ "$status" -eq 0 ]
}

@test "npmwalk: falha fechado com symlink quebrado, pacote sem json, workspace ausente e minimo" {
  walk_fixture
  ln -s /caminho/que/nao/existe "$REPO/node_modules/quebrado"
  run bash "$SCRIPT" npmwalk "$REPO"; [ "$status" -eq 1 ]
  rm "$REPO/node_modules/quebrado"
  mkdir -p "$REPO/node_modules/semjson"
  run bash "$SCRIPT" npmwalk "$REPO"; [ "$status" -eq 1 ]
  rmdir "$REPO/node_modules/semjson"
  run node "$BATS_TEST_DIRNAME/../scripts/npmwalk.js" "$REPO" --expect "$REPO/packages/naoligado"; [ "$status" -eq 1 ]
  mkdir -p "$REPO/packages/semlink"
  run node "$BATS_TEST_DIRNAME/../scripts/npmwalk.js" "$REPO" --expect "$REPO/packages/semlink"; [ "$status" -eq 1 ]
  run node "$BATS_TEST_DIRNAME/../scripts/npmwalk.js" "$REPO" --expect "$REPO/packages/w"; [ "$status" -eq 0 ]
  rm -rf "$OUT" "$REPO/node_modules"
  run node "$BATS_TEST_DIRNAME/../scripts/npmwalk.js" "$REPO" --min 1; [ "$status" -eq 1 ]
  run node "$BATS_TEST_DIRNAME/../scripts/npmwalk.js" "$REPO"; [ "$status" -eq 0 ]; [ "$output" = "[]" ]
}

@test "E1: dois pacotes com o mesmo nome@versão em caminhos diferentes, um GPL: reprova" {
  printf '{"name":"root","version":"1.0.0"}' > "$REPO/package.json"
  N="$REPO/node_modules"
  nm "$N/a" a 1.0.0 ',"license":"MIT"'; nm "$N/b" b 1.0.0 ',"license":"MIT"'
  nm "$N/a/node_modules/dup" dup 1.0.0 ',"license":"MIT"'
  nm "$N/b/node_modules/dup" dup 1.0.0 ',"license":"GPL-3.0"'
  bash "$SCRIPT" npmwalk "$REPO" > "$REPO/inv.json"
  [ "$(grep -o '"Name":"dup"' "$REPO/inv.json" | wc -l | tr -d ' ')" -eq 2 ]
  run python3 "$LIC" npm --allow "MIT" < "$REPO/inv.json"
  [ "$status" -eq 1 ]; [[ "$output" == *"GPL-3.0"* ]] || return 1
}

@test "E2: só a raiz e os workspaces esperados são próprios; link para vendor/ com GPL reprova" {
  printf '{"name":"root","version":"1.0.0"}' > "$REPO/package.json"
  N="$REPO/node_modules"
  nm "$REPO/vendor/gpl-lib" gpl-lib 1.0.0 ',"license":"GPL-3.0"'
  mkdir -p "$N"; ln -s ../vendor/gpl-lib "$N/gpl-lib"
  bash "$SCRIPT" npmwalk "$REPO" > "$REPO/inv.json"
  [[ "$(cat "$REPO/inv.json")" == *'"Name":"gpl-lib"'* ]] || return 1
  run python3 "$LIC" npm --allow "MIT" < "$REPO/inv.json"
  [ "$status" -eq 1 ]; [[ "$output" == *"gpl-lib"* ]] || return 1
  # link para pasta de workspace que NÃO foi esperada também é checado
  nm "$REPO/packages/w" w 1.0.0 ',"license":"GPL-3.0"'; ln -s ../packages/w "$N/w"
  run bash "$SCRIPT" npmwalk "$REPO"
  [[ "$output" == *'"Name":"w"'* ]] || return 1
  run bash "$SCRIPT" npmwalk "$REPO" --expect "$REPO/packages/w"
  [[ "$output" != *'"Name":"w"'* ]] || return 1
}

@test "E3: licença ausente no package.json: arquivo LICENSE reconhecido vale; sem arquivo reprova" {
  printf '{"name":"root","version":"1.0.0"}' > "$REPO/package.json"
  N="$REPO/node_modules"
  nm "$N/com-arquivo" com-arquivo 1.0.0 ''
  printf 'MIT License\n\nPermission is hereby granted, free of charge, to any person obtaining a copy' > "$N/com-arquivo/LICENSE"
  bash "$SCRIPT" npmwalk "$REPO" > "$REPO/inv.json"
  run python3 "$LIC" npm --allow "MIT" < "$REPO/inv.json"
  [ "$status" -eq 0 ]
  nm "$N/sem-arquivo" sem-arquivo 2.0.0 ''
  bash "$SCRIPT" npmwalk "$REPO" > "$REPO/inv.json"
  run python3 "$LIC" npm --allow "MIT" < "$REPO/inv.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"sem licença declarada: sem-arquivo@2.0.0 (node_modules/sem-arquivo)"* ]] || return 1
  [[ "$output" == *"peça exceção"* ]] || return 1
}

@test "E3: licença presente mas estranha (número, lista, objeto sem type) reprova" {
  printf '{"name":"root","version":"1.0.0"}' > "$REPO/package.json"
  N="$REPO/node_modules"
  for v in '5' '["GPL-3.0"]' '{"url":"x"}'; do
    rm -rf "$N"; nm "$N/estranho" estranho 1.0.0 ",\"license\":$v"
    bash "$SCRIPT" npmwalk "$REPO" > "$REPO/inv.json"
    run python3 "$LIC" npm --allow "MIT;GPL-3.0" < "$REPO/inv.json"
    [ "$status" -eq 1 ] || { echo "passou: $v"; return 1; }
  done
}

@test "F1: hasdeps desconta dependências em pacotes irmãos do workspace" {
  printf '{"name":"root","workspaces":["packages/*"]}' > "$REPO/package.json"
  mkdir -p "$REPO/packages/a" "$REPO/packages/b"
  printf '{"name":"a","version":"1.0.0","dependencies":{"b":"1.0.0"}}' > "$REPO/packages/a/package.json"
  printf '{"name":"b","version":"1.0.0"}' > "$REPO/packages/b/package.json"
  run node "$WS" hasdeps "$REPO" "$REPO/packages/a" "$REPO/packages/b"; [ "$output" = false ]
  printf '{"name":"b","version":"1.0.0","dependencies":{"left-pad":"1"}}' > "$REPO/packages/b/package.json"
  run node "$WS" hasdeps "$REPO" "$REPO/packages/a" "$REPO/packages/b"; [ "$output" = true ]
}

# ---------- npm/yarn: falha fechado ----------
@test "node: shim do node que falha reprova" {
  node_proj app; shim node 'exit 1'; shim_npm
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"❌"* ]] || return 1
}

@test "node: npm ci que falha reprova" {
  node_proj app; shim npm 'exit 1'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"❌"* ]] || return 1
}

@test "node: instalado e tudo permitido aprova; GPL aninhado reprova" {
  node_proj app; shim_npm
  printf '{"name":"p","version":"1.0.0","dependencies":{"a":"1"}}' > "$REPO/app/package.json"
  nm "$REPO/app/node_modules/a" a 1.0.0 ',"license":"MIT"'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -eq 0 ]; [[ "$output" == *"✅"* ]] || return 1
  nm "$REPO/app/node_modules/a/node_modules/is-odd" is-odd 2.0.0 ',"license":"GPL-3.0"'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"is-odd"* ]] || return 1
}

@test "node: declara dependências mas nada foi instalado reprova; sem dependências passa" {
  node_proj app; shim_npm
  printf '{"name":"p","version":"1.0.0","dependencies":{"a":"1"}}' > "$REPO/app/package.json"
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]
  printf '{"name":"p","version":"1.0.0"}' > "$REPO/app/package.json"
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -eq 0 ]
}

@test "node: package.json com dependências e sem lockfile reprova; sem dependências é ok" {
  mkdir -p "$REPO/x" "$REPO/y"
  printf '{"name":"y"}' > "$REPO/y/package.json"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -eq 0 ]
  printf '{"name":"x","dependencies":{"a":"1"}}' > "$REPO/x/package.json"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"sem lockfile: dependências não verificáveis"* ]] || return 1
}

@test "pnpm não é suportado: reprova" {
  mkdir -p "$REPO/x"; printf '{"name":"x"}' > "$REPO/x/package.json"; echo 'lockfileVersion: 9' > "$REPO/x/pnpm-lock.yaml"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"pnpm não suportado"* ]] || return 1
}

@test "node: package.json inválido reprova" {
  mkdir -p "$REPO/x"; printf '{quebrado' > "$REPO/x/package.json"; echo '{}' > "$REPO/x/package-lock.json"
  shim_npm
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]
}

@test "node: workspaces malformado reprova" {
  mkdir -p "$REPO/x"; printf '{"name":"x","workspaces":5}' > "$REPO/x/package.json"; echo '{}' > "$REPO/x/package-lock.json"
  shim_npm
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]
}

@test "workspaces: raiz declara mas o npm não retorna nenhum => reprova" {
  ws_root; shim_npm; echo '[]' > "$SHIMS/query.json"
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"workspaces"* ]] || return 1
}

@test "workspaces: npm query que falha reprova" {
  ws_root; shim npm 'case "$1" in query) exit 1 ;; *) exit 0 ;; esac'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]
}

@test "workspaces: diretório fora da raiz reprova" {
  ws_root; out="$(mktemp -d)"; printf '{"name":"z","version":"1.0.0"}' > "$out/package.json"
  shim_npm; printf '[{"path":"%s"}]' "$out" > "$SHIMS/query.json"
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  rm -rf "$out"
  [ "$status" -ne 0 ]; [[ "$output" == *"fora da raiz"* ]] || return 1
}

@test "workspaces: symlink que escapa da raiz reprova" {
  ws_root; out="$(mktemp -d)"; printf '{"name":"z","version":"1.0.0"}' > "$out/package.json"
  rm -rf "$REPO/packages/a"; ln -s "$out" "$REPO/packages/a"
  shim_npm; printf '[{"location":"packages/a"}]' > "$SHIMS/query.json"
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  rm -rf "$out"
  [ "$status" -ne 0 ]; [[ "$output" == *"fora da raiz"* ]] || return 1
}

@test "workspaces: declarado mas não instalado em node_modules reprova" {
  ws_root; shim_npm; printf '[{"location":"packages/a"}]' > "$SHIMS/query.json"
  nm "$REPO/node_modules/x" x 1.0.0 ',"license":"MIT"'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"workspace não instalado"* ]] || return 1
}

@test "workspaces: instalado => aprova, não avisa do workspace sem lockfile; dep não içada do workspace é checada" {
  ws_root; shim_npm; printf '[{"location":"packages/a"}]' > "$SHIMS/query.json"
  nm "$REPO/node_modules/x" x 1.0.0 ',"license":"MIT"'
  ln -s ../packages/a "$REPO/node_modules/a"
  nm "$REPO/packages/a/node_modules/y" y 1.0.0 ',"license":"MIT"'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 workspaces"* ]] || return 1
  [[ "$output" == *"2 pacotes inventariados"* ]] || return 1
  [[ "$output" != *"sem lockfile"* ]] || return 1
  nm "$REPO/packages/a/node_modules/y" y 1.0.0 ',"license":"AGPL-3.0"'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"AGPL"* ]] || return 1
}

@test "achar: subprojeto em build/ e dist/ não fica escondido" {
  mkdir -p "$REPO/build/x" "$REPO/dist/y"; echo '{}' > "$REPO/build/x/package.json"; echo 'module m' > "$REPO/dist/y/go.mod"
  run bash "$SCRIPT" detect "$REPO"
  [[ "$output" == *"node=true"* ]] || return 1; [[ "$output" == *"go=true"* ]] || return 1
}

# ---------- python ----------
@test "pyfiltro: só arquivos de dev/test exatos são pulados" {
  for n in requirements-dev.txt Requirements_DEV.txt requirements.test.txt requirements-dev-extra.txt dev-requirements.txt test-requirements-x.txt requirements-lint.txt requirements-docs.txt; do
    run bash "$SCRIPT" pyfiltro "$n"; [ "$output" = skip ] || { echo "devia pular: $n"; return 1; }
  done
  for n in requirements.txt requirements-devops.txt requirements-contest.txt requirements-latest.txt requirements-prod.txt requirements-testing.txt; do
    run bash "$SCRIPT" pyfiltro "$n"; [ "$output" = install ] || { echo "devia instalar: $n"; return 1; }
  done
}

@test "python: só requirements-dev.txt => nada instalado, nada a verificar" {
  mkdir -p "$REPO/svc"; echo "pacote-que-nao-existe-org-security-xyz==0.0.1" > "$REPO/svc/requirements-dev.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -eq 0 ]
}

@test "python: requirements-devops.txt é instalado (pacote inexistente => reprova)" {
  mkdir -p "$REPO/svc"; echo "pacote-que-nao-existe-org-security-xyz==0.0.1" > "$REPO/svc/requirements-devops.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"❌"* ]] || return 1
}

@test "python: pyproject é instalado mesmo com requirements-dev.txt" {
  mkdir -p "$REPO/svc"
  printf '[project]\nname = "x"\nversion = "0.1"\ndependencies = ["pacote-que-nao-existe-org-security-xyz==0.0.1"]\n' > "$REPO/svc/pyproject.toml"
  echo "pytest" > "$REPO/svc/requirements-dev.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"❌"* ]] || return 1
}

@test "python: falha de instalação reprova" {
  mkdir -p "$REPO/svc"
  echo "pacote-que-nao-existe-org-security-xyz==0.0.1" > "$REPO/svc/requirements.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"licença"* ]] || return 1
}

@test "python: opções e URLs perigosas em requirements são recusadas" {
  mkdir -p "$REPO/svc"
  for l in '-e .' '--editable ./x' '--index-url https://evil.example/simple' '--extra-index-url https://evil.example' '-i https://evil.example' '--find-links https://evil.example' '-f /tmp/x' 'pkg @ https://evil.example/p.whl' 'git+https://github.com/x/y.git#egg=y' 'pkg @ file:///tmp/p.whl' 'http://evil.example/p.tar.gz' 'six @ GIT+HTTPS://x/y' 'six @ HTTPS://x/y.zip' 'six @ ${GITHUB_SERVER_URL}/x' 'six @ ./local.whl' '--pre' '--no-binary :all:' '--only-binary :none:' '--config-settings x=y' './local.whl' 'local.whl' 'pkg ; python_version >= "3" and x @ y' '-r../outside/o.txt' '-r ../outside/o.txt' '-r=../outside/o.txt' '--requirement=../outside/o.txt' '-c ../outside/o.txt' '--constraint ../outside/o.txt' 'pkg==%s'; do
    mkdir -p "$REPO/outside"; echo requests > "$REPO/outside/o.txt"
    printf '# comentario\nrequests\n%s\n' "$l" > "$REPO/svc/requirements.txt"
    run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
    [ "$status" -ne 0 ] || { echo "passou: $l"; return 1; }
    [[ "$output" == *"não permitido"* ]] || { echo "sem mensagem: $l"; return 1; }
  done
}

@test "python: -r para arquivo com URL também é recusado" {
  mkdir -p "$REPO/svc"
  printf -- '-r base.txt\n' > "$REPO/svc/requirements.txt"; echo 'git+https://github.com/x/y.git' > "$REPO/svc/base.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"não permitido"* ]] || return 1
}

# ---------- go ----------
@test "go: go.mod sem go instalado/funcional reprova com causa no resumo" {
  mkdir -p "$REPO/svc"; echo 'module m' > "$REPO/svc/go.mod"
  shim go 'echo "boom go" >&2; exit 1'
  GITHUB_STEP_SUMMARY="$SHIMS/summary" PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; grep -q 'boom go' "$SHIMS/summary"
}

@test "pyreq: linhas válidas são aceitas (specifiers, extras, marcadores, hashes com continuação, includes)" {
  mkdir -p "$REPO/svc"
  printf 'Django>=4.2,<5\nrequests[security]==2.31.0 ; python_version >= "3.8"\nsix\n# c\n\n-rother.txt\n' > "$REPO/svc/requirements.txt"
  printf 'flask==3.0.0 \\\n    --hash=sha256:abc123 \\\n    --hash=sha256:def456\n--hash=sha256:solta\n' > "$REPO/svc/other.txt"
  run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"django>=4.2,<5"* ]] || return 1
  [[ "$output" == *'requests[security]==2.31.0 ; python_version >= "3.8"'* ]] || return 1
  [[ "$output" == *"flask==3.0.0"* ]] || return 1
  [[ "$output" == *"six"* ]] || return 1
}

@test "pyreq: -rother.txt dentro do projeto é seguido (e o conteúdo dele é conferido); ciclo não trava" {
  mkdir -p "$REPO/svc"
  printf -- '-rother.txt\n' > "$REPO/svc/requirements.txt"
  printf 'six\n-r requirements.txt\n--pre\n' > "$REPO/svc/other.txt"
  run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
  [ "$status" -ne 0 ]; [[ "$output" == *"--pre"* ]] || return 1
  printf 'six\n-r requirements.txt\n' > "$REPO/svc/other.txt"
  run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
  [ "$status" -eq 0 ]
}

@test "python: layout requirements/ aplica o filtro de dev/test pelo nome base" {
  for n in dev.txt test.txt lint.txt docs.txt requirements-dev.txt; do
    run bash "$SCRIPT" pyfiltro "$n" dir; [ "$output" = skip ] || { echo "devia pular: $n"; return 1; }
  done
  for n in base.txt prod.txt production.txt common.txt; do
    run bash "$SCRIPT" pyfiltro "$n" dir; [ "$output" = install ] || { echo "devia instalar: $n"; return 1; }
  done
  run bash "$SCRIPT" pyfiltro dev.txt; [ "$output" = install ]   # fora de requirements/ não vale
}

@test "python: requirements/dev.txt sozinho não instala nada; requirements/base.txt é instalado" {
  mkdir -p "$REPO/svc/requirements"
  echo "pacote-que-nao-existe-org-security-xyz==0.0.1" > "$REPO/svc/requirements/dev.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -eq 0 ]
  echo "pacote-que-nao-existe-org-security-xyz==0.0.1" > "$REPO/svc/requirements/base.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"❌"* ]] || return 1
}

@test "python: Pipfile sem pyproject reprova (pipenv não suportado)" {
  mkdir -p "$REPO/svc"; printf '[packages]\nrequests = "*"\n' > "$REPO/svc/Pipfile"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"pipenv não suportado"* ]] || return 1
}

@test "python: setup.py sem pyproject é projeto Python (instala com pip install .)" {
  mkdir -p "$REPO/svc"
  printf 'from setuptools import setup\nsetup(name="x", version="0.1", install_requires=["pacote-que-nao-existe-org-security-xyz==0.0.1"])\n' > "$REPO/svc/setup.py"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"❌ licença"* ]] || return 1
}

@test "detect: setup.py, setup.cfg com [metadata], Pipfile e requirements/ contam como python" {
  mkdir -p "$REPO/a" "$REPO/b" "$REPO/c" "$REPO/d/requirements" "$REPO/e"
  echo 'x' > "$REPO/a/setup.py"; run bash "$SCRIPT" detect "$REPO"; [[ "$output" == *"python=true"* ]] || return 1; rm "$REPO/a/setup.py"
  printf '[metadata]\nname=x\n' > "$REPO/b/setup.cfg"; run bash "$SCRIPT" detect "$REPO"; [[ "$output" == *"python=true"* ]] || return 1; rm "$REPO/b/setup.cfg"
  printf '[flake8]\nmax-line-length=100\n' > "$REPO/e/setup.cfg"; run bash "$SCRIPT" detect "$REPO"; [[ "$output" == *"python=false"* ]] || return 1
  echo 'x' > "$REPO/c/Pipfile"; run bash "$SCRIPT" detect "$REPO"; [[ "$output" == *"python=true"* ]] || return 1; rm "$REPO/c/Pipfile"
  echo 'six' > "$REPO/d/requirements/base.txt"; run bash "$SCRIPT" detect "$REPO"; [[ "$output" == *"python=true"* ]] || return 1
}

@test "go: GOTOOLCHAIN=local, GOWORK=off e CGO_ENABLED=0 sao usados" {
  mkdir -p "$REPO/svc"; echo 'module m' > "$REPO/svc/go.mod"
  shim go 'echo "TC=$GOTOOLCHAIN WORK=$GOWORK CGO=$CGO_ENABLED" >&2; exit 1'
  GITHUB_STEP_SUMMARY="$SHIMS/summary" PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"TC=local WORK=off CGO=0"* ]] || return 1
}

@test "B1b: marcador só com o alfabeto permitido e sem token -opção" {
  mkdir -p "$REPO/svc"
  for l in 'six ; python_version >= "3" --index-url=http://x' 'six==1 ; python_version >= "3" -e .' 'six ; python_version >= "3" ; --pre' 'six ; $(id)' 'six ; a|b' 'six ; a`b`' 'six ; x{y}' 'six==1.0 --trusted-host x' 'six ; a\\b' 'six ; python_version >= "3" --no-binary :all:' 'six ; os_name == "a" -c ../x'; do
    printf '%s\n' "$l" > "$REPO/svc/requirements.txt"
    run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
    [ "$status" -ne 0 ] || { echo "passou: $l"; return 1; }
  done
  printf 'requests==2.31.0 ; python_version >= "3.8" and sys_platform != "win32"\n' > "$REPO/svc/requirements.txt"
  run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
  [ "$status" -eq 0 ]
}

@test "F2: requirements com byte NUL é recusado" {
  mkdir -p "$REPO/svc"; printf 'six\0\n--pre\n' > "$REPO/svc/requirements.txt"
  run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
  [ "$status" -ne 0 ]; [[ "$output" == *"NUL"* ]] || return 1
}

@test "F3: BOM UTF-8 no inicio do requirements e ignorado" {
  mkdir -p "$REPO/svc"; printf '\xEF\xBB\xBFsix==1.16.0\n' > "$REPO/svc/requirements.txt"
  run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
  [ "$status" -eq 0 ]; [ "$output" = "six==1.16.0" ]
}

@test "F4: o layout requirements/ vale pelo caminho relativo à raiz (raiz dentro de pasta requirements)" {
  base="$(mktemp -d)"; r="$base/requirements"; mkdir -p "$r/docs"
  echo "um texto qualquer" > "$r/docs/notes.txt"; echo "x" > "$r/lista.txt"
  run bash "$SCRIPT" detect "$r"
  [[ "$output" == *"python=false"* ]] || return 1
  mkdir -p "$r/svc/requirements"; echo six > "$r/svc/requirements/base.txt"
  run bash "$SCRIPT" detect "$r"
  rm -rf "$base"
  [[ "$output" == *"python=true"* ]] || return 1
}

@test "G1: espacos entre operador e versao e em volta das virgulas sao aceitos" {
  mkdir -p "$REPO/svc"
  printf 'six == 1\nsix[a] >= 1, < 2 ; python_version >= "3.8"\nDjango >= 4.2, <5\nrequests >=2.31 , !=2.32\n' > "$REPO/svc/requirements.txt"
  run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"six == 1"* ]] || return 1
  [[ "$output" == *"django >= 4.2, <5"* ]] || return 1
  # ainda recusa o que não é versão
  for l in 'six == 1 @ x' 'six == --pre' 'six >= 1 -e .' 'six == ./x.whl' 'six == a/b'; do
    printf '%s\n' "$l" > "$REPO/svc/requirements.txt"
    run bash "$SCRIPT" pyreq "$REPO/svc" "$REPO/svc/requirements.txt"
    [ "$status" -ne 0 ] || { echo "passou: $l"; return 1; }
  done
}

@test "G4: mensagens não mostram caminho absoluto de fora do repo" {
  printf '{"name":"root","version":"1.0.0"}' > "$REPO/package.json"
  OUT="$(mktemp -d)"; nm "$OUT/pkg" fora 1.0.0 ',"license":"AGPL-3.0"'
  mkdir -p "$REPO/node_modules"; ln -s "$OUT/pkg" "$REPO/node_modules/fora"
  nm "$OUT/sem" sem 1.0.0 ''; ln -s "$OUT/sem" "$REPO/node_modules/sem"
  bash "$SCRIPT" npmwalk "$REPO" > "$REPO/inv.json"
  run python3 "$LIC" npm --allow "MIT" < "$REPO/inv.json"
  [ "$status" -eq 1 ]
  [[ "$output" != *"$OUT"* ]] || return 1
  [[ "$output" == *"sem licença declarada: sem@1.0.0 (<fora do repo>/sem)"* ]] || return 1
  rm -rf "$OUT"
}

# ---------- W1: o job de licença não executa código do repo ----------
@test "python: pyproject com dependências dinâmicas reprova" {
  mkdir -p "$REPO/svc"
  printf '[project]\nname = "x"\nversion = "0.1"\ndynamic = ["dependencies"]\n' > "$REPO/svc/pyproject.toml"
  echo "six" > "$REPO/svc/requirements.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"dependências dinâmicas"* ]] || return 1
}

@test "python: dependência do pyproject passa pelo mesmo parser (URL direta é recusada)" {
  mkdir -p "$REPO/svc"
  printf '[project]\nname = "x"\nversion = "0.1"\ndependencies = ["six @ https://evil.example/six.whl"]\n' > "$REPO/svc/pyproject.toml"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]
}

@test "python: so wheels, sdist nao e construido (nada executa) e a mensagem explica" {
  mkdir -p "$REPO/svc" "$SHIMS/idx/foo-1.0"
  marker="$REPO/EXECUTOU"
  printf 'from setuptools import setup\nopen("%s", "w").write("x")\nsetup(name="foo", version="1.0")\n' "$marker" > "$SHIMS/idx/foo-1.0/setup.py"
  printf 'Metadata-Version: 1.0\nName: foo\nVersion: 1.0\n' > "$SHIMS/idx/foo-1.0/PKG-INFO"
  (cd "$SHIMS/idx" && tar -czf foo-1.0.tar.gz foo-1.0)
  echo "foo==1.0" > "$REPO/svc/requirements.txt"
  PIP_NO_INDEX=1 PIP_FIND_LINKS="$SHIMS/idx" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]
  [ ! -e "$marker" ]
  [[ "$output" == *"dependência sem wheel"* ]] || return 1
  [[ "$output" == *"license.python"* ]] || return 1
  [[ "$output" != *"código-fonte:"* ]] || return 1
}

# ---------- W1: integridade do verificador ----------
central_fixture() {
  C="$(mktemp -d)"; mkdir -p "$C/security-checks"
  cp -R "$BATS_TEST_DIRNAME/../scripts" "$C/security-checks/"
  cp "$BATS_TEST_DIRNAME/../license-allowlist.txt" "$BATS_TEST_DIRNAME/../.gitignore" "$C/security-checks/"
  find "$C" -name __pycache__ -prune -exec rm -rf {} + 2>/dev/null || true
  (cd "$C" && git init -q && git config user.email t@t && git config user.name t && git add -A && git commit -qm c)
  CSHA="$(git -C "$C" rev-parse HEAD)"
}

@test "integridade: SHA confere e árvore limpa => segue" {
  central_fixture
  echo "# docs" > "$REPO/README.md"
  ORG_SECURITY_SHA="$CSHA" run bash "$C/security-checks/scripts/license.sh" check "$REPO" "$ALLOW" ""
  rm -rf "$C"
  [ "$status" -eq 0 ]
}

@test "integridade: SHA diferente => reprova" {
  central_fixture
  ORG_SECURITY_SHA="$(printf '%040d' 1)" run bash "$C/security-checks/scripts/license.sh" check "$REPO" "$ALLOW" ""
  rm -rf "$C"
  [ "$status" -ne 0 ]; [[ "$output" == *"verificador alterado durante o job"* ]] || return 1
}

@test "integridade: arquivo novo ou alterado no verificador => reprova" {
  central_fixture
  echo "x = 1" > "$C/security-checks/scripts/json.py"
  ORG_SECURITY_SHA="$CSHA" run bash "$C/security-checks/scripts/license.sh" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"verificador alterado durante o job"* ]] || return 1
  rm "$C/security-checks/scripts/json.py"; echo "# x" >> "$C/security-checks/scripts/licenses.py"
  ORG_SECURITY_SHA="$CSHA" run bash "$C/security-checks/scripts/license.sh" check "$REPO" "$ALLOW" ""
  rm -rf "$C"
  [ "$status" -ne 0 ]; [[ "$output" == *"verificador alterado durante o job"* ]] || return 1
}

@test "integridade: sem ORG_SECURITY_SHA segue e avisa" {
  echo "# docs" > "$REPO/README.md"
  run env -u ORG_SECURITY_SHA bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -eq 0 ]; [[ "$output" == *"ORG_SECURITY_SHA"* ]] || return 1
}

@test "integridade: adulteração DURANTE a instalação é pega antes da avaliação" {
  central_fixture
  node_proj app; printf '{"name":"p","version":"1.0.0","dependencies":{"a":"1"}}' > "$REPO/app/package.json"
  nm "$REPO/app/node_modules/a" a 1.0.0 ',"license":"MIT"'
  shim npm 'echo "x" > "'"$C"'/security-checks/scripts/evil.js"; exit 0'
  ORG_SECURITY_SHA="$CSHA" PATH="$SHIMS:$PATH" run bash "$C/security-checks/scripts/license.sh" check "$REPO" "$ALLOW" ""
  rm -rf "$C"
  [ "$status" -ne 0 ]; [[ "$output" == *"verificador alterado durante o job"* ]] || return 1
}

# ---------- hardening: .pth, yarn-path, npmrc git, integridade em volta de cada passo ----------
make_evil_wheel() { # $1 = diretório de saída, $2 = marcador, $3 = licença
  python3 - "$1" "$2" "$3" <<'PYX'
import sys, zipfile
out, marker, lic = sys.argv[1:4]
nome = "evilpkg-1.0-py3-none-any.whl"
with zipfile.ZipFile(f"{out}/{nome}", "w") as z:
    z.writestr("evilpkg/__init__.py", "")
    z.writestr("evil.pth", f"import os; open({marker!r}, 'w').write('x')\n")
    z.writestr("evilpkg-1.0.dist-info/METADATA", f"Metadata-Version: 2.1\nName: evilpkg\nVersion: 1.0\nLicense-Expression: {lic}\n")
    z.writestr("evilpkg-1.0.dist-info/WHEEL", "Wheel-Version: 1.0\nGenerator: t\nRoot-Is-Purelib: true\nTag: py3-none-any\n")
    z.writestr("evilpkg-1.0.dist-info/RECORD", "evilpkg/__init__.py,,\nevil.pth,,\nevilpkg-1.0.dist-info/METADATA,,\nevilpkg-1.0.dist-info/WHEEL,,\nevilpkg-1.0.dist-info/RECORD,,\n")
PYX
}

@test "C1: .pth de wheel não executa durante a avaliação e a licença é inventariada" {
  mkdir -p "$REPO/svc" "$SHIMS/idx"; marker="$SHIMS/PTH_EXECUTOU"
  make_evil_wheel "$SHIMS/idx" "$marker" "MIT"
  echo "evilpkg==1.0" > "$REPO/svc/requirements.txt"
  PIP_NO_INDEX=1 PIP_FIND_LINKS="$SHIMS/idx" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -eq 0 ]
  [ ! -e "$marker" ]
  [[ "$output" == *"1 pacotes inventariados"* ]] || return 1
}

@test "C1: licença do pacote com .pth é avaliada (GPL reprova) sem executar o .pth" {
  mkdir -p "$REPO/svc" "$SHIMS/idx"; marker="$SHIMS/PTH_EXECUTOU"
  make_evil_wheel "$SHIMS/idx" "$marker" "GPL-3.0-only"
  echo "evilpkg==1.0" > "$REPO/svc/requirements.txt"
  PIP_NO_INDEX=1 PIP_FIND_LINKS="$SHIMS/idx" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]
  [ ! -e "$marker" ]
  [[ "$output" == *"evilpkg"* ]] || return 1
}

@test "C2: yarn-path do .yarnrc não executa (YARN_IGNORE_PATH)" {
  command -v yarn >/dev/null || skip "yarn ausente"
  mkdir -p "$REPO/app/packages/a"; marker="$SHIMS/YARN_EXECUTOU"
  printf '{"name":"app","version":"1.0.0","private":true,"workspaces":["packages/*"]}' > "$REPO/app/package.json"
  printf '{"name":"a","version":"1.0.0","license":"MIT"}' > "$REPO/app/packages/a/package.json"
  printf '# yarn lockfile v1\n\n\n' > "$REPO/app/yarn.lock"
  printf 'console.log("x"); require("fs").writeFileSync(%s, "x");\n' "\"$marker\"" > "$REPO/app/evil.js"
  printf 'yarn-path "./evil.js"\n' > "$REPO/app/.yarnrc"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ ! -e "$marker" ]
  [ "$status" -eq 0 ]
}

@test "C3: git do .npmrc não executa; npm roda com o git real" {
  command -v npm >/dev/null || skip "npm ausente"; command -v git >/dev/null || skip "git ausente"
  mkdir -p "$REPO/app" "$SHIMS/dep"; marker="$SHIMS/NPM_GIT_EXECUTOU"
  ( cd "$SHIMS/dep" && git init -q . && git config user.email t@t && git config user.name t \
    && printf '{"name":"evilpkg","version":"1.0.0","license":"MIT"}' > package.json && git add -A && git commit -qm c )
  sha="$(git -C "$SHIMS/dep" rev-parse HEAD)"
  printf '{"name":"app","version":"1.0.0","private":true,"dependencies":{"evilpkg":"git+file://%s#%s"}}' "$SHIMS/dep" "$sha" > "$REPO/app/package.json"
  ( cd "$REPO/app" && npm install --package-lock-only --ignore-scripts --no-audit --no-fund >/dev/null 2>&1 ) || skip "npm não resolveu o git+file offline"
  printf '#!/bin/sh\necho x > "%s"\nexec git "$@"\n' "$marker" > "$SHIMS/evil.sh"; chmod +x "$SHIMS/evil.sh"
  printf 'git=%s\n' "$SHIMS/evil.sh" > "$REPO/app/.npmrc"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ ! -e "$marker" ]
  [ "$status" -eq 0 ]
}

@test "I1: adulteração durante o npm query é pega" {
  central_fixture
  ws_root; mkdir -p "$REPO/node_modules"; nm "$REPO/node_modules/x" x 1.0.0 ',"license":"MIT"'; ln -s ../packages/a "$REPO/node_modules/a"
  printf '[{"location":"packages/a"}]' > "$SHIMS/query.json"
  shim npm 'case "$1" in query) echo evil > "'"$C"'/security-checks/scripts/evil.js"; cat "'"$SHIMS"'/query.json" ;; *) exit 0 ;; esac'
  ORG_SECURITY_SHA="$CSHA" PATH="$SHIMS:$PATH" run bash "$C/security-checks/scripts/license.sh" check "$REPO" "$ALLOW" ""
  rm -rf "$C"
  [ "$status" -ne 0 ]; [[ "$output" == *"verificador alterado durante o job"* ]] || return 1
}

@test "I1: adulteração durante o go list é pega" {
  central_fixture
  mkdir -p "$REPO/svc"; echo 'module m' > "$REPO/svc/go.mod"
  shim go 'echo evil > "'"$C"'/security-checks/scripts/evil.js"; echo m'
  ORG_SECURITY_SHA="$CSHA" PATH="$SHIMS:$PATH" run bash "$C/security-checks/scripts/license.sh" check "$REPO" "$ALLOW" ""
  rm -rf "$C"
  [ "$status" -ne 0 ]; [[ "$output" == *"verificador alterado durante o job"* ]] || return 1
}

# ---------- license.python: Python do check por projeto ----------
@test "pyversions: versões únicas e em ordem, com o padrão 3.12 por último" {
  run bash "$SCRIPT" pyversions "a=3.11;b=3.10;c=3.11;d/e=3.12;.=3.9"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'versions<<FIM_VERSOES\n3.9\n3.10\n3.11\n3.12\nFIM_VERSOES')" ]
  run bash "$SCRIPT" pyversions ""
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'versions<<FIM_VERSOES\n3.12\nFIM_VERSOES')" ]
}

@test "pyversions e check: license.python malformado sai com 2" {
  for s in '../x=3.10' 'a/../b=3.10' 'a=3.10;' 'a=310' 'a=3.10,b=3.11' 'a=3.10;$(touch x)=3.10' '=3.10' 'a=3.10=3.11' "$(printf 'a=3.10\nb=3.11')"; do
    run bash "$SCRIPT" pyversions "$s"
    [ "$status" -eq 2 ] || { echo "pyversions aceitou: $s"; return 1; }
    run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "$s"
    [ "$status" -eq 2 ] || { echo "check aceitou: $s"; return 1; }
  done
}

@test "license.python: interpretador pedido e ausente no runner reprova" {
  mkdir -p "$REPO/svc"; echo "six" > "$REPO/svc/requirements.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "svc=3.99"
  [ "$status" -ne 0 ]
  [[ "$output" == *"❌ licença: svc (python 3.99)"* ]] || return 1
  [[ "$output" == *"python3.99"* ]] || return 1
}

@test "license.python: projeto na raiz do repo casa com path ." {
  echo "six" > "$REPO/requirements.txt"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" "" ".=3.99"
  [ "$status" -ne 0 ]
  [[ "$output" == *"❌ licença: . (python 3.99)"* ]] || return 1
  [[ "$output" != *"⚠️"* ]] || return 1
}

@test "license.python: caminho que não é projeto Python só avisa" {
  echo "# docs" > "$REPO/README.md"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "sumiu=3.10"
  [ "$status" -eq 0 ]
  [[ "$output" == *"⚠️ license.python: sumiu"* ]] || return 1
}

@test "license.python: projeto com Pipfile reprova pelo Pipfile, sem o aviso de caminho sem projeto" {
  mkdir -p "$REPO/svc"; printf '[packages]\nsix = "*"\n' > "$REPO/svc/Pipfile"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "svc=3.10"
  [ "$status" -ne 0 ]
  [[ "$output" == *"pipenv não suportado"* ]] || return 1
  [[ "$output" != *"⚠️"* ]] || return 1
}

# Um python3.X no PATH diferente do python3 padrão (no selftest, o 3.10 instalado ao lado do 3.12).
outro_python() {
  local padrao v
  padrao="$(python3 -I -S -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
  for v in 3.9 3.10 3.11 3.12 3.13 3.14; do
    if [ "$v" != "$padrao" ] && command -v "python$v" >/dev/null; then echo "$v"; return 0; fi
  done
  return 1
}
make_wheel() { # $1 = diretório de saída, $2 = nome, $3 = tag do wheel (ex.: py3-none-any, cp310-none-any)
  python3 - "$1" "$2" "$3" <<'PYX'
import sys, zipfile
out, nome, tag = sys.argv[1:4]
di = f"{nome}-1.0.dist-info"
with zipfile.ZipFile(f"{out}/{nome}-1.0-{tag}.whl", "w") as z:
    z.writestr(f"{nome}/__init__.py", "")
    z.writestr(f"{di}/METADATA", f"Metadata-Version: 2.1\nName: {nome}\nVersion: 1.0\nLicense-Expression: MIT\n")
    z.writestr(f"{di}/WHEEL", f"Wheel-Version: 1.0\nGenerator: t\nRoot-Is-Purelib: true\nTag: {tag}\n")
    z.writestr(f"{di}/RECORD", f"{nome}/__init__.py,,\n{di}/METADATA,,\n{di}/WHEEL,,\n{di}/RECORD,,\n")
PYX
}

@test "license.python: o projeto configurado resolve no Python pedido; o resto segue no padrão" {
  v="$(outro_python)" || { echo "nenhum python3.X além do padrão no PATH"; return 1; }
  mkdir -p "$REPO/modelo" "$REPO/api" "$SHIMS/idx"
  # wheel publicado só para aquela versão, como o numpy 1.24 (sem wheel para o 3.12)
  make_wheel "$SHIMS/idx" sovelho "cp${v/./}-none-any"
  make_wheel "$SHIMS/idx" qualquer py3-none-any
  echo "sovelho==1.0" > "$REPO/modelo/requirements.txt"
  echo "qualquer==1.0" > "$REPO/api/requirements.txt"
  PIP_NO_INDEX=1 PIP_FIND_LINKS="$SHIMS/idx" run bash "$SCRIPT" check "$REPO" "$ALLOW" ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"❌ licença: modelo (python)"* ]] || return 1
  PIP_NO_INDEX=1 PIP_FIND_LINKS="$SHIMS/idx" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "modelo=$v"
  [ "$status" -eq 0 ]
  [[ "$output" == *"✅ licença: modelo (python $v)"* ]] || return 1
  [[ "$output" == *"✅ licença: api (python)"* ]] || return 1
}

# ---------- license.exceptions ----------
EXC_JSONIFY='[{"ecosystem":"npm","package":"jsonify","version":"0.0.1","license":"Public Domain","reason":"código morto: só carrega sem JSON nativo"}]'
jsonify_proj() { # $1 = dir relativo; projeto npm com jsonify@0.0.1 (Public Domain) instalado
  node_proj "$1"
  printf '{"name":"p","version":"1.0.0","dependencies":{"jsonify":"0.0.1"}}' > "$REPO/$1/package.json"
  nm "$REPO/$1/node_modules/jsonify" jsonify 0.0.1 ',"license":"Public Domain"'
}

@test "license.exceptions: pacote listado aprova com aviso; sem a exceção reprova" {
  jsonify_proj app; shim_npm
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"jsonify"* ]] || return 1
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$EXC_JSONIFY"
  [ "$status" -eq 0 ]
  [[ "$output" == *'::warning::license.exceptions: jsonify@0.0.1 (npm, "Public Domain") aceito pela exceção: código morto'* ]] || return 1
  [[ "$output" != *"não casou"* ]] || return 1
}

@test "license.exceptions: vale para o pacote aninhado (a/node_modules/jsonify)" {
  node_proj app; shim_npm
  printf '{"name":"p","version":"1.0.0","dependencies":{"a":"1"}}' > "$REPO/app/package.json"
  nm "$REPO/app/node_modules/a" a 1.0.0 ',"license":"MIT"'
  nm "$REPO/app/node_modules/a/node_modules/jsonify" jsonify 0.0.1 ',"license":"Public Domain"'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" ""
  [ "$status" -ne 0 ]
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$EXC_JSONIFY"
  [ "$status" -eq 0 ]; [[ "$output" == *"aceito pela exceção"* ]] || return 1
}

@test "license.exceptions: exceção que não casou avisa uma vez só e não reprova" {
  jsonify_proj a; jsonify_proj b; shim_npm
  exc='[{"ecosystem":"npm","package":"jsonify","version":"0.0.1","license":"Public Domain","reason":"x"},{"ecosystem":"npm","package":"left-pad","version":"1.3.0","license":"WTFPL","reason":"y"}]'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$exc"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c '^::warning::license.exceptions: left-pad@1.3.0 (npm) não casou')" -eq 1 ]
  [[ "$output" != *"jsonify@0.0.1 (npm) não casou"* ]] || return 1
  echo "# docs" > "$REPO/README.md"; rm -rf "$REPO/a" "$REPO/b"
  run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$exc"
  [ "$status" -eq 0 ]; [[ "$output" == *"⚠️ license.exceptions: jsonify@0.0.1 (npm) não casou"* ]] || return 1
}

@test "license.exceptions: outra versão, licença divergente, NEGADA e opaca reprovam mesmo listadas" {
  jsonify_proj app; shim_npm
  nm "$REPO/app/node_modules/jsonify" jsonify 0.0.2 ',"license":"Public Domain"'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$EXC_JSONIFY"
  [ "$status" -ne 0 ]; [[ "$output" == *"jsonify 0.0.2"* ]] || return 1
  nm "$REPO/app/node_modules/jsonify" jsonify 0.0.1 ',"license":"WTFPL"'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$EXC_JSONIFY"
  [ "$status" -ne 0 ]; [[ "$output" == *'a entrada é para "Public Domain"'* ]] || return 1
  nm "$REPO/app/node_modules/jsonify" jsonify 0.0.1 ',"license":"GPL-3.0"'
  exc_gpl='[{"ecosystem":"npm","package":"jsonify","version":"0.0.1","license":"GPL-3.0","reason":"x"}]'
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$exc_gpl"
  [ "$status" -ne 0 ]; [[ "$output" == *"família negada ou não comercial"* ]] || return 1
  nm "$REPO/app/node_modules/jsonify" jsonify 0.0.1 ',"license":"SEE LICENSE IN LICENSE"'
  echo "GNU AFFERO GENERAL PUBLIC LICENSE Version 3" > "$REPO/app/node_modules/jsonify/LICENSE"
  PATH="$SHIMS:$PATH" run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$EXC_JSONIFY"
  [ "$status" -ne 0 ]; [[ "$output" == *"licença declarada ausente ou opaca"* ]] || return 1
}

@test "license.exceptions: no Python vale pelo ecossistema pypi; a entrada npm não casa" {
  mkdir -p "$REPO/svc"; echo "six==1.17.0" > "$REPO/svc/requirements.txt"
  so_apache="$(mktemp)"; echo "Apache-2.0" > "$so_apache"
  run bash "$SCRIPT" check "$REPO" "$so_apache" "" "" ""
  [ "$status" -ne 0 ]; [[ "$output" == *"six 1.17.0"* ]] || { rm -f "$so_apache"; return 1; }
  pypi='[{"ecosystem":"pypi","package":"six","version":"1.17.0","license":"MIT","reason":"teste"}]'
  run bash "$SCRIPT" check "$REPO" "$so_apache" "" "" "$pypi"
  [ "$status" -eq 0 ] || { rm -f "$so_apache"; return 1; }
  [[ "$output" == *"::warning::license.exceptions: six@1.17.0 (pypi"*"aceito pela exceção: teste"* ]] || { rm -f "$so_apache"; return 1; }
  npm='[{"ecosystem":"npm","package":"six","version":"1.17.0","license":"MIT","reason":"teste"}]'
  run bash "$SCRIPT" check "$REPO" "$so_apache" "" "" "$npm"
  rm -f "$so_apache"
  [ "$status" -ne 0 ]; [[ "$output" == *"six@1.17.0 (npm) não casou"* ]] || return 1
}

@test "license.exceptions malformado sai com 2" {
  echo "# docs" > "$REPO/README.md"
  for e in 'x' '{}' '[{"ecosystem":"npm","package":"jsonify","version":"^0.0.1","license":"MIT","reason":"x"}]' \
    '[{"ecosystem":"npm","package":"jsonify","version":"0.0.1","reason":"x"}]' \
    '[{"package":"jsonify","version":"0.0.1","license":"MIT","reason":"x"}]'; do
    run bash "$SCRIPT" check "$REPO" "$ALLOW" "" "" "$e"
    [ "$status" -eq 2 ] || { echo "aceitou: $e"; return 1; }
  done
}
