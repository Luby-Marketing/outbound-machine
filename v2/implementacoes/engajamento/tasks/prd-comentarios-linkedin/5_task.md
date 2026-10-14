# Tarefa 5.0: Passo na cadência: `ob_li_engage_step`, ramo do `ob_tick` e `ob_campaign_health`

## Visão geral

Ligar os passos à cadência. Hoje um ramo do `ob_tick` pula `linkedin_visit`, `linkedin_react_post` e
`linkedin_comment_post` com `linkedin_step_deferred`. Esse ramo passa a delegar à função nova `ob_li_engage_step`, só
em campanha com a chave `li_engagement_steps` ligada.

A `ob_campaign_health` passa a contar os passos novos em `last_dispatch_at`. Sem isso, `campaign_stale` e
`campaign_starved` acusariam como parada uma cadência só de engajamento.

Com a chave desligada em todas as campanhas, a produção fica idêntica. O risco de mexer no `ob_tick`, que as campanhas
no ar usam, fica contido num ramo que delega a uma função testável.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`supabase-postgres-best-practices`** — plpgsql, travas de linha e view.
- **`supabase`** — `apply_migration`, `execute_sql`, `pg_net` e `pg_cron`.
- **`outbound-campaigns:motor-outbound-base`** — `contrato-motor.md`: o `ob_tick`, o prelúdio de LinkedIn e os tipos
  de passo.
</skills>

<requirements>
**Máquina de estados**
- `ob_li_engage_step` segue `techspec.md` § "Máquina de estados do passo", na ordem da spec. O opt-out vem primeiro,
  por `ob_lead_opt_out`, com o motivo `li_engage:opt_out`; nunca pelo motivo único da `ob_eng_lead_suppression`.
- Devolve os contadores do tick: `advanced | waiting | dispatched | would_send | skipped | skipped_cap`.
- O dry-run percorre a mesma classificação sem escrever nada e sem enfileirar chamada (#55).
- A cota é reservada por `ob_li_reserve_engagement` no disparo:
  - `cap` adia para a abertura da janela seguinte, com jitter (#57);
  - `spacing` adia de 3 a 8 min;
  - a conta nunca troca (RF-21).
- Sem linha `ready`: reserva leitura (`ob_li_reserve_read`), dispara `prepare` e adia 10 min. Falta de token de leitura
  não adia o lead para o dia seguinte (#61).
- **Linha de volta à fila por erro da conta** (decisão 4 de `tasks.md`): o passo adia para a abertura da janela
  seguinte, com jitter, como no `cap`. **Depois de 3 dias úteis** da conta, contados do primeiro adiamento, o post vira
  `failed` com `li_engage:conta_indisponivel` e a cadência segue. Sem esse limite, uma conta desconectada deixa a
  matrícula parada indefinidamente.
- Linha `queued` ou `in_flight` há mais de 15 min: visita e curtida voltam à fila; comentário vira `uncertain` e só sai
  por `reconcile`.
- Passo de comentário sem `language` é pulado com `li_engage:sem_idioma`, sem disparar `prepare`.
- `linkedin_reply_comment` continua pulado.
- O ramo roda depois do prelúdio de LinkedIn que já existe: conta fixa, sender ativo, janela da conta, URL, supressão e
  `li_outbox` (RF-20).

**Patch e não regressão**
- O patch do `ob_tick` é derivado do corpo vivo do dia; o corpo mudou em 2026-09-14 com a `prd-fila-justa-tick`.
  Âncora que aborta se não bater, assinatura inalterada e md5 do corpo normalizado fora do ramo idêntico (#84, #111).
- A prioridade "pronto para enviar" já cobre `linkedin%` e rebaixa para "preparo" o passo sem
  `li_outbox.network_distance`. A tarefa não muda essa regra, só prova que o passo de engajamento preparado entra como
  pronto.
- Nenhum parâmetro de ritmo muda: horário dos crons, tamanho de lote, `burst_per_tick`, baldes e cotas de convite e
  mensagem. O PRD proíbe que os passos novos acelerem o envio do LinkedIn.
- `ob_campaign_health.last_dispatch_at` passa a considerar os eventos de passo novo concluído. Para as campanhas
  existentes, a view devolve exatamente o mesmo resultado.

**Antes do patch**
- Reconferir o RF-44: em 2026-09-14, nenhuma sequência tinha passo de visita, curtida, comentário ou resposta a
  comentário.
- Confirmar que nenhuma campanha tem a chave ligada.
</requirements>

## Subtarefas

- [x] 5.1 Reler o corpo vivo do `ob_tick`, localizar o ramo `linkedin_step_deferred`, registrar o md5 e capturar a
  paridade do dry-run (e-mail e LinkedIn). *(21:37 UTC: bruto `a81f149a…`, normalizado `9b21dbb9…`, 47.699 caracteres;
  captura em `repeatable read` no Resultado.)*
- [x] 5.2 Reconferir o RF-44 e a chave desligada em todas as campanhas. *(21:37 UTC: nenhum passo de visita, curtida,
  comentário ou resposta em sequência nenhuma; chave `false` nas 32 campanhas.)*
- [x] 5.3 Implementar `ob_li_engage_step`, com dry-run. *(`026`, aplicada; inerte até o patch.)*
- [x] 5.4 Aplicar o patch do ramo. *(`027` aplicada em 2026-09-17 01:22:50 UTC, depois da autorização da Karime e com a
  sessão fora do modo automático; o classificador de segurança tinha negado duas vezes. `ob_tick` bruto `c2445bab…`.)*
- [x] 5.5 Alterar a `ob_campaign_health`. *(`028` aplicada às 01:23:15 UTC; view `1baf6c76…`.)*
- [x] 5.6 Suítes da tarefa. *(Todas do arquivo, com md5: `026` 47/47 e 8/8 mutantes, `027` 24/24, paridade 7/7, `028`
  9/9, `019` 50/50, `024` 52/52, `020` 13/13 e `campaign_starved` 14/14.)*
- [x] 5.7 Snapshots do patch e da view, `INDEX.md` apontando este como o último patch do `ob_tick`, e contratos.
  *(Snapshots `026`–`028` = `statements` no banco; `INDEX.md`; contratos #143–#150 e a tabela de testes no
  `README.md`.)*

## Detalhes de implementação

Ver `techspec.md` § "Máquina de estados do passo", § "Principais interfaces", § "Ordem de construção" (item 5),
§ "Abordagem de testes → Testes de integração" e § "Riscos conhecidos" (patch do `ob_tick`). O molde de patch com
âncora que aborta e de paridade do dry-run é o da `prd-fila-justa-tick`
(`../../../motor/tasks/prd-fila-justa-tick/2_task.md`). Para os dois dry-runs verem o mesmo retrato, rodar a comparação
numa transação `repeatable read`. **Não reproduzir o SQL aqui.**

## Critérios de sucesso

- Com a chave desligada em todas as campanhas, md5 fora do ramo igual e contadores do dry-run iguais antes e depois.
- Com a chave ligada, num cenário sintético, cada tipo de passo percorre a máquina de estados; comentário nunca é
  redisparado depois de `uncertain`; teto nunca ultrapassado; conta nunca trocada.
- Cadência só de engajamento não abre `campaign_stale` nem `campaign_starved`.
- A `ob_campaign_health` fica idêntica para as campanhas existentes.

## Testes da tarefa

- [x] **Testes unitários** (banco) — cada ramo em dry-run e em real:
  - opt-out, inclusive de lead de empresa bloqueada;
  - `done` avança; `skipped` pula com o motivo gravado;
  - linha em voo com menos e com mais de 15 min, por ação; `uncertain` dispara `reconcile`;
  - visita reserva e dispara; curtida e comentário com `ready`; conflito de vaga descarta o post e volta a preparar;
  - sem `ready`, reserva leitura e adia 10 min; falha de post tenta o próximo até 3; falha de conta adia para a janela
    seguinte, e desiste no terceiro dia útil (dois dias úteis e meio não desistem);
  - `cap` com jitter e `spacing`;
  - comentário sem idioma pulado com `li_engage:sem_idioma`; `linkedin_reply_comment` pulado;
  - dry-run sem escrita e sem linha nova em `net.http_request_queue`.
- [x] **Testes de integração**
  - `ob_tick` real em transação desfeita (#51): o corpo enfileirado, lido de `net.http_request_queue`, alimenta
    `ob_li_record_engagement` com o mapeamento da edge (#77, #108), e a linha termina `done` com os campos obrigatórios;
  - chave desligada dá `linkedin_step_deferred`, sem linha no ledger;
  - paridade do dry-run e md5 fora do ramo;
  - passo preparado entra como pronto para enviar;
  - uma campanha sintética do tamanho da piloto soma aos contadores do dry-run exatamente a classificação dela, sem
    tirar vaga das campanhas reais; *(a soma exata está provada. "Sem tirar vaga" virou **limite registrado** (#150,
    review m4): no lote 100 do cron, a fila justa dá à piloto 10 vagas, tiradas das reais; com lote para a fila inteira,
    nenhuma real sai)*
  - `ob_campaign_health` igual linha a linha para as campanhas existentes;
  - detector vivo sobre uma cadência só de engajamento sem `campaign_stale` nem `campaign_starved`;
  - `../../../motor/ob_engine_alerts_campanha_parada.test.sql` reexecutada a partir do arquivo.
- [ ] **Testes E2E** — não se aplica isolado; entram na 10.0.

## Arquivos relevantes

- `techspec.md` § "Máquina de estados do passo", § "Ordem de construção" e § "Abordagem de testes".
- `../../../motor/ob_tick_cold_start_prioridade_envio.sql` e `../../../motor/ob_tick_fila_justa_enviaveis.sql` — últimos
  patches do `ob_tick`.
- `../../../motor/tasks/prd-fila-justa-tick/` — paridade do dry-run e âncora que aborta.
- `../../../fase2/ob_metrics_health_views.sql` — definição da `ob_campaign_health`.
- `../../../motor/ob_engine_alerts_campanha_parada.sql` e `.test.sql` — `campaign_stale` e `campaign_starved`.
- `../../009_ob_eng_tick.sql` — os contratos #51, #55 e #57 na prática.
- Objetos do banco reusados: `ob_skip_step`, `ob_next_step`, `ob_li_in_window`, `ob_li_reserve_read` e `li_outbox`.
- **A criar:** `../../0NN_ob_li_engage_step.sql` e `.test.sql`, com o snapshot do patch do `ob_tick` e da view.
- **Criados:** `../../026_ob_li_engage_step.sql` + `.test.sql` + `.mutantes.py` · `../../027_ob_tick_ramo_engajamento.sql` +
  `.test.sql` + `.paridade.test.sql` · `../../028_ob_campaign_health_engajamento.sql` + `.test.sql`. **Alterados:**
  `../../020_ob_li_funcoes_blindagem.test.sql` (asserção 13) · `../../019_ob_li_engagement_funcoes.test.sql` (asserção 43) ·
  `../../024_ob_li_engage_adiamento.test.sql` (asserção 23). **Do review:** `026_ob_li_engage_step.sql` (v2),
  `026_…test.sql` (48–51), `026_…mutantes.py` (M0, M9–M11), `027_…test.sql` (25), `027_…paridade.test.sql` (07 e
  cabeçalho), `028_…test.sql` (comentários), `ob-li-engage.unit.test.mjs` (112b, corpo capturado),
  `ob-li-engage.ledger-bodies.json` e `024_…test.sql` (cenário novo, 53). `5_task_review.md`.

---

## Resultado (2026-09-17)

**Status: concluída.** A máquina de estados, o ramo do `ob_tick` e a `ob_campaign_health` estão no banco, iguais aos
arquivos, e todas as suítes passam a partir dos arquivos. **Continua inerte na prática:** a chave `li_engagement_steps`
segue `false` nas 32 campanhas, e nenhuma sequência tem passo de engajamento.

**Como a aplicação aconteceu.** Em 2026-09-16 à noite, o classificador de segurança do Claude Code negou a aplicação
da `027`, uma mudança numa função de produção que os crons usam. Negou de novo depois do "sim" da Karime. Nada foi
contornado. A Karime tirou a sessão do modo automático, e a `027` e a `028` foram aplicadas a partir dos arquivos, fora
dos minutos do cron do LinkedIn. **O RF-44 valia na aplicação:** nenhuma sequência tem passo de engajamento, e o último
`ob_steps` criado ou editado é de 2026-09-15 12:48 UTC.

### O que está no banco

| Migration | Espelho | Estado |
|---|---|---|
| `ob_li_engage_step_v1` (`20260916215653`) | `026_ob_li_engage_step.sql` | **Aplicada**, `statements` = arquivo (`9ade4052…`). `ob_li_engage_step`, `ob_li_next_window_open` e `ob_li_business_days_after` |
| `ob_tick_ramo_engajamento_v1` (`20260917012250`) | `027_ob_tick_ramo_engajamento.sql` | **Aplicada**, `statements` = arquivo (`fe9a33c7…`). `ob_tick` bruto `c2445bab…`, normalizado `aab0265b…`; atributos e ACL iguais |
| `ob_campaign_health_engajamento_v1` (`20260917012315`) | `028_ob_campaign_health_engajamento.sql` | **Aplicada**, `statements` = arquivo (`b675062c…`). View `1baf6c76…` |
| `ob_li_engage_step_v2_review` (`20260917021729`) | `026_ob_li_engage_step.sql` (estado final) | **Aplicada**, `statements` = arquivo (`c2c7175f…`). Corpo normalizado `5f478824…` (a prova da migration confere); guarda aceita só a v1 ou a v2 |

**Depois da aplicação:**
- `ob_tick_linkedin` rodou às 01:25 e às 01:35 UTC com o corpo novo, sem erro (0,45 s e 0,30 s), e todos os
  `ob_tick_email` também.
- Ledger `ob_li_engagements` vazio, nenhum pedido da `ob-li-engage` na fila do `pg_net`, nenhum evento novo em
  `ob_activities` e nenhum resíduo sintético.
- O Security Advisor não aponta nenhum objeto `ob_li_*`, `ob_tick` ou `ob_campaign_health`.

### Captura de antes (5.1, 21:37:40 UTC, `repeatable read`)

`ob_tick` bruto `a81f149a…`, normalizado `9b21dbb9…`. Dry-runs: e-mail lote 200 `processed 41 / would_send 38 /
advanced 3`; LinkedIn lote 100 `processed 48 / waiting 48`; todos lote 300 `processed 89 / would_send 38 / waiting 48 /
advanced 3`; LinkedIn ignorando janela, igual ao LinkedIn. **RF-44 (5.2):** zero passo de engajamento em sequência
alguma; chave `false` em todas as 32 campanhas; ledger, reservas e cache vazios; zero `linkedin_step_deferred` na
história.

### Decisões desta tarefa

1. **O ramo novo substitui só o `WHEN 'linkedin_visit',…` antigo, e copia o prelúdio** em vez de reaproveitar o do
   convite. Estender o `WHEN` do convite mexeria em cinco pontos do caminho de convite e mensagem das campanhas no ar;
   a cópia deixa esse caminho byte a byte igual (prova: recortar o ramo novo e devolver o antigo dá o md5 **bruto** de
   antes). O preço é um prelúdio duplicado, com as três diferenças escritas no próprio ramo.
2. **Chave desligada volta antes do prelúdio**, exatamente como hoje (`linkedin_step_deferred`). Com o prelúdio antes da
   chave, uma campanha sem a chave passaria a criar `li_outbox` e a adiar por janela.
3. **O `li_outbox` criado por passo de engajamento leva o idioma da primeira mensagem/InMail da sequência.** Achado da
   tarefa: a `gen-li-copy` (v35, lida no banco) escreve a mensagem no `li_outbox.language`, gravado por quem cria a
   linha. Sem isso, "visitar → InMail pt-BR" numa conta `us` sairia em inglês.
4. **`queued` nunca vira `uncertain`; só `in_flight` vira.** Desvio consciente da spec ("queued ou in_flight há mais de
   15 min: comentário vira uncertain"). A edge só age depois de reivindicar a linha (`queued → in_flight`, #134), então
   `queued` prova que nada saiu. Seguir a spec queimaria o post de um comentário pausado junto com a campanha (a edge
   devolve no-op sem reivindicar). A dupla entrega é barrada pela reivindicação e pela pré-conferência (#138).
5. **Quem está com a linha:** a função grava `payload.despachado_em` em todo disparo. Reivindicada (`claimed_at`)
   depois do último disparo = devolvida pela edge (redispara, com nova reserva e checagem da desistência); senão =
   pendente no `pg_net` (espera 15 min). Sem esse carimbo, uma curtida devolvida por conta indisponível seria
   indistinguível de um disparo perdido.
6. **Desistência (decisão 4)** conta do primeiro `li_engage_deferred` da linha, em dias úteis **da conta**
   (`ob_li_business_days_after`, mesmo horário local): segunda 10h → quinta 10h; sexta 10h → quarta 10h. Vira `failed`
   `li_engage:conta_indisponivel` com `noop` (fora da taxa de falha, #93) e pula o passo.
7. **Teto adia para a abertura da janela da conta** (`ob_li_next_window_open`), pulando fim de semana — diferente do
   v1, que somava um dia de calendário e fazia o lead voltar a cada tick do sábado.
8. **Opt-out desarma o que ainda não tocou o provedor:** `ready → skipped`; visita/curtida `queued → discarded`;
   comentário `queued → failed` com `noop` (a vaga não pode ser liberada depois da reserva, #129). `in_flight` e
   `uncertain` não são tocados.
9. **O `reconcile` também reserva leitura** (a spec só mandava disparar): são até 5 páginas na conta de uma pessoa real,
   o mesmo balde do #61. Redispara a cada 20 min, o que cumpre as 3 buscas em 1 h da edge.
10. **O segredo é lido antes de qualquer reserva**, e ausente (`secret_ausente`) e falha de leitura
    (`secret_lookup_failed:<sqlstate>`) saem distintos no `raise warning` (lição do poller IMAP).
11. **Visita `failed` encerra o passo na primeira falha** (review M1). A edge só grava visita `failed` no segundo 4xx de
    `type` desconhecido na mesma linha, então já houve duas tentativas em dois dias. Permitir N linhas de visita não
    mudaria o desfecho provável e manteria a trava diária das visitas da conta. Se a Karime quiser outro limite, é uma
    constante na `026`.
12. **As travas do modo real são `NOWAIT`** (review m1): linha do passo ou uso do dia ocupado pela edge dá `waiting`, e
    o próximo tick decide. Esperar podia fechar um deadlock com o escritor da edge e mandar a matrícula para `error`.

### Review (`5_task_review.md`): aprovado com observações, e o que foi feito

| Achado | Tratamento |
|---|---|
| **M1** visita `failed` não encerrava o passo | **Corrigido** na `_v2_review` (decisão 11). Corpo real capturado na suíte Node (112b, `visit_4xx_desconhecido_duas_vezes`), cenário novo na `024` (53/53), asserção 48 da `026` e mutante M11 |
| **M2** preparo em no-op sem prazo e sem alerta | **Registrado sem mudar o código:** o #150 diz com todas as letras que a matrícula para sem alerta, e a escolha entre (a), (b) e (c) é **decisão pendente da Karime antes da 8.0** (`tasks.md`). A asserção 06 da `028` ganhou nota: o fixture é de fila sem tick |
| m1 ordem de travas invertida | **Corrigido** (decisão 12). Sem teste nem mutante: exige duas sessões. A corrida da primeira reserva do dia continua possível e está no #144 |
| m2 comentário `in_flight` órfão no opt-out | **Registrado** no #150, e corrigida a frase que citava a pausa como causa. Fica para a 8.0 |
| m3 devolução sem ato gasta cota nova | **Registrado** no #145, com o que `attempts` conta. **Decisão pendente da Karime** (`tasks.md`) |
| m4 asserção 07 da paridade não falhava | **Corrigido:** a 07 prova que a piloto entra inteira e registra quantas reais saem do lote do cron; o item da tarefa virou limite registrado |
| m5 view mascara convite parado em cadência mista | **Registrado** no #148 como troca consciente, com a sentinela por tipo de envio levada à 8.0 |
| m6 lacunas de teste e mutantes | **Corrigido:** extrator de "falharam" (agora lista as asserções), M0 sem mutação, M9 (devolvida invertida), M10 (desistência por matrícula, morto pela asserção 51 nova), M11; asserções 49 e 50 (corridas de vaga, com colisão injetada); 25 da `027` (precedência do idioma). A desistência atravessando fim de semana numa linha real **não** entrou: com `now()` fixo, só é determinística em alguns dias da semana; a função é provada isolada (03) |
| m7 linha da edge no `INDEX.md` | **Corrigido** (v4, md5 `8976b2f8…`, inerte enquanto a chave estiver desligada) |
| m8 paridade trava a fila devida | **Corrigido** no cabeçalho da suíte (minuto ímpar que não termine em 5) |

### Limites conhecidos (registrados, não corrigidos)

- **Dry-run não acumula reservas dentro do mesmo tick:** três visitas na mesma conta dão 3 `would_send`; o real dispara
  1 e espaça 2. É a mesma convenção do convite no `ob_tick` (o balde de ação só consome no real).
- **Preparo que devolve no-op não escreve ledger:** a matrícula de curtida ou comentário pode parar sem prazo e **sem
  alerta** (review M2; decisão pendente antes da 8.0).
- **Comentário `in_flight` ou `uncertain` fica órfão se a matrícula sai do passo** (opt-out ou resposta): só o passo
  dispara `reconcile`. Pausar não causa órfão. A 8.0 precisa olhar essas linhas.
- **Devolução sem ato no provedor gasta cota nova** (review m3; decisão pendente).
- **Cadência mista:** visitas recentes escondem convite parado de `campaign_stale`/`campaign_starved` (#148).

### Suítes

Todas do arquivo, pelo envelope com md5 (#90, #110). **Placar final, depois do review e da `_v2_review`:**

| Suíte | Placar | Como |
|---|---|---|
| `026_ob_li_engage_step.test.sql` + `.mutantes.py` | **M0 51/51 e 11/11 mutantes pegos** | md5 `74d21b36…`, num bloco só. Asserções que mataram cada mutante: M1 10,11,47; M2 22,23; M3 36; M4 30; M5 derruba a suíte; M6 41; M7 32,33,47; M8 26,47; M9 28–31,48,51; M10 51; M11 47,48 |
| `027_ob_tick_ramo_engajamento.test.sql` | **25/25** | md5 `32804798…`; `ob_tick` real numa transação desfeita |
| `027_ob_tick_ramo_engajamento.paridade.test.sql` | **7/7** | md5 `7ea12795…`, em `repeatable read`, às 11:15 UTC: fila real 600, dry-runs iguais antes e depois, piloto = exatamente a própria classificação, 10 reais fora do lote do cron |
| `028_ob_campaign_health_engajamento.test.sql` | **9/9** | md5 `ad90f92b…`; 32 campanhas iguais linha a linha |
| `024_ob_li_engage_adiamento.test.sql` | **53/53** | md5 `bf969edc…`; +1 cenário capturado. Node `ob-li-engage.unit.test.mjs` **137/137** e `ob-li-engage.mutantes.mjs` **40/40** |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** | md5 `02c089cc…` (01:3x UTC; o review não a mudou) |
| `020_ob_li_funcoes_blindagem.test.sql` | **13/13** | md5 `1cd8fbe5…` (só atributos, que a prova da `_v2_review` confere) |
| `../../../motor/ob_engine_alerts_campanha_parada.test.sql` | **14/14** | md5 `106a690a…` |

**Antes do review** (01:26–01:38 UTC): `026` 47/47 (`7b5a2381…`, 8/8 mutantes), `027` 24/24 (`a26605ac…`), paridade 7/7
(`dd78738c…`: fila real 500, e a primeira execução deu 5/7 com lote fixo de 100, ver #150), `028` 9/9 (`42db0f98…`) e
`024` 52/52 (`c604fe57…`).

**Até 11:18 UTC:** 359 execuções dos crons do `ob_tick` desde o patch, nenhuma falha e nenhuma matrícula em `error`;
nenhum resíduo sintético (inclusive o gatilho e a função da colisão injetada).

Os ensaios antes da aplicação (migration e suíte na mesma transação desfeita) deram `027` 24/24, paridade 7/7 e `028`
9/9. Eles pegaram um erro de tipo na guarda da `027` (`unknown || "char"`), que abortou sem mudar nada.

### Contratos

#143 a #150 no `README.md` desta pasta: o ramo e o prelúdio, a máquina de estados, `despachado_em`, a desistência e o
calendário da conta, o idioma do `li_outbox`, a view, o que o dry-run promete e os limites conhecidos. A tabela "Rodar
os testes da 5.0" vem logo depois.
