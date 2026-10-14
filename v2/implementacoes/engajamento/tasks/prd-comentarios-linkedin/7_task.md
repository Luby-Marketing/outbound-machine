# Tarefa 7.0: Status, relatório e prévia de comentários

## Visão geral

Entregar o que o operador e o líder de growth enxergam:
- `ob_li_engagement_status(p_campaign_id, p_lead_id)`, que alimenta o status, o relatório e o resumo de ativação;
- a ação `preview` da edge, que mostra exemplos reais de comentário sobre publicações dos leads carregados, sem
  publicar (RF-42).

O status também é a lista de remoção manual do RF-41. Como o comentário é irreversível, é por essa lista que alguém o
apaga à mão, pela conta que comentou.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`supabase-postgres-best-practices`** — função de leitura agregada e `security definer`.
- **`supabase`** — `apply_migration`, `execute_sql` e `deploy_edge_function`.
- **`outbound-campaigns:status-campanha-outbound`** — o que o status já mostra de convite e mensagem.
- **`outbound-campaigns:motor-outbound-base`** — contrato do motor.
</skills>

<requirements>
**`ob_li_engagement_status`**
- Devolve, por campanha, ou por lead com `p_lead_id`:
  - volume por tipo de passo;
  - comentários publicados, com post, texto exato, conta que comentou e data;
  - passos pulados por motivo e descartes agrupados por família (RF-35);
  - respostas a comentários e `uncertain` pendentes;
  - uso de cota por conta e por tipo de ação, no dia da conta (RF-43).
- A skill de status junta esses dados com convite e mensagem (9.0).
- A lista vem completa por padrão (#73). A conta que comentou sai do ledger, não da conta atual da matrícula (#102).
- Comentário `uncertain` aparece separado, como "pode ter sido publicado", porque também pode precisar de remoção.
- Métricas do PRD com fórmula registrada em contrato:
  - taxa de resposta: leads com resposta ÷ leads comentados;
  - aproveitamento da triagem de comentário: aprovados ÷ posts analisados pela IA, sem os descartes gratuitos.
- Dados do resumo de ativação: passos novos da sequência, tetos e uso do dia das contas, e idioma de cada passo de
  comentário. O texto dos avisos (visita visível, modo privado, irreversível) é da skill.
- Campanha sem passo novo devolve zeros, sem erro.
- Blindagem: `security definer`, `search_path` fixo e EXECUTE só para `service_role` (#10, #117).

**Ação `preview`**
- Recebe `campaign_id` e `limit` ≤ 3 e tenta até 10 leads carregados.
- Usa o mesmo caminho da `prepare`: seleção, triagens, redação, validador e juiz.
- Funciona com a campanha pausada e nunca publica.
- Não escreve ledger nem veredito; a única escrita é a reserva de leitura.
- Com o balde de leitura vazio, devolve o que conseguiu e diz por quê, em vez de esperar: a conta é a mesma dos convites
  no ar.
- O exemplo é sempre um texto aprovado pelo validador e pelo juiz, no idioma do passo, com link e resumo curto do post,
  sem o texto do post.
</requirements>

## Subtarefas

- [x] 7.1 Fixar as chaves do retorno e as fórmulas das métricas em contrato. *(#158 e #159; a suíte confere cada
  chave no RETORNO, não no texto da função.)*
- [x] 7.2 Migration da `ob_li_engagement_status`. *(`031`, aplicada como `ob_li_engagement_status_v1` e, com o
  review, `_v2_review`; a prova de atributos, grants e md5 mora dentro da própria migration.)*
- [~] 7.3 Ação `preview` na edge, com testes; publicar e atualizar o snapshot. *(Escrita, testada (Node 182/182) e
  mutada (79/79); o snapshot local é o estado final. **Publicada em 21/09 pela CLI:** o `index.ts` passou a 136.417
  bytes e não cabe numa chamada de `deploy_edge_function` — nem pela sessão, nem por um subagente com teto maior
  (#162); a CLI, que lê do disco, resolveu. No ar está a v7, conferida por bytes.)*
- [x] 7.4 Suítes. *(`031` 37/37 do arquivo, `020` 15/15, Node 182/182, mutantes 79/79 — placares depois do review.)*
- [x] 7.5 `INDEX.md` e contratos. *(#158–#162 no `README.md`, `INDEX.md`, `CLAUDE.md` da pasta e a nota na
  `techspec.md`.)*

## Detalhes de implementação

Ver `techspec.md` § "Monitoramento e observabilidade" (métricas), § "Endpoints da API" (`preview`) e § "Principais
interfaces". O molde de status com lista completa e conta que agiu é a `ob_eng_status` do v1, em `../../011_ob_eng_ops.sql`
(#73, #102). **Não reproduzir a implementação aqui.**

## Critérios de sucesso

- Toda chave que a skill vai imprimir existe no retorno, conferida por chave (#107).
- A lista de remoção bate, linha a linha, com os comentários `done` do ledger, cada um com a conta que comentou.
- As métricas dão exatamente o valor esperado num cenário sintético com números conhecidos.
- A prévia nunca escreve além da reserva de leitura, nunca chama rota de escrita do LinkedIn e nunca mostra texto
  reprovado.

## Testes da tarefa

- [x] **Testes unitários** (banco) — chaves lidas do `jsonb_build_object` contra o contrato (#107); lista completa por
  padrão (#73); lista de remoção com conta, link, texto e data, inclusive depois de trocar a conta da matrícula;
  `uncertain` separado; descartes por família e pulados por motivo; uso de cota por conta e por tipo no fuso da conta;
  taxa de resposta e aproveitamento com números conhecidos; filtro por lead; campanha sem passo novo; grants.
- [x] **Testes unitários** (Node, suíte da `ob-li-engage`) — `limit` acima de 3 recusado; no máximo 10 leads tentados;
  nenhuma escrita além da reserva de leitura; nenhuma rota de escrita chamada; campanha pausada aceita; idioma do passo;
  balde vazio devolve resultado parcial com motivo; texto reprovado nunca vira exemplo.
- [~] **Testes de integração** — status sobre linhas escritas pelo caminho real, com os corpos da edge passando pelo
  `ob_li_record_engagement` (#77, #115): **feito** (a `031` inteira roda sobre esse registro, e os pulos saem da
  própria `ob_li_engage_step` em modo real). `preview` por HTTP na edge publicada (gate, campanha inexistente e
  campanha sem passo de comentário): **feito em produção (21/09)** — 401, 404 e 409, as duas últimas com
  `chamadas_externas` zero e sem resíduo no ledger.
- [ ] **Testes E2E** — a prévia real, sobre leads reais, roda no roteiro da 10.0.

## Arquivos relevantes

- `techspec.md` § "Monitoramento e observabilidade", § "Endpoints da API" e § "Principais interfaces".
- `../../011_ob_eng_ops.sql` e `../../011_ob_eng_ops.test.sql` — `ob_eng_status` do v1.
- `../../013_skill_engajamento.test.sql` — teste por chave (#107).
- `../../../../../plugins/outbound-campaigns/skills/status-campanha-outbound/SKILL.md` — o status atual de convite e
  mensagem.
- **A criar:** `../../0NN_ob_li_engagement_status.sql` e `.test.sql`; nova versão da edge e da suíte Node.

- **Criados:** `../../031_ob_li_engagement_status.sql` + `.test.sql`. **Alterados:**
  `../../edge-functions/ob-li-engage/index.ts` (ação `preview`, publicada na v7 em 21/09) ·
  `../../ob-li-engage.unit.test.mjs` (145–159 e 117c; guarda 182) · `../../ob-li-engage.mutantes.mjs` (14 da prévia) ·
  `../../020_ob_li_funcoes_blindagem.test.sql` (asserção 15) · `../../README.md` (#158–#162 e "Rodar os testes da
  7.0") · `../../../INDEX.md` · `../../CLAUDE.md` · `techspec.md` · `tasks.md`.

---

## Resultado (2026-09-17)

**Status: entregue no banco, testada e com o review tratado; a publicação da edge ficou pendente.** O status
(`ob_li_engagement_status`) está aplicado, provado do arquivo e blindado. A ação `preview` está escrita, testada e
mutada e **publicada na v7 em 21/09**: o `index.ts` passou a 136.417 bytes e não cabe numa chamada de
`deploy_edge_function` (#162), mas a CLI lê do disco e publicou. Publicado = arquivo, byte a byte — e o único chamador vivo da edge é
o cron da 6.0.

### O que está no ar

| Peça | Espelho | Estado |
|---|---|---|
| Migration `ob_li_engagement_status_v1` (`20260917172347`) | `031_ob_li_engagement_status.sql` (primeira versão) | Aplicada; substituída pela de baixo. `statements` = arquivo (`95b1a937…`, 29.259 bytes) |
| Migration `ob_li_engagement_status_v2_review` (`20260917200320`) | `031_ob_li_engagement_status.sql` | **Aplicada**, com o review. Difere do arquivo em 54 linhas de comentário/cabeçalho e **nenhuma de código**; corpo normalizado `85ac35fe…`, conferido pela prova dentro da migration e pela asserção 34 |
| Edge `ob-li-engage` | `edge-functions/ob-li-engage/index.ts` | **v7 no ar** (com `preview`, `2ddb879d…`, 136.417 bytes), publicada em 21/09 pela CLI e conferida byte a byte contra o arquivo. Republicar exige uma via que leia do disco (#162) |

### Decisões desta tarefa

1. **A lista de remoção é plana e sem limite** (#160). A `ob_eng_status` do v1 agrupa por lead e tem `p_lead_limit`;
   aqui não há limite nenhum e cada comentário é um item, porque o critério de sucesso é "bater linha a linha com o
   registro". `p_lead_id` continua existindo, para o pedido de apagar de um lead só.
2. **`uncertain` e `in_flight` ficam numa lista irmã**, `pode_ter_sido_publicado`, com o texto que teria saído. A
   spec pedia o `uncertain` separado; o `in_flight` entrou junto porque ele **também** pode estar no ar (é o órfão do
   #150), e quem vai apagar à mão precisa dos dois.
3. **"Analisado pela IA" é ter linha de comentário com `post_id`** (#159). Não há filtro por família: os descartes
   gratuitos não gravam linha nenhuma, então a fórmula não precisa saber quais são.
4. **Validador e juiz não contam como reprovação da triagem** (#159): o que eles reprovam passou na triagem, e a
   qualidade do texto é medida ao lado (`com_texto_aprovado`). Sem essa separação, calibrar o redator mexeria na
   métrica que mede o prompt de triagem.
5. **`cotas` e `resumo_ativacao` não filtram por lead** (#158): cota é da conta, global entre campanhas, e o resumo é
   da campanha. Filtrá-los daria um número menor e falso.
6. **A prévia é o preparo com as escritas travadas no ponto de I/O** (#161), e não uma cópia do fluxo: `prepare` e
   `preview` chamam a MESMA função de avaliação (`evaluateCandidates`), e o que muda é o `ctx.readOnly`. Os corpos
   capturados da edge não mudaram com a refatoração (testes 116/117), e é isso que prova que o preparo continua igual.
7. **Aprovação em cache faz a prévia triar de novo** (#161): o cache não guarda o resumo do post (#140), e o exemplo
   precisa dele. A triagem nova só aperta — se ela reprovar, não sai exemplo.
8. **A prévia não olha a janela comercial** (#161): ler perfil e posts não é ato público, e exigir janela impediria
   montar campanha fora do horário.

### Review (`7_task_review.md`): aprovado com observações, e o que foi feito

0 críticos, 2 major, 8 minor — e **nada alcançável no dia do review** (registro vazio, chave `false`, prévia ainda não
publicada). Tudo tratado no mesmo dia; a `031` foi reaplicada como **`ob_li_engagement_status_v2_review`** e a edge
ganhou as correções no arquivo — que é o que foi publicado na v7 em 21/09.

| Achado | Tratamento |
|---|---|
| **M1** o comentário devolvido à fila DEPOIS de a edge reivindicar a linha (429, 401/403, 4xx desconhecido, conta indisponível) ficava `queued`/`failed` com o texto e fora das duas listas — e podia parar ali para sempre (campanha pausada, opt-out, desistência de 3 dias úteis) | **Corrigido:** `pode_ter_sido_publicado` ganhou a situação **`devolvida_pela_conta`** (`queued`/`failed` com `payload.ultimo_adiamento`, o carimbo que só o adiamento por erro de conta grava) e a chave `motivo`. Fica de fora o que nunca foi reivindicado ou falhou antes do provedor. Cenário novo na suíte (L15, corpo real `comment_limite_429`) e asserções 16 e 37 |
| **M2** a prévia reusava o orçamento de 110 s dimensionado para 1 lead e podia morrer na parede de 150 s sem devolver nada, com até 10 reservas de leitura gastas | **Corrigido:** `PREVIEW_READ_WALL_MS` (120 s), no molde dos três tetos da `watch` — a página de posts só começa se couber inteira. Teste 157 da Node (com o relógio andando) e mutante próprio |
| **m1** o aproveitamento misturava a triagem do v1 com a de comentário, e é a de comentário que o PRD nomeia | **Corrigido:** `reprovados_na_triagem_do_v1` e `reprovados_na_triagem_de_comentario` ao lado do total. Asserção 26 |
| **m2** `passou_triagem` era `bool_or(not …)`: um motivo de descarte novo apagaria a reprovação | **Corrigido:** "reprovado" virou o positivo (`bool_or` do descarte de triagem), imune a motivo novo |
| **m3** `sem_balde_de_leitura` era `read_tokens is null`, que não é o que a reserva decide | **Corrigido:** virou `sem_leitura_agora`, com a fórmula do `ob_li_reserve_read` (saldo + recarga). A conta C da suíte tem saldo nulo e uma hora de recarga: a bandeira diz que ela lê, e a reserva concorda (asserção 24) |
| **m4** a varredura de 100 matrículas terminava como `leads_esgotados` | **Corrigido:** motivo próprio `matriculas_varridas` e a chave `matriculas_varridas` no corpo. Teste 158 e mutante |
| **m5** o #161 apresentava o `commentRowProblem` como segunda garantia | **Corrigido no contrato:** a garantia é o laço só devolver `ready` com validador e juiz aprovando; o `commentRowProblem` é defesa em profundidade, e já estava registrado como mutante equivalente |
| **m6** a quarta trava da prévia estava no chamador, não no sink | **Corrigido:** `if (ctx.readOnly) return;` no topo do `saveProfileIdentity`; o chamador voltou a ser só `if (sc.outbox)`. Teste 159 e o mutante apontando para a guarda nova |
| **m7** docs que o banco já não confirmava (a tabela de edges do `INDEX.md` dizia "snapshot = publicado") | **Corrigido:** a linha da tabela agora abre com o aviso de que o snapshot está à frente, com os dois md5 e o ponteiro para o #162; ponteiro também na seção da 6.0 do `README.md`, na `techspec.md` (duas linhas) e no `CLAUDE.md` da pasta |
| **m8** três afirmações do contrato sem asserção (comentário sumido com `sumiu_em`, aviso abandonado, `buscas` > 0) | **Corrigido:** asserções 35 (L03 com `comment_gone` pela ação `watch`), 36 (L16 com `reply_abandoned prazo`, o corpo que o cron manda) e a checagem de `buscas = 2` na 16 (duas `reconcile_miss` do corpo real) |

**O que o review conferiu e estava certo:** migration = arquivo; corpo vivo = arquivo; blindagem lida do catálogo;
os placares saídos do arquivo (achou nos logs do Postgres o `PLACAR 031 34/34` e a tentativa `33/34` de três minutos
antes); `usado` é mesmo o número da reserva, conferido contra o corpo vivo e por experimento; a refatoração do laço
não tem regressão, provada por `diff` contra a v6 publicada (o método mais forte que "os corpos capturados não
mudaram"); e parar antes de publicar a v7 foi a decisão certa.

### Suítes

Todas do arquivo, pelo envelope com md5 (#90, #110).

| Suíte | Placar | md5 |
|---|---|---|
| `031_ob_li_engagement_status.test.sql` | **37/37** | `25eccb55…` |
| `020_ob_li_funcoes_blindagem.test.sql` | **15/15** | `82016a86…` |
| `ob-li-engage.unit.test.mjs` | **182/182** | — |
| `ob-li-engage.mutantes.mjs` | **79/79 pegos** | — |

- **Fixture pelo produtor real (#77, #115):** as 23 linhas do cenário nascem dos corpos capturados da edge (13
  cenários do registro + 2 da `watch`), um lead por replay, com campanha, matrícula, passo, conta e publicação
  trocados pelo helper; os quatro passos pulados saem da própria `ob_li_engage_step` chamada em modo real. O teste
  117c da suíte Node prende que o recorte embutido na `031` é idêntico ao capturado. As duas exceções, rotuladas: o
  `reply_abandoned` (asserção 36) é o corpo que o **cron** manda, não a edge, e a `029` é quem o prova.
- **Duas vezes o cenário corrigiu a expectativa, e não o contrário.** No ensaio eu esperava 20 linhas, e são 21 — o
  opt-out da máquina grava o passo pulado no registro (família `opt_out`). Depois do review eu esperava `usado` 5 no
  comentário da conta A, e são 8 — o 429 do cenário novo aciona a trava do dia (#136), e é justamente por isso que
  `concluidos_hoje` existe ao lado.
- **`024` (53/53) e `029` (47/47) não foram reexecutadas:** a regeração dos corpos não mudou nenhum byte delas (md5
  `5d3a6e94…` e `1346d8c4…`, os mesmos da 6.0), e nenhuma das duas lê o status.
- **Security Advisor:** 8 apontamentos no projeto, todos pré-existentes; nenhum cita objeto `ob_li_*`.

### O que ficou pendente (e por quê)

- ~~**Publicar a edge v7**~~ — **feito em 21/09** (#162), pela CLI: `npx supabase functions deploy ob-li-engage
  --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt`, rodado no terminal pela Karime. Publicado = arquivo, byte a byte.
  O teto do `deploy_edge_function` continua valendo para quem mexer na edge de novo.
- ~~**Integração HTTP da `preview`**~~ — **feita em produção (21/09)**: 401 com segredo errado, 404 campanha
  inexistente, 409 campanha sem passo de comentário — as duas últimas com `chamadas_externas` zero e zero resíduo.
- **Prévia real sobre leads reais**: é o roteiro da 10.0, como o arquivo já previa.
