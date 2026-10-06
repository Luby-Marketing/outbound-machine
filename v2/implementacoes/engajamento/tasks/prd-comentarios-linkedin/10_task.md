# Tarefa 10.0: E2E, go-live, piloto e publicação do plugin

## Visão geral

Fechar a feature em quatro passos, nesta ordem:
1. provar o sistema inteiro;
2. rodar o roteiro humano até o resumo do RF-42, sem "sim";
3. rodar a piloto do RF-45;
4. publicar o plugin 0.5.0, só se a piloto passar nos critérios (decisão de 2026-09-14).

A superfície é o terminal, então Playwright não se aplica. O E2E é a suíte de sistema no banco mais o roteiro do plugin.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`outbound-campaigns:criar-campanha-outbound`** e **`outbound-campaigns:status-campanha-outbound`** — carregadas do
  plugin local, com `claude --plugin-dir`.
- **`supabase`** — suítes, conferência arquivo = banco e consultas da piloto.
- **`verification-before-completion`** — cada critério de go-live com evidência.
</skills>

<requirements>
**Antes da piloto**
- **RF-44 no dia:** conferir todas as sequências em busca de `linkedin_visit`, `linkedin_react_post`,
  `linkedin_comment_post` e `linkedin_reply_comment` (nenhuma em 2026-09-14). Cada ocorrência exige decisão explícita,
  registrada.
- **Todas as suítes a partir dos arquivos**, depois da última edição:
  - as desta feature (2.0 a 9.0);
  - as do v1 afetadas (008–016), na janela de manutenção se houver rotina ativa.
- Arquivo = banco pelo md5 normalizado em toda função nova ou alterada (#111), e edge publicada = snapshot.
- **Suíte E2E de sistema**, em transação desfeita e costurada pelo corpo que o tick enfileira (#108):
  - campanha criada pausada → passos → chave → leads sintéticos com os casos de borda do PRD (sem publicações, nenhum
    post elegível, perfil não encontrado, conta no teto, opt-out, cliente ativo mantido na entrada);
  - ativar → ticks com relógio fixo → visita, curtida e comentário concluídos, pulados e `uncertain`;
  - resposta lida → status e métricas;
  - pausa interrompe só o futuro.
- **Roteiro humano** com o plugin local, por Karime Kumagai ou pelo time, até o resumo do RF-42 com exemplos reais,
  sem "sim".
- **`GO-LIVE-comentarios-linkedin.md`** no molde de `../../GO-LIVE.md`: checklist com evidência, forma da piloto, passo
  a passo, o que olhar no primeiro dia, critérios, parada de emergência e consultas das metas.

**Piloto (RF-45)**
- Campanha nova, criada pausada pela skill local. Nenhuma campanha no ar muda.
- Antes de baixar o teto, listar toda campanha que usa a conta escolhida e conferir o balde de leitura semeado (#94).
- `daily_comment_cap` da conta em 5, anotando o valor anterior.
- Resumo → "sim" explícito → ativar.
- Autorização explícita de Karime para baixar o teto, ativar a piloto e abrir e mergear o PR.

**Critérios para parar na hora**
- Aviso ou restrição do LinkedIn em qualquer conta.
- `li_engage_error` aberto.
- Comentário em post com impedimento duro, ou fora do RF-36.
- Ação acima do teto, ou fora da janela além da tolerância (#114).

**Critérios para seguir**
- Nenhum dos casos acima.
- 100% dos passos dentro do teto e da janela.
- 100% dos comentários aderentes ao RF-36, com o validador reaplicado sobre o `comment_text` de todas as linhas `done`.
- 100% de rastreabilidade e 0 passo novo em campanha anterior à feature.
- Taxa de resposta e aproveitamento da triagem medidos e registrados, para calibrar.

**Depois da piloto**
- Devolver o teto da conta só se os critérios passarem, e registrar o resultado no `README.md`.
- **Publicação:** só com os critérios aprovados e pedido explícito de Karime. PR com o plugin 0.5.0 e os docs; o merge é
  o go-live da skill (#113), e depois cada máquina atualiza o plugin. Antes do merge, conferir os tetos de todas as
  contas.
</requirements>

## Subtarefas

- [x] 10.1 Reconferir o RF-44 e a chave desligada em todas as campanhas.
- [x] 10.2 Reexecutar todas as suítes a partir dos arquivos e a conferência arquivo = banco.
  *(18 desta feature + 008–014 e 016 do v1 + as 6 Node, todas verdes do arquivo. A `015` fica registrada
  como **não executável**, com o motivo: exige conta `br` ativa, e as três estão `active=false` desde 11/09.
  Janela de manutenção 3: 19:52:04 → 20:05:43 UTC, autorizada pela Karime)*
- [x] 10.3 Escrever e rodar a suíte E2E de sistema. *(`035`, 48/48)*
- [ ] 10.4 Roteiro humano com o plugin local até o resumo, sem "sim".
- [x] 10.5 Escrever o `GO-LIVE-comentarios-linkedin.md`.
- [x] 10.6 Piloto: listar as campanhas da conta, baixar o teto, criar, resumo, "sim" e ativar.
  *(24/09: conta Karime Kumagai, teto 5, 4 perfis controlados, resumo do RF-42 com exemplos reais da prévia,
  "sim" explícito, ativada 22:50:32 UTC)*
- [~] 10.7 Acompanhar a piloto pelos critérios e decidir: seguir ou parar.
  *(nenhum critério de parada disparou; RF-36 auditado nos 2 textos publicados; triagem em 44,4%, dentro da
  meta. **Falta o que só o tempo dá:** taxa de resposta ao longo dos 14 dias, e a observação dos perfis no
  LinkedIn para "0 contas restringidas")*
- [ ] 10.8 Se seguir: PR e merge do plugin 0.5.0, com pedido explícito, e registro no `README.md`.

## Detalhes de implementação

Ver `techspec.md` § "Abordagem de testes → Testes E2E", § "Ordem de construção" (item 10) e § "Monitoramento e
observabilidade" (parada de emergência). Os moldes são a 10.0 do v1 (`../prd-engajamento-linkedin/10_task.md`), a suíte
`../../014_e2e_engajamento.test.sql` e o `../../GO-LIVE.md`. **Não reproduzir a implementação aqui.**

## Critérios de sucesso

- E2E verde; todas as suítes verdes a partir dos arquivos, ou registradas como não executáveis com o motivo; arquivo =
  banco.
- O roteiro humano chega ao resumo com exemplos reais e para sem "sim".
- A piloto só é ativada depois do "sim" e fica dentro dos critérios para seguir, ou é parada com o motivo registrado.
- O plugin só é publicado depois da piloto aprovada.

## Testes da tarefa

- [ ] **Testes unitários** — não se aplica isolado: reexecutar a partir dos arquivos as suítes Node das tarefas 4.0, 6.0,
  7.0 e 9.0.
- [ ] **Testes de integração** — todas as suítes de banco a partir dos arquivos, arquivo = banco e edge = snapshot.
- [ ] **Testes E2E** — suíte de sistema `../../0NN_e2e_passos_engajamento.test.sql`, roteiro humano até o resumo e piloto
  medida pelos critérios.

## Arquivos relevantes

- `techspec.md` § "Abordagem de testes", § "Ordem de construção" e § "Monitoramento e observabilidade".
- `../prd-engajamento-linkedin/10_task.md` — go-live do v1.
- `../../014_e2e_engajamento.test.sql` — molde da suíte E2E.
- `../../GO-LIVE.md` — molde do go-live e da piloto.
- `../../../smoke-tests.md` — roteiro de validação do motor.
- Todas as suítes e snapshots das tarefas 2.0 a 9.0.
- **A criar:** `../../0NN_e2e_passos_engajamento.test.sql` e `../../GO-LIVE-comentarios-linkedin.md`.

## Resultado parcial (2026-09-22) — 10.1, 10.3 e 10.5 fechadas; 10.2 quase

Nada foi publicado, nenhuma campanha mudou, nenhuma migration foi aplicada. A chave segue `false` nas 32
campanhas e o ledger, vazio.

**10.1 — RF-44 reconferido.** Zero ocorrências de `linkedin_visit`, `linkedin_react_post`,
`linkedin_comment_post` e `linkedin_reply_comment` em qualquer sequência; chave desligada em todas as 32
campanhas; `ob_li_engagements`, `ob_li_post_screenings` e `li_sender_engagement_usage` vazios; tetos 30/15/8
nas 13 contas.

**10.2 — regressão.** Todas rodadas **do arquivo salvo**, com o md5 do texto rodado conferido contra o `md5sum`
do disco e o placar lido de volta em `query_logs` (`%PLACAR%`, `%ARQUIVO md5%`). O quadro completo está em
`../../GO-LIVE-comentarios-linkedin.md` §1.2. Resumo: 18 suítes de banco desta feature, `008` (72/72) e `016`
(10/10) do v1, e 6 suítes Node — **todas verdes**, salvo os dois casos abaixo. Arquivo = banco nas 14 funções;
`ob_engine_alerts` bate **byte a byte** com o espelho vivo (`684c0890…`); `ob_tick` bate com os md5 do patch
`027`; edge `ob-li-engage` **v7 publicada = snapshot** (`cmp` byte a byte, 136.417 bytes, `2ddb879d…`).

**10.3 — E2E de sistema.** `../../035_e2e_passos_engajamento.test.sql`, **50/50**, do arquivo (`2abb0a4c…`,
56.224 bytes), zero resíduo. Costura montagem → recusas do trigger → carga → ativação → ticks com o `ob_tick`
**real** → visita, curtida e comentário até `done` → `uncertain` e reconciliação → leitura da resposta → pausa →
status e métricas, com os patches recortados de `ob-li-engage.ledger-bodies.json` (#77, #108).

**10.5 — `GO-LIVE-comentarios-linkedin.md`** escrito, no molde do `../../GO-LIVE.md`.

### Os três achados, e o que fazer com cada um

| # | Achado | Natureza | Encaminhamento |
|---|---|---|---|
| **A1** | **`ob_tick_linkedin` está em `*/2 * * * 1-5`**, não em `5,15,25,35,45,55`. Derivou em **18/09 às 20:32 UTC**, fora desta feature. Medido: volume diário igual (~55 convites), mas o mesmo volume passou a sair em **62–72 min** em vez de 210–490, e a maior rajada em 10 min foi de **5 para 13** | **produção**, não da 10.0. Foi a asserção 24 da `027` que pegou — ela estava certa, o banco é que divergiu | **RESOLVIDO (22/09): a Karime aceitou a cadência nova.** Atualizados o `CLAUDE.md` da raiz, o `INDEX.md`, o `contrato-motor.md` do plugin e a asserção 24 da `027`, que agora fixa `*/2` e volta a reprovar se mexerem. ⚠️ O review corrigiu a análise: pelo teto `max(espaçamento, período do cron)`, **visita (3,3×) e curtida (2×) aceleram**; só o comentário (freio de 15 min) fica igual. O volume diário não muda em nenhum — quem limita são os tetos 30/15/8 |
| **A2** | A suíte **`017` estava vermelha desde 16/09** (55/56): a asserção 28 esperava o `verdict_check`, mas a CHECK `family_class_check` que a `025` acrescentou **depois** dispara primeiro. Contrato #109 pela segunda vez | **teste**, não produto — provado no banco que `talvez+nao_avaliavel` → `verdict_check` | **corrigida**: família coerente com a classe do verdict. **56/56** |
| **A3** | A suíte **`032` não fecha mais** (40/44): fixa `md5(prosrc) = b8a9f22c…`, o corpo anterior ao review da 8.0. O vivo é `684c0890…`, e as condições 15 e 18 mudaram de propósito | **suíte superada**, não defeito | **não corrigir**: a `033` é a versão viva da mesma cobertura (50/50 contra o corpo atual). A `032` fica como registro histórico |

### Tratamento do review (mesmo dia)

`10_task_review.md`: **aprovado com observações — 0 críticos, 4 major, 13 minor**, todos em teste e documentação,
nenhum em produto. O revisor reconferiu todos os números do `GO-LIVE` e do relato contra o banco e os logs e
**não achou um que não se sustentasse**, e auditou as 6 rodadas da `035` uma a uma: nenhuma correção afrouxou
garantia — duas deixaram a asserção **mais forte**.

Os quatro major, todos corrigidos antes de qualquer gesto de piloto:

| # | Achado | Por que era real | O que ficou |
|---|---|---|---|
| **M-1** | A asserção 36 (RF-40) proibia três `event_type` que **não existem no motor** | `reply_received`, `email_replied` e `li_reply_received` não estão entre os 27 tipos de `ob_activities`; os reais são `enrollment_stopped_reply` e `reply_received_no_stop`. O `v_n = 0` era vacuamente verdadeiro, e essa é a **única** guarda do RF-40 no E2E | usa os nomes vivos |
| **M-2** | A asserção 45 dizia "teto lido da conta (não um número fixo)" e usava **30/15/8**, que é o trio de produção | se o status tivesse os tetos codificados, ela passaria igual | a conta sintética nasce com **23/11/6** |
| **M-3** | A asserção 35 (LGPD) **não podia falhar**: `row(v_row.*)::text` rende valores, não nomes de coluna | a promessa é sobre o **esquema**, e só o catálogo a estabelece | confere `information_schema.columns` |
| **M-4** | O `GO-LIVE` dizia que **a curtida não acelera** com a deriva do cron | o espaçamento é por (conta, ação) e `now()` é o relógio da transação: o teto de ritmo é `max(espaçamento, período do cron)`. Com 5 min < 10 min, a curtida **acelera 2×** — pela mesma conta que o doc usa para a visita | a §B3 ganhou a tabela das três ações, e diz que é ela que vai para o `CLAUDE.md` se a deriva for aceita |

Dos 13 minor, tratados: **M-5** (o mercado fechado era fixture morta → asserção **49**, a janela da conta),
**M-6** (faltava **curtida pulada** → asserção **50**), **M-7** (a 16 não podia falhar), **M-8** (a 10 não
provava que o bloqueio alcança a empresa → premissa com `is_blocked()` que aborta), **M-9** (a 30 aceitava
qualquer `23505` → fixa `uidx_ob_li_eng_comment_slot`), **M-10** (a 23 lê o idioma do próprio passo),
**M-11** (título da 37 honesto), **M-12** (exatidão nos `>=` deriváveis; os dois que sobraram ganharam a razão
escrita), **M-13** (a contagem de arquivo = banco, e o registro de que `ob_li_budget` e `ob_li_in_window` estão
**vivas sem espelho no repo**), **M-14** (cabeçalho de SUPERADA na `032` e linha no `CLAUDE.md` da feature),
**M-15** (§5.6 pelo `created_at`, que é o critério literal), **M-16** (números de §3.2), **M-17** (o cabeçalho da
`035` avisa que ela disputa linhas de produção).

A suíte foi de 48 para **50 asserções** e fechou **50/50** na rodada 8.

### A janela de manutenção 3 (22/09, 19:52:04 → 20:05:43 UTC — 13 min 39 s)

Autorizada pela Karime. As duas rotinas do v1 pausadas pela RPC `ob_eng_stop` (que grava o evento de ciclo de
vida) e religadas por `ob_eng_activate`. Voltaram com **assinatura de negócio idêntica** (`13bc7a22…` e
`8d186325…`), as mesmas contas (1 e 1), os mesmos alvos (363/368 e 361/370) e as **mesmas reações** (107 e 94).
**Nenhuma reação saiu na janela.** Placares: `009` 83/83, `010` 12/12, `011` 98/98, `012` 60/60, `013` 31/31,
`014` 45/45 — todos do arquivo, com o md5 conferido. A **`015` não é executável** e a recusa dela ficou
registrada literalmente.

⚠️ **Duas ressalvas de método, sem suavizar.** (a) A `012` e a `014` agora rodaram **byte a byte do arquivo**,
o que **fecha a ressalva registrada pela 8.0** (lá elas foram enviadas sem comentários porque não cabiam numa
chamada). (b) As duas frentes rodaram **em paralelo** dentro da janela, o que viola a regra "uma suíte de tick
por vez" — na prática não houve sobreposição (a `014` tomou o advisory lock sem recusar, e nenhuma suíte
reprovou), mas a regra não foi respeitada na janela como um todo, e fica anotado.

### A piloto do RF-45 — executada em 2026-09-24/25

**Autorizada pela Karime em 24/09.** Campanha `Piloto passos de engajamento - Karime - Set/26`
(`f0bc0147-442e-4b58-a307-d3ae7c09a7d6`), **ativada às 22:50:32 UTC** e **pausada às 11:35:38 UTC do dia 25**,
depois de as 4 matrículas chegarem ao fim sozinhas.

| Decisão | Valor |
|---|---|
| Perfil | **Karime Kumagai** (`WFlzk3F2QFi2V9_nfDJyLA`) — escolha dela: sendo a conta dela, **um comentário pode ser apagado à mão na hora**, que é a única mitigação real da irreversibilidade |
| Pessoas | **4 perfis controlados**, todos da Luby e todos também contas do motor: Marine Pimenta, Wagner Lopes, Maise Mandel, Rodrigo Gardin |
| Cadência | visita → curtida → comentário → fim, **sem espera entre os passos** |
| Idioma | **en-US** |
| Teto | `daily_comment_cap` 8 → **5** |
| Janela | mercado `br` aberto para 0–24h **só durante a piloto**, e revertido para 9h–18h seg–sex em 25/09 11:37:40 UTC |

**O que fica como está depois da piloto** (decisões da Karime em 2026-09-25, depois do QA):

| Pré-condição | Estado | Decisão |
|---|---|---|
| `li_senders.active` da conta Karime | **`true`** (era `false` antes da piloto) | **FICA `true`.** Ela é remetente de `IA Agêntica - BR - Daniel - Ago/26`, hoje `paused`, e **nenhuma matrícula viva** aponta para ela — então ligar a conta não ressuscitou nada. Se aquela campanha for reativada, ela passa a ser conta elegível: é isso que a decisão aceita |
| `daily_comment_cap` da conta Karime | **5** (o anterior era 8) | Fica em 5 enquanto a piloto está em acompanhamento. Devolver para 8 é decisão separada, depois que os 14 dias fecharem |
| Janela do mercado `br` | 9h–18h seg–sex | **Já revertida** em 25/09 11:37:40 UTC |

**O que saiu:** 4 visitas, 3 curtidas e **2 comentários publicados**.

| Post | Texto | Quando |
|---|---|---|
| Maise Mandel (o do Goldratt) | *"The Goldratt framing lands well here: automating upstream of the bottleneck just grows the queue in front of it."* | 24/09 23:54 |
| Wagner Lopes (`sfs2026`) | *"Drawing the sketch yourself first and then using AI to refine it shows a clear split between your creative input and the tool's polish."* | 24/09 23:38 |

O da Maise saiu **idêntico ao da prévia** — o texto aprovado é o que foi ao ar.

**Os critérios de parada: nenhum disparou.** Zero `li_engage_error`, zero `li_comment_uncertain`, nenhum
comentário em post com impedimento duro, nenhuma ação acima do teto (4/30 visitas, 3/15 curtidas, 3/5
comentários). ⚠️ O critério **da janela não vale nesta rodada**, porque ela foi aberta artificialmente — fica
para medir quando a piloto rodar em janela real.

**Auditoria do RF-36 reaplicada** sobre os dois textos publicados: 1 frase cada (135 e 112 caracteres), sem
URL, sem `@`, sem `#`, sem travessão, sem menção à Luby, sem quebra de linha. **Os dois passam.**

**As barreiras trabalharam:** 9 posts analisados, 4 aprovados — **aproveitamento da triagem de 44,4%**, dentro
da meta de 40–80% do PRD. Oito descartes (5 `tema_sensivel`, 1 `contexto_post`, 1 `nao_avaliavel` e **1
reprovado pelo juiz**) e dois passos pulados com motivo (comentário da Marine, curtida do Rodrigo).
**Taxa de resposta ainda 0%**, com 12 h de vida — o acompanhamento vai até 08–09/10 e já rodou 2 checagens
por comentário.

### O que a piloto ensinou, e que nenhum teste tinha mostrado

**180. A pré-conferência do RF-27 foi exercitada de verdade — e ela reescreve o texto do registro.** O passo de
comentário do Rodrigo caiu num post que **a conta da Karime já tinha comentado antes** (o post da Febraban,
`urn:li:activity:7498558229036331009`, o mesmo da curtida viva da 3.0 do v1). A edge achou o comentário,
gravou a linha `done` com o `comment_id` **dele**, `payload.achado_por = 'pre_conferencia'`, e **não publicou
nada** (o `posted: false` sai no corpo da resposta HTTP da edge, **não** no registro — ver BUG-04). Como o
texto encontrado diferia do que ia sair, ela **substituiu o `comment_text`
pelo texto que está de fato no ar** (`texto_divergente: true`) — para a lista de remoção do RF-41 não mentir.
Isso está certo, e tem uma consequência que **ninguém tinha percebido**: uma linha `done` **não significa que
esta campanha publicou**. Portanto a **auditoria do RF-36 e a taxa de resposta têm de excluir as linhas com
`payload.achado_por`**, senão medem texto que a feature não escreveu. Hoje
`metricas.taxa_de_resposta.leads_comentados` conta 3 quando só 2 receberam comentário desta campanha.

**181. `net._http_response` não é fonte de verdade sobre um passo — o ledger é.** Durante a piloto apareceu uma
resposta sem status (timeout de 5.000 ms) e eu a atribuí ao ramo de engajamento. **Estava errado:**
`ob_li_engage_step` chama a edge com `timeout_milliseconds = 120000` e `ob_li_comment_watch` com `150000`; 5.000
é o **default do `pg_net`**, então aquele pedido era de outro subsistema. `net._http_response` é global e mistura
todo o tráfego do motor. Quem diz se o passo deu certo é `ob_li_engagements`.

**182. O ritmo real é mais conservador que o configurado.** Com o cron em `*/2` e o espaçamento por (conta,
ação), as 4 visitas saíram em ~22 min (22:52, 23:00, 23:04, 23:14) em vez dos 3 min de espaçamento — porque
cada execução consegue no máximo **uma ação por conta e por tipo**, e a matrícula adiada volta com jitter. A
piloto inteira (4 pessoas × 3 passos) levou **~1h26**.

### O que falta, e por que não avancei

- **10.4:** o roteiro conversacional (`../../034_skill_passos_engajamento.roteiro.md`, 20 passos) é uma
  **conversa humana** com o plugin local (`claude --plugin-dir`), por uma pessoa. Não foi executado.
- **10.7, a parte que só o tempo fecha:** a **taxa de resposta** precisa dos 14 dias de acompanhamento, e
  "0 contas restringidas" **não tem consulta** — é observação dos perfis no LinkedIn.
- **10.8:** PR e merge do plugin 0.5.0, que exige pedido explícito.

### A piloto, decidida em 22/09

**O perfil é o da Karime Kumagai** (`WFlzk3F2QFi2V9_nfDJyLA`), escolhido por ela: sendo a conta dela, **um
comentário inadequado pode ser apagado à mão na hora**, o que é a única mitigação real da irreversibilidade.
Os leads serão **perfis controlados**, que ela vai enviar. Quatro pré-condições levantadas e ainda não
aplicadas:

| | Estado em 22/09 | O que precisa |
|---|---|---|
| `li_senders.active` | **`false`** | ir para `true`, senão o tick para a matrícula com `linkedin_sender_inactive` |
| `daily_comment_cap` | 8 | baixar para **5** (RF-45), anotando o 8 |
| mercado | **`br`** (as outras 9 contas ativas são `us`) | a janela passa a ser **9h–18h de São Paulo, seg–sex** |
| idioma do passo | — | explícito, e com conta `br` o natural é **pt-BR** |

Sem impedimento: balde de leitura em 16/20 com recarga de 1/min; **nenhuma matrícula viva** aponta para ela
(3 `completed`, 1 `error`), então ligar a conta não ressuscita nada; e a única rotina do v1 que a usa é a
`_eng3_real_36b_CURTIDA_VIVA_REMOVER_A_MAO`, pausada. **Risco conhecido:** a conta está sem uso no motor desde
agosto — se a sessão dela caiu na Unipile, a visita volta `account_unavailable`, que é no-op e não ato público.
