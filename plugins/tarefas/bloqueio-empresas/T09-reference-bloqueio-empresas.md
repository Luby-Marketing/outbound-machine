# T09 — Reference `bloqueio-empresas.md` na skill-base

**Bloco:** B (plugin) · **Depende de:** T01–T08 (as assinaturas precisam estar fechadas) · **Bloqueia:** T10–T14
**Arquivo novo:** `plugins/outbound-campaigns/skills/motor-outbound-base/references/bloqueio-empresas.md`

**Status:** ✅ **concluída em 2026-08-28** · arquivo criado · 8/8 critérios verificados contra o banco

## Objetivo

Escrever **a fonte única** da regra de bloqueio. Convenção do `CLAUDE.md` do repo: conhecimento comum vive na
base; skills de tarefa ficam finas e carregam a base. As três skills que falam de bloqueio (criar, adicionar
leads, `/bloqueio`) leem **este** arquivo — a regra não é escrita duas vezes.

## Conteúdo obrigatório (nesta ordem)

1. **O que é a lista** — `block_company`: empresas que não devem ser prospectadas. Hoje 54 linhas: 43 entram
   sozinhas por serem clientes (trigger `tg_sync_client_to_block` a partir de `clients`), o resto é manual.
2. **Os 6 motivos** (lista fechada): `cliente` · `empresa do grupo` · `parceiro` · `concorrente` · `ex-cliente` ·
   `opt-out`. `null` existe e aparece como *"não informado"* — e isso **enfraquece a decisão**, diga.
3. **A relação `clients` ⇄ `block_company`**: quem é cliente entra em `clients` e o **trigger** cria o bloqueio.
   Escrever nas duas na mão duplica. `client_id`/`origem='clients'` marcam quem veio por esse caminho.
   O trigger usa `coalesce(company_country, country)` — preencher **os dois** ao inserir cliente.
4. **Os dois níveis de casamento** e **por que o "provável" existe**: lead que só tem LinkedIn não tem domínio,
   então só casa por nome normalizado. E o aviso técnico: usar `norm_name(b.company_name)` **calculado na hora**,
   nunca a coluna gerada `name_norm` (fica `NULL` quando a empresa tem domínio — 52 das 54).
5. **Bloco canônico de apresentação** dos achados (a tabela + as 3 opções de destino), pronto para as skills
   reproduzirem sem reescrever — ver o formato no PRD, Parte 3-A. Sugerida = **"tirar só desta campanha"**;
   "ignorar" **nunca** vem sugerida.
6. **Receitas das RPCs**: `ob_block_check_job`, `ob_block_apply_decision`, `ob_block_scan_enrollments`,
   `ob_block_stop_enrollments`, `ob_block_undo`, `ob_block_reactivate_enrollments` — assinatura, o que devolvem,
   e o que **não** fazem. Copie as assinaturas do estado final das T03–T08, não do PRD.
7. **Limites, ditos sem rodeio:**
   - o motor **não** checa bloqueio no envio; a checagem é na **entrada de leads** e ao **bloquear** uma empresa;
   - quem já estava dentro antes só sai se alguém rodar a varredura;
   - **`scripts/csv_to_ob_leads.py` NÃO confere bloqueio** — é atalho de emergência offline; se cair nele, avise
     o usuário que a lista não foi cruzada;
   - **Talent Pool está fora** por decisão explícita (nem altera, nem avisa) — no reference isso é registrado
     como escopo do motor, e as skills **não** mencionam a campanha ao usuário;
   - as 7 empresas sem motivo aparecem como *não informado* até os dados chegarem.

## Critérios de aceite

- [x] Arquivo existe no caminho exato acima e está em **pt-BR**.
- [x] Os 6 motivos aparecem exatamente como no `check` aplicado na T01 (compare com a constraint no banco).
- [x] As 6 assinaturas de RPC batem **caractere a caractere** com `pg_get_function_identity_arguments` no banco.
- [x] O aviso `name_norm` × `norm_name(company_name)` está presente e explica a consequência (o nível "provável" nunca casaria).
- [x] O bloco canônico de apresentação está pronto para copiar, com a sugerida marcada e "ignorar" sem sugestão.
- [x] O aviso sobre `csv_to_ob_leads.py` está presente.
- [x] Nenhum dado real de prospect, nenhum segredo, nenhum id de campanha de cliente no arquivo.
- [x] Nenhum caminho relativo para outra skill (`../`) — proibido pelo `CLAUDE.md`.

## Requisitos de segurança

- ⛔ **Zero segredo** no arquivo: nada de `OB_PUSH_SECRET`, `LI_PUSH_SECRET`, token ou senha — só o ponteiro
  "está no Vault".
- ⛔ **Zero PII**: exemplos com empresas fictícias; nada de e-mail ou nome de pessoa real.
- O reference **documenta**, não executa: nenhuma instrução de rodar migração ou `UPDATE` sem confirmação.
- Toda receita que **muda** produção (`apply_decision`, `stop_enrollments`, `reactivate`) vem no texto com o
  gate explícito: "só depois do sim do usuário".
- O id da Talent Pool pode ser citado **como exclusão técnica** nas receitas; a orientação de UX é não mencionar
  a campanha ao usuário.

## Rollback

Apagar o arquivo (nenhuma skill o carrega até a T10).
