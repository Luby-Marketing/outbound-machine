# openrouter-falhas.mutantes.py — mutantes de CODIGO do harness da tarefa 13.0 (etapa A + ajustes da review): cada um quebra
# uma regra das edges (gen-li-copy v31, gen-email-copy v13, ob-ia-saldo v1) numa COPIA e exige que
# openrouter-falhas.harness.mjs reprove. Mutante do BLOCO COMUM ("IA: ... inicio" ate "IA: fim") e aplicado nas DUAS
# edges ao mesmo tempo, para nao morrer pelo motivo errado (a assercao "bloco identico" - review, mutantes extras).
# X3/X4/X5/X7 sao os mutantes que a review deixou vivos (MI3/MI6); M1*/M2*/MI1*/MI2*/O1 cobrem os ajustes.
# Uso (na pasta v2/implementacoes/fase2/edge-functions/): python -I -X utf8 openrouter-falhas.mutantes.py . <pasta temporaria>
# Saida em 21/12/2026: openrouter-falhas.mutantes.saida.txt.
import os, re, shutil, subprocess, sys

sys.stdout.reconfigure(newline='\n')  # saida em LF tambem no Windows (o repo pina LF)
orig, tmp = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
shutil.rmtree(tmp, ignore_errors=True)
os.makedirs(tmp)
for d in ['gen-li-copy', 'gen-email-copy', 'ob-ia-saldo']:
    shutil.copytree(os.path.join(orig, d), os.path.join(tmp, d))
shutil.copy(os.path.join(orig, 'openrouter-falhas.harness.mjs'), tmp)
os.chdir(tmp)
LI, EM, SA = 'gen-li-copy/index.ts', 'gen-email-copy/index.ts', 'ob-ia-saldo/index.ts'
BLOCO = [LI, EM]
base = {f: open(f, encoding='utf-8', newline='').read() for f in [LI, EM, SA]}

MUTANTES = [
    # (nome, arquivos, de, para) - "arquivos" = lista; o trecho tem de aparecer 1 vez em cada
    ('bloco: sem_credito fora da conta', BLOCO, 'export const CODIGOS_CONTA = new Set(["sem_credito", ', 'export const CODIGOS_CONTA = new Set(['),
    ('bloco: ignora error no 200', BLOCO, 'if (!resp.ok || erro) {', 'if (!resp.ok) {'),
    ('bloco: Retry-After ignorado', BLOCO, 'if (ls === "openrouter_in_flight_budget" && temRetryAfter)', 'if (ls === "openrouter_in_flight_budget")'),
    ('li: sem max_tokens', [LI], 'temperature, max_tokens: MAX_TOKENS, messages', 'temperature, messages'),
    ('li: soma sempre', [LI], '...(conta ? {} : { attempts: (row.attempts ?? 0) + 1 })', 'attempts: (row.attempts ?? 0) + 1'),
    ('li: sem freio', [LI], 'if (freio.frear) {', 'if (false && freio.frear) {'),
    ('email: sem desconto', [EM], 'if (conta && lidas > 0) {', 'if (false) {'),
    ('email: sem guarda por valor', [EM], '.eq("status", "awaiting_copy").eq("attempts", lidas));', '.eq("status", "awaiting_copy"));'),
    ('bloco: 404 vira transitorio', BLOCO, 'if (status === 404) return "modelo_indisponivel";', 'if (status === 404) return "provedor_fora";'),
    ('saldo: grava label', [SA], 'chave_de_gestao: bool(d.is_management_key),', 'chave_de_gestao: bool(d.is_management_key), label: d.label,'),
    # os que a review deixou vivos
    ('X3 email: error_message sem guarda de status', [EM],
     'update({ error_message: motivo, updated_at: new Date().toISOString() })\n          .eq("id", outbox.id).eq("status", "awaiting_copy"));',
     'update({ error_message: motivo, updated_at: new Date().toISOString() })\n          .eq("id", outbox.id));'),
    ('X4 email: desconto sem guarda de status', [EM],
     '.eq("id", outbox.id).eq("status", "awaiting_copy").eq("attempts", lidas));', '.eq("id", outbox.id).eq("attempts", lidas));'),
    ('X5 li: llm_raw_output da falha com o corpo inteiro', [LI], 'llm_raw_output: rawDeFalha(r),', 'llm_raw_output: r.corpo,'),
    ('X7 bloco: timeout de 120 s', BLOCO, 'export const OPENROUTER_TIMEOUT_MS = 60_000;', 'export const OPENROUTER_TIMEOUT_MS = 120_000;'),
    # os ajustes da review
    ('M1 bloco: 403 sem sinal volta a ser chave_recusada', BLOCO,
     'return "pedido_recusado";                            // 403 sem sinal', 'return "chave_recusada";                            // 403 sem sinal'),
    ('M1 bloco: ignora reasons/flagged_input/patterns', BLOCO,
     '"reasons" in meta || "flagged_input" in meta || "patterns" in meta || ', ''),
    ('M1 bloco: regex de conteudo so com moderat|flagged', BLOCO,
     'const RE_CONTEUDO = /moderat|flagged|guardrail|polic|refus|block|injection|content|safety|violat|\\[reasons\\]/i;',
     'const RE_CONTEUDO = /moderat|flagged/i;'),
    ('M2 bloco: ignora choices[0].error', BLOCO,
     'const erro = corpo?.error ?? (escolha?.error && typeof escolha.error === "object" ? escolha.error : null);',
     'const erro = corpo?.error;'),
    ('M2 bloco: ignora finish_reason length', BLOCO,
     'if (fr === "length") { r.codigo = "resposta_sem_campo"; return r; }', ''),
    ('M2 bloco: ignora finish_reason error', BLOCO,
     'if (fr === "error") { r.codigo = "provedor_fora"; return r; }', ''),
    ('MI2 bloco: 400 de parametro volta a pedido_recusado', BLOCO,
     'if ((status === 400 || status === 404) && (RE_POLITICA.test(sinal) || RE_PARAMETRO.test(sinal))) return "modelo_indisponivel";', ''),
    ('MI2 bloco: 503 de roteamento vira provedor_fora', BLOCO,
     'if (status === 503 && /routing requirements|no available model provider/i.test(sinal)) return "modelo_indisponivel";', ''),
    ('O1 bloco: rawDeFalha leva a message', BLOCO,
     'return { openrouter_falha: { codigo: r.codigo,', 'return { openrouter_falha: { message: (r.corpo as any)?.error?.message ?? null, codigo: r.codigo,'),
    ('MI4 bloco: motivo sem o corte no max_tokens', BLOCO,
     'r.finish_reason === "length" ? ", cortada no max_tokens"', 'r.finish_reason === "length" ? ""'),
]
mortos = 0
for nome, arqs, a, b in MUTANTES:
    for f in arqs:
        if base[f].count(a) != 1:
            print(f'ANCORA {nome} em {f}: {base[f].count(a)} ocorrencias'); sys.exit(2)
        open(f, 'w', encoding='utf-8', newline='').write(base[f].replace(a, b))
    p = subprocess.run(['node', 'openrouter-falhas.harness.mjs'], capture_output=True, text=True, encoding='utf-8')
    m = re.search(r'PLACAR openrouter-falhas\.harness: \d+/\d+ ok', p.stdout)
    bloco_ok = 'FALHOU o bloco IA e identico' not in p.stdout
    morto = p.returncode != 0
    mortos += morto
    print(f'{"MORTO" if morto else "VIVO "} {nome}: {m.group(0) if m else "sem placar"}'
          + ('' if bloco_ok else ' [ATENCAO: morto tambem pela assercao do bloco identico]'))
    for f in arqs:
        open(f, 'w', encoding='utf-8', newline='').write(base[f])
print(f'PLACAR mutantes: {mortos}/{len(MUTANTES)} mortos')
sys.exit(0 if mortos == len(MUTANTES) else 1)
