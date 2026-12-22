"""Confere se as Actions que o PR inclui ou altera estão fixadas por SHA, com a versão no comentário.

Uso: actions_pin.py <base-sha> <head-sha> <aviso|bloqueio>   (rodar na raiz do repo do PR)

O padrão: `uses: dono/repo@<SHA de 40 caracteres> # vX.Y.Z`. Vale para Action e para workflow reutilizável.

Por que só as linhas adicionadas: o PR não é cobrado pelo que já estava no repo.

Bloqueia (no modo `bloqueio`):
  - tag, branch ou SHA incompleto;
  - SHA sem a versão no comentário (dispensada para os repos de actions-pin-exceptions.txt);
  - versão completa que não existe ou não aponta para o SHA.
Só avisa, nos dois modos:
  - versão curta (`# v6`): a tag curta anda, então o comentário envelhece mesmo com o SHA certo;
  - tag que não deu para consultar (rede, repo privado): falha do GitHub não trava PR.

No modo `aviso` nada reprova, nem erro do próprio script: tudo vira ::warning::.
Não olha Action local (`./`) nem imagem `docker://`.

As exceções vêm do diretório central, nunca do repo do PR: um repo não cria a própria saída.
"""
import datetime
import os
import pathlib
import re
import subprocess
import sys
import time

EXCECOES = pathlib.Path(__file__).resolve().parent.parent / "actions-pin-exceptions.txt"
ARQUIVOS = [":(glob).github/workflows/*.yml", ":(glob).github/workflows/*.yaml",
            ":(glob)**/action.yml", ":(glob)**/action.yaml"]
SHA_EVENTO = re.compile(r"(?:[0-9a-f]{40}|[0-9a-f]{64})")
HUNK = re.compile(r"@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
# `uses:` como chave, com ou sem `- `, `{` e aspas. O valor vai até espaço, aspas, vírgula ou chave.
USES = re.compile(r"""\s*(?:-\s+)*(?:\{\s*)?["']?uses["']?\s*:(?:\s+["']?([^"'},\s]*)(.*))?$""")
# `- { name: x, uses: y }`: a chave no meio de um mapa em uma linha só
USES_NO_MAPA = re.compile(r"""\s*(?:-\s+)*\{.*?,\s*["']?uses["']?\s*:\s+["']?([^"'},\s]*)(.*)$""")
REF = re.compile(r"([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)(?:/[^@]+)?@(.+)")
SHA = re.compile(r"[0-9a-f]{40}")
VERSAO = re.compile(r"[^#]*\s#\s*(v?\d[0-9A-Za-z.+-]*)")
CURTA = re.compile(r"v?\d+(?:\.\d+)?")
COMPLETA = re.compile(r"v?\d+\.\d+\.\d+")
TENTATIVAS = 3
# Só o texto do aviso usa a data. Quem liga o bloqueio é o MODO, no workflow.
DATA_BLOQUEIO = "12/01/2027"


class Falha(Exception):
    """O check não conseguiu rodar."""


def linhas_adicionadas(base, head):
    """(arquivo, número, texto) de cada linha que o PR adiciona nos workflows e nas Actions do repo."""
    r = subprocess.run(
        ["git", "-c", "core.quotepath=false", "diff", "-U0", "-M", "--text", "--no-color", "--no-ext-diff",
         "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/", "--end-of-options", f"{base}...{head}", "--", *ARQUIVOS],
        capture_output=True)
    if r.returncode != 0:
        raise Falha("git diff falhou")
    arquivo, n, tirar, por = "", 0, 0, 0
    for bruta in r.stdout.decode("utf-8", "replace").split("\n"):
        # Dentro do hunk manda a contagem do cabeçalho: uma linha adicionada pode começar com `++ b/`.
        if tirar and bruta.startswith("-"):
            tirar -= 1
        elif por and bruta.startswith("+"):
            # o YAML também quebra linha em \r
            for parte in bruta[1:].split("\r"):
                yield arquivo, n, parte
            n, por = n + 1, por - 1
        elif m := HUNK.match(bruta):
            tirar, n, por = int(m[1] or 1), int(m[2]), int(m[3] or 1)
        elif bruta.startswith("+++ "):
            arquivo = bruta[4:].strip('"\t').removeprefix("b/")


def ler_excecoes(caminho):
    """{repo: data de revisão} de quem pode ficar sem versão no comentário. Entrada incompleta invalida o arquivo."""
    repos = {}
    for i, linha in enumerate(caminho.read_text(encoding="utf-8").splitlines(), 1):
        if not linha.strip() or linha.startswith("#"):
            continue
        m = re.fullmatch(r"([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)\s+(\d{4}-\d{2}-\d{2})\s+(\S.{9,})", linha.rstrip())
        try:
            repos[m[1].lower()] = datetime.date.fromisoformat(m[2])
        except (TypeError, ValueError):
            raise Falha(f"{caminho.name}, linha {i}: use `dono/repo  AAAA-MM-DD  motivo` (motivo com pelo menos 10 caracteres)")
    return repos


def consultar_tags(repo):
    """{tag: sha do commit} do repo, ou None se não deu para consultar."""
    env = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}
    for i in range(TENTATIVAS):
        if i:
            time.sleep(2 * i)
        try:
            r = subprocess.run(["git", "-c", "credential.helper=", "ls-remote", "--tags", f"https://github.com/{repo}"],
                               capture_output=True, text=True, env=env, timeout=20)
        except subprocess.TimeoutExpired:
            continue
        if r.returncode == 0:
            tags = {}
            for linha in r.stdout.splitlines():
                sha, _, nome = linha.partition("\t")
                nome = nome.removeprefix("refs/tags/")
                # a tag anotada aparece duas vezes; a linha com ^{} traz o commit
                if nome.endswith("^{}"):
                    tags[nome[:-3]] = sha
                else:
                    tags.setdefault(nome, sha)
            return tags
    return None


def versao_do_sha(tags, sha):
    """A versão completa que aponta para o SHA, se houver."""
    return next((t for t, s in sorted((tags or {}).items()) if s == sha and COMPLETA.match(t)), None)


def avaliar(valor, resto, tags_de, excecoes={}):
    """(bloqueia, mensagem) para um `uses:`, ou None se está certo."""
    if valor.startswith(("./", "docker://")):
        return None
    m = REF.fullmatch(valor)
    if not m:
        return True, "não deu para ler a Action: use dono/repo@<SHA de 40 caracteres> # vX.Y.Z, na mesma linha do uses"
    repo, ref = m[1], m[2]
    if not SHA.fullmatch(ref):
        tags = tags_de(repo) or {}
        sha = tags.get(ref)
        dica = f"@{sha} # {versao_do_sha(tags, sha) or ref}" if sha else "@<SHA de 40 caracteres> # vX.Y.Z"
        return True, f"{valor} não está fixada por SHA: use {dica}"
    v = VERSAO.match(resto)
    if not v and (revisao := excecoes.get(repo.lower())):
        if revisao >= datetime.date.today():
            return None
        return False, f"a exceção de {repo} venceu em {revisao:%d/%m/%Y}: avise a frente de segurança para renovar ou tirar da lista"
    tags = tags_de(repo)
    certa = versao_do_sha(tags, ref)
    if not v:
        return True, f"{valor} está sem a versão no comentário: inclua # {certa or 'vX.Y.Z'}"
    versao = v[1]
    if tags is None:
        return False, f"não deu para consultar as tags de {repo}: versão {versao} não conferida"
    if CURTA.fullmatch(versao):
        return False, f"{valor}: prefira a versão completa no comentário (# {certa or 'vX.Y.Z'}) em vez de # {versao}"
    if tags.get(versao) == ref:
        return None
    motivo = "não aponta para esse SHA" if versao in tags else "não existe"
    return True, f"{valor}: a tag {versao} {motivo} em {repo}" + (f"; esse SHA é da {certa}" if certa else "")


def seguro(texto, propriedade=False):
    """Texto do PR pronto para um comando de workflow: sem controle, curto e com os separadores codificados."""
    texto = "".join(c for c in texto if c.isprintable())[:400].replace("%", "%25")
    return texto.replace(":", "%3A").replace(",", "%2C") if propriedade else texto


def main(argv):
    if len(argv) != 3 or argv[2] not in ("aviso", "bloqueio"):
        print("::error::uso: actions_pin.py <base-sha> <head-sha> <aviso|bloqueio>")
        return 2
    base, head, modo = argv
    cache = {}

    def tags_de(repo):
        if repo not in cache:
            cache[repo] = consultar_tags(repo)
        return cache[repo]

    achados = []
    try:
        if not (SHA_EVENTO.fullmatch(base) and SHA_EVENTO.fullmatch(head)):
            raise Falha("SHA do evento ausente ou inválido")
        excecoes = ler_excecoes(EXCECOES)
        for arquivo, n, texto in linhas_adicionadas(base, head):
            m = USES.match(texto) or USES_NO_MAPA.match(texto)
            if m and (r := avaliar(m[1] or "", m[2] or "", tags_de, excecoes)):
                achados.append((arquivo, n, *r))
    except Exception as e:  # no modo aviso, nem um defeito do script pode reprovar o PR
        nivel = "error" if modo == "bloqueio" else "warning"
        print(f"::{nivel}::actions-pin não conseguiu conferir o PR: {seguro(str(e) or type(e).__name__)}")
        return int(modo == "bloqueio")

    if not achados:
        print("Nenhum problema nas Actions que o PR inclui ou altera.")
        return 0

    # o GitHub só mostra 10 anotações de cada tipo por passo: as que bloqueiam vêm primeiro
    achados.sort(key=lambda a: not a[2])
    resumo = ["### Actions fixadas por SHA", ""]
    if modo == "aviso":
        resumo += [f"**Por enquanto é só um aviso. A partir de {DATA_BLOQUEIO}, os itens marcados com ⛔ vão bloquear o merge.**", ""]
    for arquivo, n, bloqueia, msg in achados:
        nivel = "error" if bloqueia and modo == "bloqueio" else "warning"
        futuro = f" (por enquanto é só um aviso; a partir de {DATA_BLOQUEIO} vai bloquear o merge)" if bloqueia and modo == "aviso" else ""
        print(f"::{nivel} file={seguro(arquivo, True)},line={n}::{seguro(msg)}{futuro}")
        limpo = seguro(f"{arquivo}:{n} {msg}").replace("`", "'")
        resumo.append(f"- {'⛔' if bloqueia else '⚠️'} `{limpo}`")
    resumo += ["", "Para achar o SHA de uma versão: `gh api repos/<dono>/<repo>/commits/<tag> --jq .sha`", ""]
    if caminho := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(caminho, "a", encoding="utf-8") as f:
            f.write("\n".join(resumo))
    return int(modo == "bloqueio" and any(a[2] for a in achados))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
