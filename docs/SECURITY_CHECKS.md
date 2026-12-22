# Checks de segurança obrigatórios (org-security)

Este documento descreve o workflow central de segurança da organização: o que ele verifica, quais arquivos do repo ele lê, como pedir uma exceção e quais riscos continuam. Ele é público; os exemplos usam nomes genéricos.

## 1. O que é e onde vale

Um único workflow, `security-checks-required.yml` (neste repo, `.github`), é injetado por uma regra de organização (ruleset do tipo `workflows`) em **todo PR para a branch padrão e para `production`** dos repositórios cobertos. O repo não precisa ter nenhum arquivo de workflow de segurança: a regra traz o workflow.

Os scripts ficam em `security-checks/` e são testados em PRs deste repo (`security-checks-selftest.yml`). Mudanças no workflow, nos scripts e neste documento passam pelo CODEOWNERS (time `devops`).

O workflow roda nos eventos `pull_request` e `merge_group`, e tem um job de preparação (`org-security / prepare`) e cinco checks:

| Job | Ferramenta | Versão | Bloqueia quando |
|---|---|---|---|
| `org-security / gitleaks` | Gitleaks, binário com checksum conferido | 8.30.1 | acha segredo no histórico do PR (saída com `--redact`) |
| `org-security / semgrep` | Semgrep, imagem fixada por digest, `semgrep ci --config=auto` | 1.162.0 | acha problema novo em relação à branch de destino, sem suprimir erros |
| `org-security / actions-pin` | `actions_pin.py` deste repo | n/a | **por enquanto só avisa**: Action incluída ou alterada no PR sem SHA ou sem a versão certa no comentário (seção 10) |
| `org-security / trivy` | Trivy (action fixada por SHA), scan do sistema de arquivos | v0.36.0 da action | acha vulnerabilidade `CRITICAL` ou `HIGH` com correção disponível, ou segredo (scanners padrão do scan de sistema de arquivos) |
| `org-security / license` | `license.sh` e scripts deste repo | n/a | acha dependência de produção com licença fora da lista permitida (seção 7) |

Todas as `uses:` do workflow são fixadas por SHA de commit. Valores dinâmicos entram nos scripts só por variáveis de ambiente.

**"Problema novo" no Semgrep é medido a partir do ponto onde o PR saiu da branch de destino** (o merge-base, calculado por `baseline.sh`), não da ponta dela. O `semgrep ci` usa a baseline que recebe direto como merge-base: com a ponta da base, um PR atrasado era cobrado pelo que a base mudou depois que ele saiu. Exemplo: a base apaga um workflow com `uses:` por tag, o PR ainda tem a versão antiga, e o Semgrep acusava as tags como se o PR as tivesse adicionado. Se o merge-base não pode ser calculado, o job reprova em vez de escanear sem baseline.

Re-rodar o check de um PR reusa o commit e a base do evento original: não atualiza a base. Para escanear de novo contra a base atual, é preciso um evento novo (push no PR, rebase, ou fechar e reabrir o PR).

`.org-security` é um **nome reservado na raiz do repo**: o workflow usa esse diretório para os próprios scripts e o exclui dos scans. Um PR que rastreia qualquer coisa com esse nome (diretório, arquivo, link ou submódulo) reprova o job `org-security / prepare`; renomeie o caminho.

## 2. PR só de documentação

Se o PR mexe **só em documentação**, Semgrep, Trivy e licença são pulados (com uma linha no resumo do job). **O Gitleaks e o `actions-pin` rodam sempre.**

Um arquivo conta como documentação se a extensão (sem diferenciar maiúsculas) é uma destas: `md`, `txt`, `rst`, `adoc`, `png`, `jpg`, `jpeg`, `gif`, `svg`, `webp`, `pdf`, `drawio`, `puml` **e**:

- ele está em `docs/`, ou em um diretório declarado em `docs_paths` (seção 4); ou
- ele termina em `.md`, em qualquer lugar do repo.

**Nunca** contam como documentação, onde quer que estejam:

- arquivos cujo nome contém `requirements` ou `constraints` e termina em `.txt` (são manifestos);
- `.mdx` (pode conter código executável);
- links simbólicos;
- submódulos (gitlinks);
- qualquer arquivo com extensão fora da lista (por exemplo `docs/app.js`, `docs/package.json`, `docs/Dockerfile`).

Também vale como "não é só documentação" um PR sem nenhum arquivo alterado, ou quando o diff não pode ser calculado: na dúvida, escaneia.

## 3. Arquivos lidos da branch de destino, não do PR

Um PR não pode afrouxar os próprios checks. Por isso estes arquivos são lidos **da branch de destino (a base do PR)**; o que está no PR é descartado antes de cada ferramenta rodar (as ferramentas ignoram o do PR e usam o da base; se a base não tem o arquivo, ele é removido; o `.github/security-checks.yml` é lido da base para um diretório temporário, não do PR):

- `.github/security-checks.yml`
- `.gitleaks.toml`
- `.gitleaksignore`
- `.semgrepignore`
- `.semgrep.yml`
- `.trivyignore`
- `.trivyignore.yaml`
- `trivy.yaml`
- `trivy-secret.yaml`

Consequência prática, o padrão **"exceção primeiro"**: para liberar algo, o **primeiro PR** só adiciona ou muda a exceção e é revisado pelo time `devops`; depois do merge, a exceção passa a valer, e o **segundo PR** traz a mudança que dependia dela. Mudar esses arquivos e o código no mesmo PR não funciona: o PR é avaliado com as regras da base.

## 4. O arquivo `.github/security-checks.yml`

Opcional. Sem ele, valem os padrões da organização. Exemplo completo:

```yaml
version: 1
docs_paths:
  - handbook/**
  - notes/**
license:
  extra_allowed:
    - MPL-2.0
    - CC-BY-4.0
  exceptions:
    - ecosystem: npm
      package: jsonify
      version: "0.0.1"
      license: "Public Domain"
      reason: "Public Domain, via sanity > json-stable-stringify; código morto: só carrega se JSON não existir"
  python:
    - path: services/modelo
      version: "3.10"
semgrep:
  extra_configs:
    - p/python
skip:
  - check: trivy
    reason: "Repositório só de documentação, sem dependências nem imagens"
```

Regras de validação (arquivo inválido reprova os checks, com a causa na anotação do job `prepare`):

- o arquivo não pode ser vazio, nem link simbólico, nem YAML inválido, e a raiz precisa ser um mapa;
- `version` precisa ser o **inteiro** `1` (não a string `"1"`);
- chaves desconhecidas (no topo, em `license`, em `semgrep` e em cada item de `skip`, de `license.exceptions` e de `license.python`) são recusadas;
- nenhuma string ou chave pode conter caracteres de controle (quebras de linha, por exemplo);
- `docs_paths`: lista de textos, cada um no formato `diretorio/**`, com um ou mais segmentos literais (`A-Z a-z 0-9 . _ -`) seguidos de `**`; sem `/` inicial e sem segmento `.` ou `..`. Padrões amplos como `**`, `*`, `**/*`, `*.js` ou `handbook/*` são recusados (o `.md` em qualquer lugar já é regra embutida);
- `license.extra_allowed`: lista de identificadores SPDX (`A-Z a-z 0-9 . + -`, ou `LicenseRef-...`); sem `*`, vírgula, ponto e vírgula, espaço ou texto vazio;
- `license.exceptions`: lista de itens com `ecosystem`, `package`, `version`, `license` e `reason`, os cinco obrigatórios e em texto. `ecosystem` é `npm` ou `pypi`. `package` é o nome exato do pacote, como aparece no log do check: começa com letra ou dígito e tem só `A-Z a-z 0-9 . _ -`, até 214 caracteres; só no `npm` pode ter escopo (`@escopo/nome`, escopo em minúsculas). `version` é a versão **exata**, **entre aspas** (sem aspas, o YAML lê `1.0` como número): começa com dígito e tem só `A-Z a-z 0-9 . + -`, sem segmento `x`/`X`. Range e curinga (`^1.0.0`, `~1.0`, `>=1`, `1.x`, `*`, `latest`, `1 || 2`) são recusados. `license` é a licença declarada pelo pacote, como aparece no log, até 200 caracteres; vazia, `UNKNOWN`, `n/a`, `none` ou `SEE LICENSE IN ...` são recusadas. `reason` não pode ser vazio nem só espaço. Cada trio `ecosystem`+`package`+`version` aparece uma vez só. Seção 7;
- `license.python`: lista de itens com `path` e `version`, os dois obrigatórios. `path` é o diretório do projeto Python como aparece no resumo do job, relativo à raiz do repo (ou `.` para a própria raiz), com segmentos literais (`A-Z a-z 0-9 . _ -`), sem `/` inicial ou final, sem `*` e sem segmento `.` ou `..`; cada `path` aparece uma vez só. `version` vai **entre aspas** e vai de `"3.9"` a `"3.14"` (sem aspas, o YAML lê `3.10` como o número `3.1`). Seção 7;
- `semgrep.extra_configs`: só regras do registro, no formato `p/...` ou `r/...`, com até 100 caracteres, sem `..` e sem barra no final (nada de opções ou caminhos locais);
- `skip`: lista de itens com `check` (`semgrep`, `trivy` ou `license`) e `reason` com **pelo menos 10 caracteres que não sejam espaço**. **`gitleaks` e `actions-pin` não podem ser desligados.** Entradas repetidas são unificadas.

Um `skip` desliga o check inteiro naquele repo; prefira `license.exceptions` (um pacote numa versão), `license.extra_allowed` (uma licença específica) ou `docs_paths` quando bastar.

## 5. Supressões inline

Supressões no próprio código continuam permitidas: `gitleaks:allow`, `nosemgrep` e `trivy:ignore` (sem diferenciar maiúsculas). Para ficarem **visíveis na revisão**, os jobs `gitleaks` e `semgrep` listam as linhas **adicionadas pelo PR** que contêm essas marcas, com uma seção "supressões adicionadas neste PR" no resumo do job e uma anotação de aviso por linha. Isso **nunca reprova** o job: o controle real é a revisão humana de quem aprova o PR.

## 6. Como pedir uma exceção

1. Abra um PR no repo afetado que altere **só** o arquivo de exceção (`.github/security-checks.yml`, `.gitleaksignore`, `.trivyignore`...), com o motivo escrito.
2. O time `devops` revisa (o arquivo é protegido por CODEOWNERS).
3. Depois do merge, a exceção vale. Abra então o PR com a mudança que dependia dela.

Para uma exceção válida para toda a organização (por exemplo, uma licença permissiva que deveria estar na lista padrão), o pedido é um PR neste repo mudando `security-checks/license-allowlist.txt`.

## 7. Verificação de licenças

Lista permitida por padrão (SPDX), em `security-checks/license-allowlist.txt`: `MIT`, `Apache-2.0`, `BSD-2-Clause`, `BSD-3-Clause`, `ISC`, `0BSD`, `CC0-1.0`, `Unlicense`, `BlueOak-1.0.0`, `Python-2.0`, `MIT-0`, `MIT-CMU`, `Zlib`, `PSF-2.0`, `X11`, `CC-BY-3.0`, `CC-BY-4.0`, `MPL-2.0`, as variantes de `LGPL-2.0`, `LGPL-2.1` e `LGPL-3.0`, `FSL-1.1-MIT` e `FSL-1.1-ALv2`. Licenças adicionais por repo entram em `license.extra_allowed`; um pacote só, numa versão exata, entra em `license.exceptions`.

**Por que essa lista.** A organização opera em modelo SaaS: o software roda nos próprios servidores e não é entregue a terceiros. As obrigações de copyleft fraco (MPL, LGPL) e de atribuição (CC-BY) nascem na distribuição, então não pesam nesse uso. Continuam bloqueadas as licenças com cláusula de uso em rede ou restrição de uso (`AGPL`, `SSPL`, `OSL`, `EUPL`, `CPAL`, `BUSL`, as não comerciais) e a `GPL`. A GPL fica bloqueada porque o código que vai para o navegador e os SDKs entregues a terceiros são distribuição.

Em licenças compostas vale a semântica SPDX: no `OR` basta uma opção permitida, porque quem usa escolhe a licença (`MIT OR GPL-3.0` é usado como MIT). No `AND`, todas precisam estar permitidas. `;` e `/` fora de uma expressão contam como `AND`. Uma expressão malformada volta à regra conservadora, em que todo termo precisa estar permitido.

Pacote npm sem licença no `package.json` nem arquivo `LICENSE`, mas com a licença registrada no registry, pode entrar na lista central `security-checks/license-known.txt` (`nome@versão SPDX`), por PR revisado pelo time `devops`. A lista não sobrepõe licença declarada pelo próprio pacote. Cada subprojeto do repo é verificado (monorepos têm vários); `node_modules`, `.git`, ambientes virtuais e caches de Terraform são ignorados, mas `build/` e `dist/` **não**.

O job **não executa código do repo**: não roda `npm`/`yarn` com scripts, não faz `pip install .`, não compila nada a partir de código-fonte de pacote. Antes de cada avaliação, confere que o diretório central do verificador está no SHA esperado e sem alterações.

### Exceção por pacote e versão (`license.exceptions`)

**Por que existe.** Às vezes um único pacote traz uma licença que não deveria valer para a organização inteira. O caso que motivou: o `bull-web-platform` recebe `jsonify@0.0.1`, com a licença `Public Domain` (que não é um id SPDX), pelo caminho `sanity@6 > json-stable-stringify@1.3.0`. O pacote é código morto em runtime moderno: o `json-stable-stringify` só o carrega se `JSON` não existir. Pôr `Public Domain` na allowlist padrão liberaria a licença para todo pacote de todo repo; o `license.extra_allowed` também libera a licença inteira, só que no repo, e nem aceita o texto com espaço. A exceção libera **aquele pacote, naquela versão**, com o motivo escrito e revisado pelo `devops`.

**Como funciona.**

- A entrada casa com o pacote do **mesmo ecossistema** (`npm` para npm/yarn, `pypi` para Python), com nome **e** versão iguais. Go e Flutter não usam a lista. Outra versão do mesmo pacote é avaliada normalmente: quando o pacote sobe de versão, a exceção precisa ser revista. No npm, o pacote também precisa estar instalado no próprio caminho (`node_modules/<nome>`, em qualquer profundidade), como na exceção dos internos `@bull-*`.
- A licença declarada pelo pacote precisa ser a do campo `license`, comparada pela mesma normalização do check (`MIT License` e `MIT` são iguais; maiúsculas não importam; `AND`/`OR` e parênteses contam). Assim quem revisa o PR da exceção vê por escrito qual licença está liberando, e a exceção para de valer se o pacote mudar de licença.
- A exceção **nunca** vale para:
  - licença opaca: vazia, `UNKNOWN` ou `SEE LICENSE IN ...` (no npm, quando o campo `license` existe o arquivo não é lido, então a licença real ficaria escondida);
  - as famílias negadas, por id, sem versão ou por extenso: `GPL`, `AGPL`, `SSPL`, `BUSL`, `OSL`, `EUPL`, `CPAL` (`GNU General Public License`, `GNU Public License`, `Server Side Public License`, `Business Source License`, `Open Software License`, `European Union Public License`, `Common Public Attribution License`). A LGPL não entra (é copyleft fraco), e `BSL-1.0` é a Boost, não a BUSL;
  - as não comerciais: `CC-BY-NC-*`, `PolyForm-Noncommercial-*`, `Elastic-2.0`/Elastic License e `Commons Clause`.

  Nesses casos o pacote é avaliado como se não houvesse exceção, e a reprovação diz por que ela não valeu.
- Cada exceção aplicada sai no log como `::warning::`, com `pacote@versão`, o ecossistema, a licença e o motivo, para ficar visível em todo run.
- Uma exceção que não casou com nenhum pacote do repo sai como aviso (uma vez por run, no log e no resumo) e não reprova: o arquivo vem da base, então o PR que remove ou atualiza o pacote não consegue tirar a entrada no mesmo PR. Remova a entrada depois.
- Como todo o `.github/security-checks.yml`, a lista vem da **base** do PR (seção 3): primeiro o PR da exceção, depois o PR que dependia dela. O job `prepare` emite a lista como JSON numa linha só, e o `license.sh` a repassa ao `licenses.py`, que valida o formato de novo.

### npm e yarn (v1)

- Precisa de `package-lock.json` ou `yarn.lock`. Um `package.json` que declara dependências **sem lockfile reprova** ("sem lockfile: dependências não verificáveis"). Sem dependências, passa.
- Instala só dependências de produção, **sem scripts** (`npm ci --ignore-scripts --omit=dev`, ou o equivalente do yarn v1) e percorre **todo o `node_modules`, em qualquer profundidade**, incluindo as versões aninhadas que não subiram.
- Configurações do repo que fariam o gerenciador executar um programa do próprio repo são neutralizadas: `yarn-path` do `.yarnrc` (`YARN_IGNORE_PATH=1`) e `git=` do `.npmrc` (`--git=git`).
- **Pacotes privados no AWS CodeArtifact:** se um lockfile ou um `.npmrc`/`.yarnrc` do repo aponta para um repositório npm do CodeArtifact, o job assume por OIDC uma role só de leitura na conta dona do domínio e grava um token temporário em `~/.npmrc`, fora do repo. O endpoint é validado por formato, e todos precisam ser do mesmo domínio, conta e região. As credenciais AWS são zeradas antes do install.
- **Pacotes internos `@bull-*`:** são proprietários e declaram `UNLICENSED`, o valor que o npm recomenda para isso. Essa licença é aceita só para eles, e só quando o pacote está instalado no caminho do próprio nome (`node_modules/@bull-x/nome`). Qualquer outra licença que eles declarem passa pela allowlist normal.
- Workspaces: a lista vem do próprio `npm query` (ou `yarn workspaces info`); cada workspace precisa estar dentro do repo e instalado em `node_modules`. São "do próprio repo" só a raiz e esses workspaces.
- Todo o resto é verificado como terceiro, **inclusive pacotes `private: true`, dependências `file:` e links simbólicos** (por exemplo para uma pasta `vendor/` do próprio repo). Cada pacote é identificado pelo caminho, não por nome e versão: duas cópias da mesma versão são duas verificações.
- **Sem licença declarada** no `package.json`: usa o arquivo `LICENSE`, `LICENSE.md`, `LICENSE.txt` ou `COPYING` do pacote, se for reconhecível; se não, **reprova**, com a mensagem "sem licença declarada: nome@versão (caminho) — se for aceitável, peça exceção". Um valor de licença presente mas estranho (número, lista, objeto sem `type`) também reprova.
- Não suportado: `pnpm` (`pnpm-lock.yaml` reprova com "pnpm não suportado") e yarn berry.

### Python

- Só **wheels** (`pip install --only-binary=:all:`). Se alguma dependência não tem wheel para o Python do check, ele reprova com "dependência sem wheel para este Python"; não há fallback para compilar a partir de código-fonte.
- **Versão do Python:** o padrão é o **3.12**. Um projeto que roda em outra versão (por exemplo, com um pino antigo que só publica wheel até o 3.11) declara a versão em `license.python` (seção 4), e o check daquele diretório instala as dependências num ambiente com essa versão. A cobertura não muda: o inventário e a avaliação são os mesmos, só o interpretador do ambiente é outro. Isso também deixa o inventário mais fiel, porque os marcadores de ambiente (`; python_version < "3.12"`) passam a ser avaliados na versão em que o projeto roda. Os scripts do verificador continuam rodando no 3.12. Se a versão pedida não estiver instalada no runner, o projeto reprova; uma entrada cujo `path` não é um projeto Python só gera aviso, porque o arquivo vem da base e o PR que apaga a pasta não consegue tirar a entrada no mesmo PR.
- Como todo o `.github/security-checks.yml`, `license.python` vale depois do merge (seção 3). Se as dependências já estão na branch de destino, o próprio PR que adiciona a entrada ainda é avaliado com a base e reprova; nesse caso, fale com o time `devops`.
- **Limitação conhecida:** para uma dependência sem wheel em **nenhuma** versão suportada, a única exceção é `skip: license` no `.github/security-checks.yml`, que desliga a verificação de licença do repo inteiro (com `reason` escrito, revisado pelo `devops`). O `license.exceptions` não resolve esse caso: ele atua na avaliação das licenças, e aqui a falha é antes, na instalação.
- O inventário de licenças é feito lendo só os metadados (`.dist-info`) do ambiente, com o interpretador do sistema em modo isolado (`-I -S`): nada instalado é importado nem executado, e arquivos `.pth` de wheels não são processados durante a avaliação. Os requisitos são instalados numa **única instalação** (as instalações das próprias ferramentas, `pip` e `uv`, acontecem antes dela); instalar é a etapa que pode rodar código de terceiros, e a integridade do verificador é conferida antes e depois.
- Arquivos `requirements*.txt` (e `requirements/*.txt`) de produção são lidos; arquivos de desenvolvimento e teste são pulados (`requirements-dev.txt`, `requirements-test*.txt`, `dev-requirements*.txt`, e `dev.txt`, `test.txt`, `lint.txt`, `docs.txt` dentro de `requirements/`). Nomes como `requirements-devops.txt` **são** instalados.
- Cada linha dos requirements passa por uma **lista de permissão**: especificadores de versão (`pacote`, `pacote[extra]==1.0`, `Django>=4.2,<5`, marcadores de ambiente após `;` e `--hash=...`) e inclusões `-r`/`-c` para arquivos dentro do mesmo projeto. Qualquer outra coisa reprova mostrando a linha: opções (`-e`, `--index-url`, `--extra-index-url`, `--find-links`, `--pre`, `--no-binary`...), URLs e referências diretas (`@`, `git+`, `file:`), caminhos locais e arquivos binários locais.
- `pyproject.toml`: `[project].dependencies` e `[tool.poetry.dependencies]` (sem `python`, com as restrições do poetry convertidas) são extraídos **sem executar o projeto**. Suportado também `uv.lock` (via `uv export`, sem emitir o próprio projeto).
- Não suportado, reprova: dependências dinâmicas (`dynamic = ["dependencies"]`), projetos só com `setup.py`/`setup.cfg` e `Pipfile` (pipenv). Declare as dependências em requirements ou peça exceção.
- Licença ausente (`UNKNOWN`) em Python **só gera aviso**.

### Go

`go-licenses` com `CGO_ENABLED=0`, `GOWORK=off` e `GOTOOLCHAIN=local`, uma vez por `go.mod`; o próprio módulo é ignorado.

### Flutter / Dart

`flutter pub get` e leitura do `LICENSE` de cada pacote resolvido (o pub não declara licença em nenhum outro lugar). Licença não reconhecida (`UNKNOWN`) só gera aviso.

## 8. Riscos que continuam

- O job de licença ainda **instala pacotes de terceiros** no runner (sem executar scripts de instalação, mas wheels podem carregar arquivos que são colocados no ambiente) e roda ferramentas que resolvem dependências. A mitigação é: só wheels, sem scripts, runner descartável, credenciais não persistidas e verificação de integridade do verificador antes de avaliar.
- O job de licença tem `id-token: write`, para o login no CodeArtifact. Ele instala as dependências do PR sem scripts e neutraliza as configurações que executariam código do repo; se algo escapar disso, o token OIDC do job vale para qualquer role que confie no repo.
- Python: uma dependência com marcador de ambiente que não vale no ambiente do check (Linux x86_64, na versão do Python do projeto) não é instalada e, por isso, não entra no inventário. O check só enxerga um ambiente; marcadores para outra plataforma ou versão dependem da revisão do PR.
- Supressões inline são permitidas e só **visíveis**, não bloqueadas: o controle real é a revisão do PR.
- Os checks dependem do registro de pacotes e dos downloads das ferramentas (seção 9).
- A lista de licenças é um insumo técnico, não uma decisão jurídica: licenças com restrições devem ser avaliadas caso a caso e entrar por exceção.

## 9. Se o download de uma ferramenta falhar

Instalações de ferramentas (Gitleaks, Trivy, imagens, pacotes) podem falhar por indisponibilidade momentânea. Rode o job de novo. Se persistir, avise o time `devops`; não desligue o check no PR.

## 10. Actions fixadas por SHA (`actions-pin`)

Toda Action e todo workflow reutilizável que o PR inclui ou altera deve usar o SHA completo do commit, com a versão no comentário:

```yaml
uses: actions/checkout@d23441a48e516b6c34aea4fa41551a30e30af803 # v6.1.0
```

Uma tag ou branch pode passar a apontar para outro código, que rodaria no pipeline com acesso às credenciais; o SHA, não. O comentário diz a quem revisa qual versão é aquela, e o check confere no GitHub se a versão é mesmo a do SHA.

**Hoje o check está em modo aviso: nunca reprova o PR. A partir de 12/01/2027 ele passa a bloquear o merge.** Os avisos aparecem na linha, na aba "Files changed", e no resumo do job.

| Situação | Exemplo | Com o bloqueio ligado |
|---|---|---|
| Tag, branch ou SHA incompleto | `actions/checkout@v6` | reprova |
| SHA sem versão no comentário | `@d23441a... # main` | reprova |
| Versão completa que não existe ou não aponta para o SHA | `# v7.0.1` no SHA da v6.1.0 | reprova |
| Versão curta no comentário | `# v6` | só avisa: a tag curta anda, e o SHA continua certo |
| Não deu para consultar as tags | GitHub fora do ar | só avisa |

- Olha só as linhas adicionadas em `.github/workflows/*.yml` e em qualquer `action.yml` (e `.yaml`). O que já estava no repo não é cobrado.
- Compara a partir do merge-base: um PR atrasado não é cobrado pelo que a branch de destino mudou depois.
- Não olha Action local (`uses: ./...`). Imagem `docker://` fica fora do escopo por enquanto.
- O Semgrep continua reprovando Action por tag ou branch nos `steps`, inclusive durante o modo aviso.
- Lê o arquivo linha a linha, sem interpretar o YAML: um mapa entre chaves quebrado em várias linhas pode esconder um `uses:` que não comece a linha.

### Exceções

O check não pode ser desligado por repo. A única exceção é a Action de um repositório que não publica tag: ela entra em `security-checks/actions-pin-exceptions.txt`, deste repo, com a data de revisão e o motivo, por PR com revisão de segurança. A exceção vale para toda a organização e dispensa **só a versão no comentário**; o SHA completo continua obrigatório.

Na data de revisão, o item é renovado ou sai da lista. Se ela passar, a exceção ainda vale, mas o check avisa em quem a usa. O item do próprio `.github` é temporário: o certo é este repo publicar tag e sair da lista.

Para achar o SHA de uma versão, no repositório oficial da Action: `gh api repos/<dono>/<repo>/commits/<tag> --jq .sha`.
