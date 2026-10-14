# Tarefa 8.0: Alertas do motor para os passos novos (janela de manutenção 2)

## Visão geral

Acrescentar duas condições ao detector do motor, com uma linha por chave (#89):
- `li_engage_error:<conta>`: 30% ou mais de falha, com pelo menos 5 tentativas em 2 h, sem contar no-op (#87, #93);
- `li_comment_uncertain:<conta>`: comentário sem reconciliar há mais de 1 h.

O detector é um `union all` único, então a mudança reescreve a função inteira a partir do corpo vivo. Em 2026-09-14
eram 14 condições, com espelho em `motor/ob_engine_alerts_campanha_parada.sql`. A regressão completa dos alertas só
roda sem rotina ativa (#60), daí a segunda janela de manutenção.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`supabase-postgres-best-practices`** — reescrita da função e consultas agregadas por janela de tempo.
- **`supabase`** — `apply_migration`, `execute_sql` e logs da edge `ob-engine-alert`.
- **`outbound-campaigns:motor-outbound-base`** — pipeline de alertas e runbook.
</skills>

<requirements>
**Detector**
- Reescrever a partir do corpo vivo do dia. As condições existentes ficam idênticas, provado por md5 normalizado de cada
  ramo contra o espelho atual.
- A taxa de falha sai dos eventos append-only em `ob_activities` (`li_engage_failed` contra os eventos de concluído),
  não do ledger, que é reescrito na retentativa (#87).
- O no-op fica de fora exatamente como a edge o classifica (#93).
- **A taxa segue a decisão 4 de `tasks.md`.** Conta como falha o `li_engage_failed` fora do no-op **e** o evento de
  adiamento por "conta recusou" (429, 401/403, 422 desconhecido), que a 4.0 grava porque `requeue` não gera
  `li_engage_failed`. Sem esse evento o alerta ficaria cego justamente para o limite. Falha do post e
  `account_unavailable` ficam fora: o post apagado não diz nada da conta, e a conta caída já tem alerta próprio (#93).
- **422 de `type` desconhecido abre na primeira ocorrência** (decisão 5), sem os limiares de 5 tentativas e 30%, e o
  embed traz status, `type` e o corpo truncado. É o único jeito de alguém enxergar um `type` novo.
- `li_comment_uncertain` abre por conta e recupera quando o comentário é reconciliado.
- Errar para menos (#85): os limiares da spec, sem afrouxar.
- **Levado do review da 6.0 (m7), a confirmar ao planejar esta tarefa:** uma terceira condição, `li_comment_watch`, para
  as falhas do acompanhamento das respostas, que hoje não chegam a ninguém (o cron fica `succeeded` mesmo com
  `ok:false`, e o 502 da `watch` só aparece em `net._http_response`). Quatro sinais, todos das tabelas atuais:
  - resposta `502` da ação `watch` em `net._http_response`;
  - `ob_li_comment_watch` devolvendo `secret_ausente` ou `secret_lookup_failed` (precisa de rastro: hoje é só `raise
    warning`);
  - aviso pendente (resposta registrada, `reply_notified_at` nulo, sem `aviso_abandonado`) há mais de 1 h;
  - agenda encerrada como `sem_leitura_provada` (`payload.watch_encerrado`, contrato #151).

**Pipeline**
- Abrir, não repetir e recuperar pelo que já existe: `ob_alert_state`, cron jobid 38 e edge `ob-engine-alert`.
- Nenhum cron novo e nenhuma edge nova. Se o embed precisar de rótulo para as condições novas, a mudança na
  `ob-engine-alert` entra aqui, com a suíte dela.

**Janela de manutenção**
- Mesmo procedimento e mesma autorização da 3.0.
- Reconferir no dia quais rotinas estão `active`. Em 2026-09-14 eram duas, até 2026-10-02; depois dessa data pode não
  haver o que pausar.

**Documentação**
- `ALERTAS-MOTOR-RUNBOOK.md` atualizado com o número de condições, o que fazer em cada alerta novo e a parada de
  emergência dos passos: pausar a campanha, zerar `daily_comment_cap` da conta, `cron.unschedule('ob_li_comment_watch')`,
  e nunca desligar a chave de campanha no ar.
- O snapshot novo passa a ser o espelho vivo do detector, e o `INDEX.md` e o runbook apontam para ele.
</requirements>

## Subtarefas

- [x] 8.1 Reler o corpo vivo do `ob_engine_alerts` e registrar o md5 de cada ramo.
- [x] 8.2 Escrever as duas condições e a função reescrita. *(viraram **quatro** — ver "Escopo", abaixo)*
- [x] 8.3 Suíte das condições novas. Pode rodar antes da janela, se filtrar só as chaves sintéticas.
- [x] 8.4 Pedir a autorização, abrir a janela e aplicar a migration.
- [x] 8.5 Regressão completa a partir dos arquivos.
- [x] 8.6 Religar as rotinas e fechar a janela.
- [x] 8.7 Runbook, snapshot, `INDEX.md` e contratos.

## Resultado (2026-09-21)

**Escopo: quatro condições, não duas.** As duas da spec, mais as duas lacunas que estavam registradas como
pendência e a Karime decidiu no dia:
- **m7 do review da 6.0** → condição 17, `li_comment_watch`. A premissa foi **confirmada no banco**: o
  `ob_li_comment_watch` devolve `{ok:false, motivo:'secret_ausente'}` e só faz `raise warning`, e o
  `cron.job_run_details` marca `succeeded` do mesmo jeito — a falha não chegava a ninguém.
- **decisão 10, opção (a)** → condição 18, `li_engage_sem_progresso`.
- **decisão 11** → manter como está (opção (a)); nada mudou no código.

| # | Chave | Abre quando |
|---|---|---|
| 15 | `li_engage_error:<conta>` | ≥30% de falha com ≥5 tentativas em 2 h; 4xx de `type` novo abre na **1ª** |
| 16 | `li_comment_uncertain:<conta>` | comentário sem reconciliar há >1 h (âncora `payload.incerto_desde`) |
| 17 | `li_comment_watch:<conta>` | leitura das respostas parada — **4 sinais** |
| 18 | `li_engage_sem_progresso:<campanha>` | matrícula em curtir/comentar sem NENHUMA linha há >3 h |

**Migration `032`, patch âncora-aborta.** Em vez de redigitar as 14 condições anteriores, a migration lê o
`prosrc` vivo, confere o md5, recorta o `;` terminador e anexa os ramos novos — com quatro guardas que
abortam sem mudar nada. As anteriores ficam byte a byte iguais **por construção**.
`b1671827…` → `b8a9f22c…` (18 ramos). Prova reversa (asserção 04, calculada do corpo vivo): recortar os
ramos 15-18 e devolver o `;` volta a `b1671827…`.

**Testes.** `032` **45/45**, rodada pelo envelope que hasheia o que executa: md5 `de420a94…` e 31.478 bytes,
iguais ao corpo `$suite$` do arquivo (#90, #110). Regressão: `campanha_parada` **14/14**, `012` **60/60**,
`016` **10/10**, `014` **45/45**. ⚠️ `012` e `014` foram enviadas **sem as linhas de comentário** (não
couberam inteiras numa chamada) — registrado no README como ressalva de método, não como equivalência.

**Janela 15:07:08 → 15:21:31 UTC (14 min 23 s)**, autorizada pela Karime. As duas rotinas voltaram `active`
com a **mesma assinatura** (`50c33a9e…`, `cd8f13c4…`), as mesmas contas, os mesmos alvos e as **mesmas
reações** (102 e 87): nada saiu na janela e nada se perdeu.

**Prova em produção.** O cron 38 rodou às **15:15 já com as 18 condições** e devolveu **o mesmo conjunto de
alertas abertos** — 4 chaves, todas com `opened_at` anterior à janela. Nenhum alerta foi aberto nem
recuperado pela troca do detector.

**Inerte até a piloto:** chave `li_engagement_steps` `false` nas 32 campanhas e `ob_li_engagements` vazio.

**Contratos #163–#168** em `../../README.md`.

## Review: aprovado com observações, tratado no mesmo dia (migration `033`)

O `task-reviewer` achou **1 crítico e 2 major**, todos reais. **Conferi no banco as duas afirmações que
sustentavam os achados antes de mexer em qualquer coisa** — em especial o corpo vivo de
`ob_li_lock_engagement_day`, que de fato põe `reserved_count = v_cap` (o teto cheio).

| # | O defeito | Por que importava | Correção |
|---|---|---|---|
| **C1** | A 18 abria no instante em que a matrícula **chegava** ao passo. Depois de `convite → espera 3 dias → comentar`, o último evento dela já nasce com 3 dias e ainda não há linha (o `prepare` é assíncrono) | 🔴 no Discord dizendo "parada há 72h" com diagnóstico afirmativo e **errado**, mandando conferir a chave do OpenRouter para uma matrícula que chegou há segundos. Subir o limiar **não** resolvia | a âncora passou a ser o **relógio da campanha**: "há quanto tempo esta campanha não grava nada no registro" |
| **M1** | A recusa (429/401/403) era quase invisível: a trava do dia garante **no máximo 1 evento por (conta, ação) por dia**, então o limiar de 5 tentativas nunca era alcançado | O alerta ficava cego **justamente para o limite**, que é a razão de ele existir (#87, #164) | **recusa abre na 1ª ocorrência**, como o `type` novo já fazia |
| **M2** | A taxa misturava visita/curtida/comentário numa conta só; com tetos 30/15/8 a visita domina o denominador | 12 visitas boas + 3 de 5 comentários falhando = 17,6% → **não abria**, com a cota de comentário queimada em texto reprovado | **taxa por (conta, ação)**; a chave segue por conta (#89) |

**A `033` vai além da `032` no método:** ela **recorta** a faixa 1-14 e a faixa 16+17 do corpo vivo e reescreve
só os dois ramos com defeito, com quatro guardas que abortam sem mudar nada — inclusive o md5 da faixa 16+17
(`651633b9…`). `b8a9f22c…` → `684c0890…`. Suíte `033` **50/50** (supersede a da `032`), com regressão explícita
do C1 (asserção 40), do M1 (14-15), do M2 (16-17) e do limite documentado (38).

⚠️ **Ressalva de método, sem suavizar:** o texto que rodou difere do arquivo salvo em **linhas de comentário**
(47 bytes) dentro do bloco da condição 18. O SQL executável é o mesmo e o placar é 50/50, mas esta suíte **não
tem a prova byte-a-byte que a `032` tem**. Quem rodar de novo deve rodar o arquivo e registrar o md5 que sair.

⚠️ **Limite deliberado da 18, agora explícito:** campanha que **nunca** gravou uma linha (quebrada desde o minuto
zero) não abre por aqui — aparece com o registro vazio no resumo de ativação e no status. Num canal 🔴 preferi
errar para menos (#85) a abrir em toda campanha recém-ativada. **Vale reconfirmar com a Karime na piloto.**

**A lição de método:** recomendei a decisão 10a como "sai só das tabelas atuais e não mexe na cadência". Era
verdade para a *consulta*, mas **o dado necessário não existia** — `ob_enrollments` não guarda quando a matrícula
entrou no passo. Antes de recomendar a opção "que não mexe em nada", conferir se a âncora que ela precisa existe.

**Dois achados que valem para quem mexer nisso depois:**
- `li_comment_uncertain` **não pode** ancorar em `updated_at`: o `reconcile_miss` reescreve a linha a cada
  busca, então o relógio reiniciaria justamente nas linhas retentadas e o alerta nunca abriria.
- `li_comment_watch` precisou de **dois** sinais: `watch_dispatched` avança a agenda no disparo (#151), então
  um 502 **nunca deixa a checagem vencida** — sem "3+ despachos com ZERO leitura provada" o alerta seria cego
  para "roda mas nada volta", que é metade do buraco m7.

## Detalhes de implementação

Ver `techspec.md` § "Monitoramento e observabilidade" (Alertas e Parada de emergência) e § "Ordem de construção"
(item 8). O espelho vivo atual é `../../../motor/ob_engine_alerts_campanha_parada.sql`. O molde das condições `eng_*`,
que erram para menos e leem o append-only, é `../../012_ob_eng_alerts.sql` (#85, #87). **Não reproduzir o SQL aqui.**

## Critérios de sucesso

- Cada condição nova abre no limiar e não abaixo dele, não repete e recupera.
- Conta desconectada ou post apagado (no-op) não abre `li_engage_error`.
- Limite (429) adiado, e não gravado como `failed`, abre `li_engage_error` no limiar; um único 422 de `type`
  desconhecido abre na hora.
- As 14 condições anteriores ficam idênticas por md5.
- Regressão de alertas verde a partir dos arquivos, e rotinas religadas com o mesmo resumo de antes.

## Testes da tarefa

- [ ] **Testes unitários** (banco) — limiares de `li_engage_error` (4 × 5 tentativas; 29% × 30%) e de
  `li_comment_uncertain` (59 × 61 min); no-op excluído; formato da chave e uma linha por chave (#89); md5 dos ramos
  anteriores.
- [ ] **Testes de integração**
  - detector e `ob_engine_alert_reconcile()` sobre eventos gerados com o payload real da edge, usando os corpos da suíte
    Node da 4.0 (#93);
  - ciclo abrir → não repetir → recuperar com o webhook mockado, reexecutando `../../ob-engine-alert.unit.test.mjs`;
  - na janela, a partir dos arquivos: `../../012_ob_eng_alerts.test.sql`, `../../014_e2e_engajamento.test.sql`,
    `../../016_ob_eng_funcoes_blindagem.test.sql`, `../../../motor/ob_engine_alerts_campanha_parada.test.sql` e as
    asserções de `campaign_stale`/`campaign_starved` da 5.0.
- [ ] **Testes E2E** — não se aplica.

## Arquivos relevantes

- `techspec.md` § "Monitoramento e observabilidade" e § "Ordem de construção".
- `../../../motor/ob_engine_alerts_campanha_parada.sql` e `.test.sql` — detector vivo e sua suíte.
- `../../012_ob_eng_alerts.sql` e `.test.sql` — condições `eng_*` do v1.
- `../../../fase2/ob-engine-alert.index.ts` e `../../ob-engine-alert.unit.test.mjs` — edge do pipeline.
- `../../../fase2/ALERTAS-MOTOR-RUNBOOK.md` — runbook a atualizar.
- `../../README.md` — contratos #60, #85, #87, #89 e #93.
- **A criar:** `../../0NN_ob_engine_alerts_li_engage.sql` e `.test.sql`.
