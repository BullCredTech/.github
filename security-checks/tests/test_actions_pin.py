import importlib.util, pathlib, subprocess
import pytest

SCRIPT = pathlib.Path(__file__).parent.parent / "scripts" / "actions_pin.py"
spec = importlib.util.spec_from_file_location("actions_pin", SCRIPT)
ap = importlib.util.module_from_spec(spec); spec.loader.exec_module(ap)

A, B = "a" * 40, "b" * 40
TAGS = {"org/acao": {"v6": A, "v6.1.0": A, "v7": B, "v7.0.1": B}, "org/sem-tags": {}, "org/outra-sem-tags": {}, "org/fora": None}
WF = ".github/workflows/ci.yml"


@pytest.fixture
def repo(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(ap, "consultar_tags", lambda r: TAGS[r])
    exc = tmp_path / "excecoes.txt"; exc.write_text("# nota\n\nOrg/Sem-Tags  2999-12-31  nunca publicou tag\n")
    monkeypatch.setattr(ap, "EXCECOES", exc)
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(tmp_path / "resumo.md"))
    git("init", "-q", "-b", "main")
    escrever(WF, "jobs:\n  a:\n    steps:\n      - uses: org/acao@v1\n")
    return tmp_path


def git(*a):
    return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", *a],
                          check=True, capture_output=True, text=True).stdout.strip()


def escrever(arq, texto):
    p = pathlib.Path(arq); p.parent.mkdir(parents=True, exist_ok=True)
    p.write_bytes(texto.encode())
    git("add", "-A", "--", arq); git("commit", "-qm", "c")


def rodar(capsys, modo="bloqueio"):
    cod = ap.main([git("rev-list", "--max-parents=0", "HEAD"), git("rev-parse", "HEAD"), modo])
    return cod, capsys.readouterr().out


def com(linha):
    return f"jobs:\n  a:\n    steps:\n      - uses: org/acao@v1\n{linha}\n"


@pytest.mark.parametrize("linha", [
    f"      - uses: org/acao@{A} # v6.1.0",
    f"        uses: 'org/acao/sub/dir@{A}'   #v6.1.0 (nota)",
    f"    uses: org/acao/.github/workflows/x.yml@{B} # v7.0.1",
    f"    uses: org/sem-tags/.github/workflows/x.yml@{A} # main",
    "      - uses: ./.github/actions/local",
    "      - uses: docker://semgrep/semgrep:1.0",
    "      # uses: org/acao@v6",
    "      - run: echo 'uses: org/acao@v6'",
    "      - run: echo '{ a, uses: org/acao@v6 }'",
])
def test_aceita(repo, capsys, linha):
    escrever(WF, com(linha))
    cod, out = rodar(capsys)
    assert cod == 0 and "::" not in out


@pytest.mark.parametrize("linha,trecho", [
    ("      - uses: org/acao@v6", f"use @{A} # v6.1.0"),
    ("      - uses: org/acao@main", "não está fixada por SHA"),
    ("      - uses: org/acao@aaaaaaa # v6.1.0", "não está fixada por SHA"),
    ("    uses: org/acao/.github/workflows/x.yml@v6", "não está fixada por SHA"),
    ('      - { "uses": "org/acao@v6" }', "não está fixada por SHA"),
    ("      - { name: x, uses: org/acao@v6 }", "não está fixada por SHA"),
    (f"      - uses: org/outra-sem-tags@{A} # main", "sem a versão no comentário"),
    ("      - uses: org/fora@v6", "não está fixada por SHA"),
    ("      - uses: org/sem-tags@main", "não está fixada por SHA"),
    ("      - uses: org/acao", "não deu para ler"),
    ("      - uses:\n          org/acao@v6", "na mesma linha"),
    ("      - uses: >-\n          org/acao@v6", "na mesma linha"),
    (f"      - uses: org/acao@{A}", "inclua # v6.1.0"),
    (f"      - uses: org/acao@{A} # main", "inclua # v6.1.0"),
    (f"      - uses: org/acao@{A} # v7.0.1", "não aponta para esse SHA em org/acao; esse SHA é da v6.1.0"),
    (f"      - uses: org/acao@{A} # v9.9.9", "a tag v9.9.9 não existe"),
])
def test_bloqueia_e_no_modo_aviso_so_avisa(repo, capsys, linha, trecho):
    escrever(WF, com(linha))
    cod, out = rodar(capsys)
    assert cod == 1 and f"::error file={WF},line=5::" in out and trecho in out
    cod, out = rodar(capsys, "aviso")
    assert cod == 0 and f"::warning file={WF},line=5::" in out and "::error" not in out
    assert f"só um aviso; a partir de {ap.DATA_BLOQUEIO} vai bloquear o merge" in out
    resumo = (repo / "resumo.md").read_text()
    assert "⛔" in resumo and f"A partir de {ap.DATA_BLOQUEIO}" in resumo


@pytest.mark.parametrize("linha,trecho", [
    (f"      - uses: org/acao@{A} # v6", "prefira a versão completa no comentário (# v6.1.0)"),
    (f"      - uses: org/acao@{A} # v7", "prefira a versão completa"),
    (f"      - uses: org/fora@{A} # v6.1.0", "não deu para consultar"),
])
def test_so_avisa_nos_dois_modos(repo, capsys, linha, trecho):
    escrever(WF, com(linha))
    for modo in ("aviso", "bloqueio"):
        cod, out = rodar(capsys, modo)
        assert cod == 0 and "::warning" in out and trecho in out and "vai bloquear" not in out


def test_linha_que_ja_existia_nao_conta_nem_com_arquivo_renomeado(repo, capsys):
    git("mv", WF, ".github/workflows/novo.yml"); git("commit", "-qm", "c")
    escrever("app.py", "x = 1\n")
    cod, out = rodar(capsys)
    assert cod == 0 and "::" not in out


def test_pr_atrasado_nao_paga_pelo_que_a_base_mudou_depois(repo, capsys):
    git("switch", "-qc", "pr"); escrever("app.py", "x = 1\n"); head = git("rev-parse", "HEAD")
    git("switch", "-q", "main"); escrever(WF, "jobs: {}\n"); base = git("rev-parse", "HEAD")
    assert ap.main([base, head, "bloqueio"]) == 0
    assert "::" not in capsys.readouterr().out


def test_os_que_bloqueiam_vem_primeiro(repo, capsys):
    escrever(WF, com(f"      - uses: org/acao@{A} # v6\n      - uses: org/acao@v6"))
    _, out = rodar(capsys, "aviso")
    assert "line=6::" in out.splitlines()[0] and "line=5::" in out.splitlines()[1]


def test_lista_central_de_excecoes_e_valida_e_exige_motivo(tmp_path):
    assert "bullcredtech/.github" in ap.ler_excecoes(ap.EXCECOES)
    for ruim in ("org/acao\n", "org/acao  2999-12-31  curto\n", "org/*  2999-12-31  motivo bem escrito\n",
                 "org/acao  motivo sem a data de revisão\n", "org/acao  2027-02-30  data que não existe\n"):
        f = tmp_path / "e.txt"; f.write_text(ruim)
        with pytest.raises(ap.Falha):
            ap.ler_excecoes(f)


def test_excecao_vencida_so_avisa_e_o_sha_continua_obrigatorio(repo, capsys):
    ap.EXCECOES.write_text("org/sem-tags  2020-01-31  nunca publicou tag\n")
    escrever(WF, com(f"      - uses: org/sem-tags@{A}"))
    rc, out = rodar(capsys, "bloqueio")
    assert rc == 0 and "venceu em 31/01/2020" in out
    escrever(WF, com("      - uses: org/sem-tags@main"))
    assert rodar(capsys, "bloqueio")[0] == 1


def test_action_composta_conta_e_outros_yaml_nao(repo, capsys):
    escrever("pasta/action.yml", "runs:\n  steps:\n    - uses: org/acao@v6\n")
    escrever("k8s/deploy.yml", "uses: org/acao@v6\n")
    cod, out = rodar(capsys)
    assert cod == 1 and out.count("::error") == 1 and "file=pasta/action.yml,line=3::" in out


def test_linha_que_imita_cabecalho_ou_usa_cr_nao_esconde_o_uses(repo, capsys):
    escrever(WF, com("++ b/outro.yml\n      - uses: org/acao@v6\n      x: 1\r      - uses: org/acao@v7"))
    cod, out = rodar(capsys)
    assert cod == 1 and f"file={WF},line=6::" in out and f"file={WF},line=7::" in out


def test_texto_do_pr_nao_injeta_comando_de_workflow(repo, capsys):
    escrever(WF, com("      - uses: org/acao@v6%0A::error::pwn"))
    _, out = rodar(capsys, "aviso")
    assert "%250A" in out and len([l for l in out.splitlines() if l.startswith("::")]) == 1


def test_falha_do_script_so_reprova_no_bloqueio(repo, capsys):
    assert ap.main(["main", "--output=x", "aviso"]) == 0
    assert ap.main(["1" * 40, "2" * 40, "aviso"]) == 0
    assert "::warning::" in capsys.readouterr().out
    assert ap.main(["1" * 40, "2" * 40, "bloqueio"]) == 1
    assert ap.main([A, B, "outro"]) == 2


def test_consulta_tag_anotada_usa_o_commit_e_falha_vira_none(monkeypatch):
    saida = f"{B}\trefs/tags/v1.0.0\n{A}\trefs/tags/v1.0.0^{{}}\n"
    monkeypatch.setattr(ap.subprocess, "run", lambda *a, **k: subprocess.CompletedProcess(a, 0, saida, ""))
    assert ap.consultar_tags("org/acao") == {"v1.0.0": A}
    monkeypatch.setattr(ap.time, "sleep", lambda s: None)
    monkeypatch.setattr(ap.subprocess, "run", lambda *a, **k: subprocess.CompletedProcess(a, 128, "", "erro"))
    assert ap.consultar_tags("org/acao") is None
