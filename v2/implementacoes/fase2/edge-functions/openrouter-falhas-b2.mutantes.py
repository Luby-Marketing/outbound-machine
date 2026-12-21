# openrouter-falhas-b2.mutantes.py — mutantes de codigo da etapa B2 da tarefa 13.0 (prd-alertas-acionaveis, 13.4).
# Cada mutante sabota UMA garantia nos bytes dos espelhos (ob-profile-insights v4, ob-eng-scan-posts v21, ob-li-engage v22,
# ob-cx-ai v19) e o harness openrouter-falhas-b2.harness.mjs tem de reprovar. Os do bloco "IA registro" sao aplicados nas
# TRES edges ao mesmo tempo (o bloco tem de seguir identico, senao a assercao de identidade mataria qualquer um).
# O alvo de cada troca tem de aparecer o numero de vezes esperado (1 por arquivo), senao o mutante conta como NAO APLICADO.
# Uso (na pasta v2/implementacoes/fase2/edge-functions/): python -I openrouter-falhas-b2.mutantes.py > openrouter-falhas-b2.mutantes.saida.txt
import os, subprocess, sys, tempfile, pathlib

AQUI = pathlib.Path(__file__).resolve().parent
IMPL = AQUI.parent.parent
ARQ = {
    "perfil": AQUI / "ob-profile-insights" / "index.ts",
    "scan": IMPL / "engajamento" / "edge-functions" / "ob-eng-scan-posts" / "index.ts",
    "engage": IMPL / "engajamento" / "edge-functions" / "ob-li-engage" / "index.ts",
    "cx": IMPL / "conexoes" / "edge-functions" / "ob-cx-ai" / "index.ts",
}
ENV = {"perfil": "B2_SRC_PERFIL", "scan": "B2_SRC_SCAN", "engage": "B2_SRC_ENGAGE", "cx": "B2_SRC_CXAI"}
TRES = ["scan", "engage", "cx"]

M = []  # (nome, [(arquivo, de, para), ...])
def m(nome, *trocas): M.append((nome, list(trocas)))
def bloco(nome, de, para): m(nome, *[(k, de, para) for k in TRES])

# ── ob-profile-insights
m("P1 perfil: chamada sem registro", ("perfil", "    await registrarSemQuebrar(sb, r, cfg.llm_model, MAX_TOKENS, row?.id ?? null);\n", ""))
m("P2 perfil: pedido sem max_tokens", ("perfil", "max_tokens: MAX_TOKENS, messages", "messages"))
m("P3 perfil: registro sem o li_outbox.id", ("perfil", "cfg.llm_model, MAX_TOKENS, row?.id ?? null);", "cfg.llm_model, MAX_TOKENS, null);"))
m("P4 perfil: excecao inesperada sai com a mensagem", ("perfil", "distillError = e instanceof FalhaDistilador ? e.message :", "distillError = e instanceof Error ? e.message :"))
m("P5 perfil: posts_error volta a citar a URL", ("perfil", 'postsError = (e as { name?: string })?.name ?? "erro";', "postsError = e instanceof Error ? e.message : String(e);"))
m("P6 perfil: excecao do registro derruba o digest", ("perfil", "  try { await registrarIA(sb, EDGE, PROMPT_ID, modelo, r, maxTokens, refId); }\n  catch (_e) { console.error(`${EDGE} passo=registro_ia codigo=${r.codigo} erro=excecao`); }\n", "  await registrarIA(sb, EDGE, PROMPT_ID, modelo, r, maxTokens, refId);\n"))
m("P7 perfil: chave ausente nao registra", ("perfil", "      await registrarSemQuebrar(sb, r, cfg.llm_model, null, row?.id ?? null);\n", ""))
m("P8 perfil: 400 devolve o identificador", ("perfil", 'tem_identifier: !!identifier, tem_account: !!account', "identifier, account"))
m("P9 perfil: resposta sem tone conta como ok", ("perfil", '      if (!(parsed && typeof parsed === "object" && parsed.tone)) r.codigo = "resposta_sem_campo";\n', ""))

# ── bloco "IA registro" (nas tres)
bloco("R1 natureza trocada", 'return IA_TRANSITORIOS.has(codigo) ? "transitorio" : "configuracao";', 'return IA_TRANSITORIOS.has(codigo) ? "configuracao" : "transitorio";')
bloco("R2 excecao sincrona da RPC escapa", '  } catch (_e) {\n    log("excecao");\n    pendente = Promise.resolve();\n  }\n', "  } finally { /* sem catch */ }\n")
bloco("R3 rejeicao da RPC sem tratamento", '      () => log("excecao"),\n    );', "    );")
bloco("R4 log com a mensagem do erro", 'if (res?.error) log(tokenOuNulo(res.error.code) ?? "?");', "if (res?.error) log(String(res.error.message));")
bloco("R5 sem EdgeRuntime.waitUntil", '    if (rt && typeof rt.waitUntil === "function") rt.waitUntil(pendente);\n', "")
bloco("R6 ref_id sem conferir uuid", 'if (typeof refId === "string" && RE_IA_UUID.test(refId)) p.ref_id = refId;', "if (refId) p.ref_id = refId;")
bloco("R7 acao em texto livre", 'if (typeof acao === "string" && RE_IA_ACAO.test(acao)) p.acao = acao;', "if (acao) p.acao = acao;")
bloco("R8 http do corpo ignorado", "    r.http = efetivo;\n", "    r.http = status;\n")
bloco("R9 erro no corpo do 200 ignorado", "  if (status < 200 || status > 299 || erro) {", "  if (status < 200 || status > 299) {")
bloco("R10 corte no max_tokens vira ok", '  if (fr === "length") { r.codigo = "resposta_sem_campo"; return r; }\n', "")
bloco("R11 Retry-After ignorado", "r.codigo = classificarOpenRouter(efetivo, erro, ra !== \"\");", "r.codigo = classificarOpenRouter(efetivo, erro, false);")
bloco("R12 choices[0].error ignorado", "  const erro = corpo?.error ?? (escolha?.error && typeof escolha.error === \"object\" ? escolha.error : null);\n  if (status < 200", "  const erro = corpo?.error;\n  if (status < 200")
bloco("R13 tokens nao registrados", "  r.tokens_in = inteiroOuNulo(u?.prompt_tokens);\n  r.tokens_out = inteiroOuNulo(u?.completion_tokens);\n  r.custo = typeof u?.cost", "  r.tokens_in = null;\n  r.tokens_out = null;\n  r.custo = typeof u?.cost")
bloco("R14 corpo ja lido (objeto) ignorado", "  let corpo: any = corpoOuTexto;\n", "  let corpo: any = null;\n")
bloco("R15 sem a natureza no pedido", "const p: Record<string, unknown> = { edge, codigo: reg.codigo, natureza: naturezaIA(reg.codigo) };", "const p: Record<string, unknown> = { edge, codigo: reg.codigo, natureza: \"ok\" };")

# ── ob-eng-scan-posts
m("S1 scan: sucesso sem registro", ("scan", "  registrarRespostaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, r.status, data, r, SCREEN_MAX_TOKENS, refId);\n  const choice", "  const choice"))
m("S2 scan: falha HTTP sem registro", ("scan", "    registrarRespostaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, r.status, erroCorpo, r, SCREEN_MAX_TOKENS, refId);\n", ""))
m("S3 scan: excecao do fetch trocada", ("scan", "    registrarChamadaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, registroDaExcecaoIA(e), SCREEN_MAX_TOKENS, refId);\n    throw e;", "    registrarChamadaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, registroDaExcecaoIA(e), SCREEN_MAX_TOKENS, refId);\n    throw new Error(\"OpenRouter rede\");"))
m("S4 scan: ref_id = lead_id", ("scan", "verdict = await screenPost(screen, p.text, sb, target_id);", "verdict = await screenPost(screen, p.text, sb, lead_id);"))
m("S5 scan: espera o registro", ("scan", "  registrarRespostaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, r.status, data, r, SCREEN_MAX_TOKENS, refId);\n  const choice", "  await registrarRespostaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, r.status, data, r, SCREEN_MAX_TOKENS, refId);\n  const choice"))
m("S7 scan: triagem ilegivel volta a citar a resposta (MI1)", ("scan", "]: ${why}`);", "]: ${String(e)}`);"))
m("S8 scan: log da triagem volta a citar o SyntaxError (MI1)", ("scan", 'error: e instanceof SyntaxError ? "json_invalido" : String(e) }));', "error: String(e) }));"))
m("S6 scan: chave ausente nao registra", ("scan", '    registrarChamadaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, registroSemChamadaIA("secret_ausente"), null, refId);\n', ""))

# ── ob-li-engage
m("E1 engage: preview registra", ("engage", "  if (!ctx.readOnly) registrarRespostaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, r.status, texto, r, maxTokens, ctx.iaRef ?? null);\n  const choice", "  registrarRespostaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, r.status, texto, r, maxTokens, ctx.iaRef ?? null);\n  const choice"))
m("E2 engage: prepare sem a matricula", ("engage", "  ctx.iaRef = enrollmentId;\n", ""))
m("E3 engage: falha HTTP sem registro", ("engage", "      registrarRespostaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, r.status, erroTexto, r, maxTokens, ctx.iaRef ?? null);\n", ""))
m("E4 engage: espera o registro", ("engage", "  if (!ctx.readOnly) registrarRespostaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, r.status, texto, r, maxTokens, ctx.iaRef ?? null);\n  const choice", "  if (!ctx.readOnly) await registrarRespostaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, r.status, texto, r, maxTokens, ctx.iaRef ?? null);\n  const choice"))
m("E5 engage: timeout sem registro", ("engage", "    if (!ctx.readOnly) registrarChamadaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, registroDaExcecaoIA(e), maxTokens, ctx.iaRef ?? null);\n", ""))
m("E6 engage: corpo nao-JSON muda o erro", ("engage", "    data = JSON.parse(texto);\n  } catch {\n", "    data = JSON.parse(texto);\n  } catch {\n    throw new BarrierUnavailableError(\"corpo\");\n"))

# ── ob-cx-ai
m("C1 cx: resposta sem registro", ("cx", "  if (reg) registrarRespostaIA(reg.sb, ACTOR, cfg.id, cfg.model, r.status, t, r, maxTokens, reg.ref);\n", ""))
m("C2 cx: nota sem o item_id", ("cx", "MAX_TOKENS, LLM_TIMEOUT_MS, { sb: c.sb, ref: id });", "MAX_TOKENS, LLM_TIMEOUT_MS, { sb: c.sb, ref: null });"))
m("C3 cx: timeout sem registro", ("cx", "    if (reg) registrarChamadaIA(reg.sb, ACTOR, cfg.id, cfg.model, registroDaExcecaoIA(e), maxTokens, reg.ref);\n", ""))
m("C4 cx: acao sem o prompt", ("cx", "registrarRespostaIA(reg.sb, ACTOR, cfg.id, cfg.model,", "registrarRespostaIA(reg.sb, ACTOR, null, cfg.model,"))

orig = {k: v.read_bytes().decode("utf-8") for k, v in ARQ.items()}
tmp = pathlib.Path(tempfile.mkdtemp(prefix="obh13b2m-"))
mortos, linhas = 0, []
for nome, trocas in M:
    textos = dict(orig)
    aplicou = True
    for k, de, para in trocas:
        if textos[k].count(de) != 1:
            aplicou = False
            break
        textos[k] = textos[k].replace(de, para)
    if not aplicou:
        linhas.append(f"  NAO APLICADO  {nome}")
        continue
    env = dict(os.environ)
    for k in {t[0] for t in trocas}:
        arq = tmp / f"{k}.ts"
        arq.write_bytes(textos[k].encode("utf-8"))
        env[ENV[k]] = str(arq)
    r = subprocess.run(["node", "openrouter-falhas-b2.harness.mjs"], cwd=AQUI, env=env, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=600)
    falha = next((l.strip() for l in r.stdout.splitlines() if l.strip().startswith("FALHA")), None)
    if r.returncode != 0:
        mortos += 1
        motivo = falha or (r.stderr.strip().splitlines() or ["(saida != 0)"])[-1]
        linhas.append(f"  morto  {nome}  <-  {motivo[:160]}")
    else:
        linhas.append(f"  VIVO   {nome}")
print("\n".join(linhas))
print(f"\nopenrouter-falhas-b2 mutantes: {mortos}/{len(M)} mortos")
sys.exit(0 if mortos == len(M) else 1)
