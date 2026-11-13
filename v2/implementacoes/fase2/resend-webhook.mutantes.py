"""Mutantes do harness do resend-webhook (tarefa 12.0 de prd-alertas-acionaveis; review MI1/MI2).

Copia o espelho mutado (um mutante por vez) para uma pasta temporária, junto com o harness e o arquivo de rollback da
v30 que a seção ponta a ponta usa, roda o MESMO harness e diz se ele caiu. Não toca produção nem o espelho.

Uso (na pasta v2/implementacoes/fase2/):
    python -I -X utf8 resend-webhook.mutantes.py . <pasta temporária>
Precisa de `npx` no PATH (o deno roda via `npx --yes deno`, como no harness)."""
import os
import re
import shutil
import subprocess
import sys

fase2, tmp = sys.argv[1], sys.argv[2]
src = open(os.path.join(fase2, "resend-webhook.index.ts"), encoding="utf-8").read()
os.makedirs(tmp, exist_ok=True)
for f in ("resend-webhook.harness.ts", "resend-webhook.v30.rollback.ts"):
    shutil.copy(os.path.join(fase2, f), tmp)

STOP = ('    const { error: eSc } = await sb.rpc("ob_stop_on_complaint", {\n'
        '      p_enrollment_id: outbox.ob_enrollment_id, p_reason: "resend_complaint",\n'
        '    });\n'
        '    logErro("ob_stop_on_complaint", ctx, eSc);\n')
SUP = ('    // v32 (OB4): suprime o endereço mesmo quando a matrícula já terminou (aí o ob_stop_on_complaint não suprime)\n'
       '    await suprimirReclamacao(\n'
       '      (linha) => sb.from("ob_suppression").upsert(linha, { onConflict: "type,value", ignoreDuplicates: true }).select("id"),\n'
       '      ctx, outbox.lead_email);\n')
DES = ('    // v33 (K12.2 a): e descadastra o lead, para nenhuma carga nova nem toque de LinkedIn o alcançar\n'
       '    await descadastrarReclamacao(\n'
       '      (leadId, quando) => sb.from("ob_leads").update({ unsubscribed: true, unsubscribed_at: quando })\n'
       '        .eq("id", leadId).eq("unsubscribed", false).select("id"),\n'
       '      ctx, outbox.lead_id ?? enr?.lead_id);\n')


def troca(a, b):
    return lambda s: (s.count(a) == 1 or sys.exit(f"âncora não única: {a[:60]}")) and s.replace(a, b)


MUT = [
    # a espera (v31)
    ("M1 erro no 1º select espera", troca("if (r0.data || r0.error || !doMotor)", "if (r0.data || !doMotor)")),
    ("M2 espera sem a marca do motor", troca("if (r0.data || r0.error || !doMotor)", "if (r0.data || r0.error)")),
    ("M3 handler com true no lugar da marca", troca("ctx, temMarcaDoMotor(data.tags));", "ctx, true);")),
    ("M4 erro na nova tentativa não encerra",
     troca('if (r.error) { logErro("email_outbox_select_retry", ctx, r.error); return null; }',
           'if (r.error) { logErro("email_outbox_select_retry", ctx, r.error); }')),
    ("M5 ESPERAS_MS = [2000]", troca("const ESPERAS_MS = [1000, 1500, 2500];", "const ESPERAS_MS = [2000];")),
    ("M6 qualquer objeto de tags conta como motor",
     troca('return !!tags && typeof tags === "object" && !!(tags as Record<string, unknown>).enrollment_id;',
           'return !!tags && typeof tags === "object";')),
    ("M6b marca aceita qualquer objeto com chaves (review)",
     troca('return !!tags && typeof tags === "object" && !!(tags as Record<string, unknown>).enrollment_id;',
           'return !!tags && typeof tags === "object" && Object.keys(tags as object).length > 0;')),
    # a supressão (v32)
    ("M7 sem ignoreDuplicates", troca("ignoreDuplicates: true }", "ignoreDuplicates: false }")),
    ("M8 endereço sem minúsculas", troca('leadEmail.toLowerCase() : ""', 'leadEmail : ""')),
    ("M9 gravado=sim mesmo com duplicado",
     troca("if (Array.isArray(data) && data.length > 0) console.log(`resend-webhook passo=ob_suppression_complaint",
           "if (Array.isArray(data)) console.log(`resend-webhook passo=ob_suppression_complaint")),
    ("M10 supressão antes do ob_stop_on_complaint", lambda s: s.replace(STOP + SUP, SUP + STOP) if s.count(STOP + SUP) == 1 else sys.exit("M10")),
    ("M11 erro da supressão sem logErro",
     troca('if (error) { logErro("ob_suppression_complaint", ctx, error); return; }', "if (error) { return; }")),
    ("M12 sem a supressão da edge", troca(SUP, "")),
    ("M13 supressão só se o ob_stop_on_complaint deu erro (review: if (eSc))",
     troca(SUP, SUP.replace("    await suprimirReclamacao(", "    if (eSc) await suprimirReclamacao(", 1))),
    ("M14 supressão só se o ob_stop_on_complaint NÃO deu erro",
     troca(SUP, SUP.replace("    await suprimirReclamacao(", "    if (!eSc) await suprimirReclamacao(", 1))),
    ("M15 supressão sem .select (review)",
     troca('ignoreDuplicates: true }).select("id"),', "ignoreDuplicates: true }),")),
    ("M16 insert puro no lugar do upsert (review)",
     troca('sb.from("ob_suppression").upsert(linha, { onConflict: "type,value", ignoreDuplicates: true }).select("id")',
           'sb.from("ob_suppression").insert(linha).select("id")')),
    # o descadastro (v33)
    ("M17 sem o descadastro", troca(DES, "")),
    ("M18 descadastro reescreve quem já estava descadastrado (sem o filtro unsubscribed=false)",
     troca('.eq("id", leadId).eq("unsubscribed", false).select("id"),', '.eq("id", leadId).select("id"),')),
    ("M19 descadastro sem unsubscribed_at",
     troca("update({ unsubscribed: true, unsubscribed_at: quando })", "update({ unsubscribed: true })")),
    ("M20 descadastro com o filtro invertido (só quem já estava descadastrado)",
     troca('.eq("id", leadId).eq("unsubscribed", false).select("id"),', '.eq("id", leadId).eq("unsubscribed", true).select("id"),')),
    ("M21 erro do descadastro sem logErro",
     troca('if (error) { logErro("ob_leads_unsubscribe", ctx, error); return; }', "if (error) { return; }")),
    ("M22 descadastro dentro do if (eSc)", troca(DES, DES.replace("    await descadastrarReclamacao(", "    if (eSc) await descadastrarReclamacao(", 1))),
]
mortos = 0
for nome, f in MUT:
    m = f(src)
    assert m != src, nome
    open(os.path.join(tmp, "resend-webhook.index.ts"), "w", encoding="utf-8", newline="\n").write(m)
    r = subprocess.run("npx --yes deno run --no-config --allow-read resend-webhook.harness.ts", cwd=tmp, shell=True,
                       capture_output=True, text=True, encoding="utf-8")
    placar = re.search(r"PLACAR[^\n]*?(\d+/\d+)", r.stdout)
    caiu = [l[6:80] for l in r.stdout.splitlines() if l.startswith("FALHA")]
    morto = r.returncode != 0
    mortos += morto
    print(f"{nome}: {'morto' if morto else 'VIVO'} — {placar.group(1) if placar else 'sem placar (' + r.stderr.strip()[-120:] + ')'}; "
          f"caíram {len(caiu)}: {caiu[:2]}")
print(f"{mortos} de {len(MUT)} mortos")
