# Memória do task-reviewer — feature `engajamento` (`ob_eng_*`)

> Escrita quando o plano ainda morava no repo `profile_engagement`, trazido para cá em 2026-09-11.
> Hoje a feature inteira vive em `v2/implementacoes/engajamento/`.

Notas acumuladas entre reviews. Conciso de propósito.

## Onde ficam as coisas

- **Spec (este repo)**: `../../v2/implementacoes/engajamento/tasks/prd-engajamento-linkedin/` → `prd.md`, `techspec.md`, `tasks.md`,
  `N_task.md`, e as reviews `N_task_review.md` (mesmo diretório).
- **Código (outro repo)**: `../../v2/implementacoes/`. Este repo é
  spec-only por decisão — nunca procurar código aqui.
  - `engajamento/` — migrations `00N_*.sql` + `*.test.sql` + `README.md` (contratos herdados).
  - `fase2/*.index.ts` — snapshots das edges. Cada edge tem **dois** espelhos:
    `fase2/<nome>.index.ts` e `fase2/edge-functions/<nome>/index.ts`. Conferir com `diff` — os dois
    têm de mudar juntos.
- **Banco (fonte de verdade)**: Supabase `pbvjsixlqnuzcnqahbxu`. Nunca acreditar em `.md`.

## Como verificar (o que funciona)

- Edge implantada × arquivo local: `get_edge_function` e comparar o conteúdo. Vale sempre — já
  achei drift em projetos assim.
- Grants: `has_table_privilege()` / `has_function_privilege()`. `information_schema.role_table_grants`
  **mente** (só mostra o que o papel atual vê) — está documentado no próprio `003_ob_eng_hardening.sql`.
- Sondar comportamento de RPC sem sujar produção: `begin; do $t$ ... $t$; select * from _probe; rollback;`
  num único `execute_sql`. Funciona, e é como peguei 3 achados da 3.0.
- `get_advisors(security)` estoura o limite de tokens — salvar em arquivo e filtrar com python/grep
  pelo prefixo das tabelas novas.
- Migrations aplicadas: `select version, name from supabase_migrations.schema_migrations`
  (a coluna é `version`, **não** `inserted_at`).
- Para provar "sem regressão" numa edge sem git: comparar as funções auxiliares com as edges irmãs
  do motor (ex.: `apiBase()` é idêntico em `unipile-accept-reconcile.index.ts` e `ob-profile-insights`).

## Padrões arquiteturais deste subsistema

- Supabase-nativo, **Clean Architecture proibida**. Regra de negócio em plpgsql; edge = adaptador
  fino; skill = script de conversa. Não sugerir camadas, ORM ou service tier.
- Toda escrita do ledger `ob_eng_actions` passa por `ob_eng_record_action` (contrato #16 do README
  do `engajamento/`). Um segundo caminho de escrita é achado automático.
- Edges do motor: `verify_jwt=false` + gate `x-li-secret == LI_PUSH_SECRET` (401 no mismatch,
  403 quando o segredo não está configurado). Unipile/OpenRouter são **Edge Secrets**, não Vault.
- `ob_eng_events` é APPEND-ONLY; o ledger é reescrito por UPDATE no retry. Qualquer métrica
  histórica tem de sair dos eventos, nunca do ledger nem da view `ob_eng_health`.

## Violações recorrentes a procurar (as duas primeiras já apareceram na 3.0)

1. **Guarda fail-open**: `if (x && x !== y) reject` — passa quando `x` é nulo. Sempre checar se o
   nulo é estado suportado no schema (grep por `nullable` nos comentários das migrations).
2. **No-op silencioso que vira diagnóstico errado**: 401/403 crus classificados como problema *da
   conta* em vez de erro de configuração. É a lição explícita do `CLAUDE.md` (bugs de IMAP
   misdiagnosticados por dias). Procurar `status === 401` sem checar `data.type`.
3. **`ok:true` em ação que não aconteceu.** RF-15 ("sem ação não é erro") vale para o que a rotina
   faz sozinha, **não** para reversão confirmada pelo usuário (RF-11/RF-16).
4. **Guarda de estado ausente na edge**: `pg_net` drena em rajada ~2 min depois do cron, então
   `status='paused'` no banco não impede as chamadas já enfileiradas. A edge é o último ponto de
   parada — checar se ela lê `routine.status`/`target.status`.
5. **Ler-depois-escrever em plpgsql**: `select into v_prev` antes de um `insert ... on conflict`
   dá contagem dupla sob concorrência (READ COMMITTED). Preferir derivar contadores com `count(*)`.
6. **CHECK de logging derrubando dado de negócio**: constraint no `payload` do evento aborta a
   transação inteira e descarta o ledger. Truncar, não rejeitar.
7. **`supabase-js` não lança em erro do PostgREST** — devolve `{data:null, error}`. Grep por
   `await sb.from(` sem checagem de `error`.
8. **README com contratos numerados**: conferir se a tarefa nova contradiz um contrato antigo sem
   atualizá-lo (aconteceu: #11 × #17/#20 na 3.0).

9. **Contrato publicado no README × o que a edge faz.** A partir da 4.0 cada tarefa deixa contratos
   numerados que a tarefa seguinte copia **literalmente** (a 4.0 entregou a query da fila da 6.0).
   Ler o contrato contra o código, não só o código: na 4.0 o #22 afirmava "todo caminho de saída
   libera o `locked_at`" e 7 caminhos não liberavam — inclusive o `catch` geral.
10. **Lock sem janela de reclaim.** O motor **sempre** pareia `locked_at` com um reclaim
   (`li_tick`: `< now() - interval '5 minutes'`; `claim_outbound_batch_v1`: 15 min). Contrato que
   diz "o worker sempre destrava, o tick não precisa" é achado automático — basta um 401 no gate
   para travar tudo em silêncio.
11. **Teto/limite aplicado antes do filtro de dedup.** `slice(0, remaining)` antes de consultar o
   ledger faz as vagas serem gastas com itens já resolvidos e o alvo nunca mais progride (starvation
   silenciosa, sem sentinela). Conferir a **ordem** corte × dedup.
12. **Cache de veredito de IA sem invalidação** quando o prompt mora no banco "para calibrar sem
   deploy": o cache anula a calibração para tudo que já foi visto. Procurar `screen_model`/
   `prompt_version` gravado e nunca comparado.
13. **Asserção de teste fixando id de modelo LLM literal.** Apodrece (contrato #24) e vira critério
   de sucesso do que já morreu. Asserir a invariante ("≠ o default morto da coluna"), não o valor.
   Lista negra também apodrece: na 4.0 ela ficou sem o modelo que responde 200-sem-JSON. Melhor
   asserir igualdade com o fallback da edge — pega drift entre config e código de uma vez.
14. **SQL publicado em contrato tem de ser EXECUTADO no review, não lido.** Na 2ª rodada da 4.0 a
   query do contrato #21 estava com um alias sem FROM (`mc`) e morria com `42P01` — e divergia da
   query que os testes exercitavam (a cláusula quebrada era justamente a única sem cobertura). Cole
   a query do README em `execute_sql` e compare com a do `.test.sql`, cláusula por cláusula.
15. **"Orçamento aplicado ao conjunto errado" é classe, não instância.** Na 4.0 apareceu duas vezes:
   teto antes do dedup (starvation) e, depois de corrigido, teto sem descontar o que já estava na
   fila (custo de LLM e fila acima do teto). Ao revisar um limite, pergunte sempre: *sobre qual
   conjunto ele incide, e quais itens já consumiram vaga sem aparecer nele?*
16. **Frase absoluta em contrato ("TODA saída…") é sinal.** Duas vezes na 4.0 ela era falsa. O
   comentário no código costuma estar mais preciso que o README — compare os dois.

## Testes: o padrão que o projeto usa e onde ele falha

- **Banco**: suíte `.test.sql` colada inteira em `execute_sql`; cria cenário sintético, assere com
  `pg_temp.chk`/`pg_temp.expect_fail` (SQLSTATE obrigatório: 23505 unique · 23503 FK · 23514 check ·
  22023 parâmetro), e apaga tudo no fim com asserção de "sem resíduo". É bom. Cobre bem.
- **Lacuna sistemática (resolvida na 4.0, reaproveitar)**: as edges Deno não tinham teste no repo.
  A 4.0 criou o padrão que funciona — `<edge>.unit.test.mjs` carrega o **`index.ts` de produção**
  dentro do Node 24 (type-stripping nativo), troca só o import do `esm.sh` por um stub, injeta um
  global `Deno` e mocka `fetch` + supabase-js. Confiável, e tem guarda contra shim silencioso
  (`if (shimmed.includes("esm.sh")) throw`). **Reusar esse harness para sondar a edge sob review**:
  copiar o arquivo, trocar os fixtures, e provar o achado rodando o código de produção em vez de
  argumentar por leitura. Peguei 4 achados da 4.0 assim (starvation por corte antes do dedup,
  `locked_at` preso no 500 e no 401, `next_poll_at` não reagendado).
- **Rodar a suíte `.test.sql` de novo, sempre.** A 4.0 declarava 31/31 e estava em 30/31: a
  migration foi editada 19 min depois do teste e nunca re-rodada. Comparar mtimes de `*.sql` ×
  `*.test.sql` é um cheiro barato.
- **Padrão adotado na 4.0 e que vale cobrar das próximas suítes:** terminar **sempre** com
  `raise exception 'RESULTADO: %/% PASS. %'` carregando o placar. O `execute_sql` do MCP **não**
  devolve `raise notice`, então sem isso ninguém enxerga o número — foi exatamente assim que a 4.0
  relatou um placar que não tinha visto. Bônus: o `raise` reverte o bloco inteiro, então a suíte
  fica auto-limpante por construção. Se o placar não apareceu, a suíte não rodou.
- **A sonda vale mais que a leitura, nos dois sentidos.** Use o harness para provar o achado E para
  verificar a correção. Na 2ª rodada da 4.0 as 8 sondas confirmaram 6 correções reais e acharam 2
  problemas novos que a leitura do diff não mostraria (teto sem descontar `stored`; fail-open em
  `cacheStillValid`). Guarde o script: só mudam os fixtures.
- Lacuna recorrente nas suítes SQL: caminhos **concorrentes** e chamadas da RPC vindas de um
  chamador futuro (a suíte testa o que a edge de hoje faz, não o contrato completo).

## Bookkeeping das tasks

Os `N_task.md` costumam vir com os checkboxes de "Testes da tarefa" desmarcados mesmo depois dos
testes rodarem, e com critérios de sucesso que divergem do código (ex.: 403 × 401 no gate). Sempre
conferir critério × implementação antes de tratar como bug — às vezes o errado é a spec.
