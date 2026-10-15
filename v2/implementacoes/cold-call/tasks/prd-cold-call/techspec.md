# Especificação técnica

## Resumo executivo

A skill `/cold-call` (v1) é uma **leitura formatada de uma view**. A régua ([`regra-cold-call-sinais-engajamento.md`](../../regra-cold-call-sinais-engajamento.md)) vira a view `ob_cold_call_queue` no Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`): uma linha por pessoa com abertura real nos últimos 30 dias, pontuada nas janelas de 7, 14 e 30 dias, com mercado, telefone limpo e duas colunas de nota (bloqueio e HubSpot). O telefone chega por um enriquecimento assíncrono à parte (cron diário → edge function → Apollo → webhook → `people.phones`). A skill é pura-prompt, mora no plugin `outbound-campaigns`, entrega CSV ou painel (artifact) só de consulta e escreve uma única coisa: o registro de cada lista entregue, que alimenta a marca novo/antigo.

Os esclarecimentos de 13/10/2026 com o dono **alteram o escopo do [PRD](prd.md)** e prevalecem sobre ele: (1) a v1 **só gera a lista** — `cold_call_log`, modo importar e botões de desfecho (RF-07 importar, RF-09 botões, RF-10, O3, D8, D9) vão para a fase 2; (2) a lista entrega **todas as faixas**, não só as acionáveis (≈296 pessoas hoje), e todas têm o telefone buscado; (3) as três janelas aparecem lado a lado; (4) a nota de HubSpot vem **só do espelho local**; (5) a skill é instalada pelo plugin; (6) quem não tem telefone aparece mesmo assim, com o campo em branco; (7) cada pessoa sai marcada como **nova ou antiga**, conforme já tenha saído numa lista anterior, com destaque para quem **subiu de faixa** desde a última entrega. Estão registrados no `prd.md` (revisão de 13/10) e em `contexto-e-decisoes.md` (D12 a D21).

## Arquitetura do sistema

### Visão dos componentes

| Componente | Tipo | Estado | Responsabilidade |
|---|---|---|---|
| `ob_cold_call_queue` | view | novo | Régua (3 janelas) + mercado + telefone + notas + novo/antigo. Única fonte de leitura da skill. |
| `ob_clean_phone(text)` | função SQL imutável | novo | Remove apóstrofo inicial e espaços (1.044 telefones em `people` vêm com `'`). |
| `ob_cold_call_deliveries` | tabela | novo | Registro das listas entregues: quem saiu, quando, em qual lote. Base da marca novo/antigo. |
| `ob_cold_call_register_delivery` | RPC (escrita) | novo | Grava a entrega de um lote. É a única escrita da skill. |
| `ob_cold_call_phone_enrich` | tabela | novo | Controle e cache do enriquecimento: uma linha por pessoa, estado da tentativa, correlação com o Apollo. |
| `ob_cold_call_enrich_candidates` | RPC (leitura) | novo | Quem da view está sem telefone e sem tentativa recente, em ordem de prioridade. |
| `ob_cold_call_phone_apply` | RPC (escrita) | novo | Grava o telefone recebido e fecha a tentativa. |
| `ob_enrich_apply` | RPC | **reutilizado, sem alteração** | Cria/acha `targets` → `people` e liga `ob_leads.people_id` (dedup, herança de DNC, nunca sobrescreve). |
| `ob-cold-call-enrich` | edge function | novo | Orquestra: religa sem custo, chama o Apollo, registra pendências. |
| `ob-cold-call-phone-webhook` | edge function | novo | Recebe os telefones do Apollo e chama `ob_cold_call_phone_apply`. |
| `ob_cold_call_enrich_daily` | pg_cron | novo | Dispara o enriquecimento todo dia útil (frequência confirmada pelo dono). |
| `skills/lista-cold-call/`, `commands/cold-call.md` | plugin `outbound-campaigns` | novo | A skill e o comando. `README.md` e `plugin.json` (0.5.0 → 0.6.0) modificados. A skill **não** se chama `cold-call`: skill e comando com o mesmo nome se sombreiam, e o gatilho em linguagem natural recebia o texto do comando no lugar do `SKILL.md` *(achado da tarefa 2.0)*. |

Não são tocados: a view legada `cold_call_queue`, o `ob_tick`, a régua e qualquer tabela `ob_*`.

```
ob_activities · li_outbox · ob_leads · ob_enrollments · ob_campaigns(+registry)
people.phones · block_company · espelho HubSpot
        └──────────────► ob_cold_call_queue ──► skill /cold-call ──► CSV | painel
                                ▲
cron ─► ob-cold-call-enrich ─► Apollo ─(assíncrono)─► ob-cold-call-phone-webhook ─► people.phones
skill ─(após o "sim")─► ob_cold_call_register_delivery ─► ob_cold_call_deliveries ─► view (novo/antigo)
```

A skill não chama o Apollo e só escreve o registro de entrega, por RPC e depois do "sim" do operador. O enriquecimento nunca lê nem altera a régua: só consome a view.

## Design de implementação

### Principais interfaces

```sql
-- Skill, leitura: uma única consulta, sempre com colunas explícitas
select … from ob_cold_call_queue
 where market = :mercado          -- opcional: 'br' | 'us'
 order by pts_30d desc, (status_lista = 'novo') desc, subiu_de_faixa desc, last_signal_at desc;

-- Skill, única escrita: depois do "sim" do operador
ob_cold_call_register_delivery(p_pks text[], p_batch text, p_formato text, p_por text,
                               p_dry_run boolean default true) returns jsonb

-- Enriquecimento (security definer, search_path = public, execute só para service_role)
ob_cold_call_enrich_candidates(p_limit int default 50, p_retry_days int default 90) returns jsonb
ob_cold_call_phone_apply(p_rows jsonb, p_dry_run boolean default true)             returns jsonb
ob_enrich_apply(p_rows jsonb, p_dry_run boolean default true)                      returns jsonb  -- existente
```

Contrato da skill: `/cold-call [br|us]` → resumo em português (pessoas por faixa × janela, por mercado, quantas novas, quantas subiram de faixa, quantas com telefone, quantas aguardando, quantas com nota) → pergunta **CSV ou painel** → entrega → pergunta se **registra a lista como entregue** (pede o nome de quem opera; nunca inventa). Sem o "sim", nada é gravado e a lista vale como prévia. Ela carrega `motor-outbound-base` primeiro e segue a regra de linguagem (esconde a máquina, mostra a decisão).

### Modelos de dados

**View `ob_cold_call_queue`** — uma linha por pessoa (`pk` = `people_id`, ou `ob_leads.id` se nulo).

| Coluna | Origem / regra |
|---|---|
| `pk`, `lead_id`, `people_id` | Unidade de contagem da régua §1. |
| `first_name`, `last_name`, `company`, `title`, `email`, `linkedin_url` | `ob_leads`. |
| `pts_7d`, `pts_14d`, `pts_30d` | Pontuação da régua §2 em cada janela, calculada em uma passada com agregados filtrados. `pts_7d` e `pts_14d` são **nulos** quando a pessoa não tem evento real naquela janela (a consulta da régua não a devolveria); zero é "teve evento e não pontuou". Para contar por faixa numa janela, filtrar `is not null`; para ordenar, `nulls last`. *(Definido na tarefa 1.0.)* |
| `faixa` | Derivada de `pts_30d` (as janelas são aninhadas, então é a maior): `ligar_urgente` · `ligar` · `aquecer` · `cadencia`. |
| `aberturas`, `dias`, `emails`, `clicou`, `aceitou_li` | Componentes da janela de 30 dias. |
| `motivo` | Texto legível montado dos componentes ("abriu 4× em 3 dias, 2 e-mails · clicou"). |
| `last_signal_at` | Último evento real. |
| `market`, `market_ambiguo` | `ob_campaign_registry.market`; fallback `ob_campaigns.timezone`. Com matrículas nos dois mercados, vale o do sinal mais recente e `market_ambiguo = true`. |
| `country` | `people.country`, quando houver. |
| `phone` | `ob_clean_phone(coalesce(people.phones, controle.phone))`. |
| `phone_status` | `ok` · `pendente` · `nao_encontrado` · `nao_tentado`. |
| `status_lista`, `primeira_entrega_em`, `ultima_entrega_em` | `novo` se a pessoa nunca saiu numa lista registrada; `antigo` caso contrário, com as datas da primeira e da última entrega. |
| `faixa_ultima_entrega`, `subiu_de_faixa` | Faixa com que a pessoa saiu na última lista. `subiu_de_faixa` é verdadeiro quando ela é `antigo` e a faixa atual é mais quente que aquela (comparação por faixa, não por ponto). |
| `nota_bloqueio` | Casamento canônico da lista de bloqueio: domínio do e-mail (certeza) ou, só para lead sem e-mail, nome normalizado (provável). Traz motivo e nível. |
| `nota_hubspot` | Espelho local: negócio aberto (`hubspot_contacts.email` → `hubspot_deal_contacts` → `hubspot_leads` com `closed_at_hubspot` nulo e não `ignored`), `bdr_handoff` por `people_id`, `meeting_requests` `booked` por e-mail. |
| `phone_dnc` | *(018)* Marca de não-ligar do número escolhido pela busca; nula quando não se sabe. |
| `company_domain`, `company_linkedin_url` | *(019, D35)* Site da empresa (só o domínio) e LinkedIn da empresa (URL), no fim da view. Campanha primeiro (`ob_leads.variables`), depois o cadastro da empresa (`targets`); o domínio cai, por último, para o do e-mail corporativo. *(020, D37: o domínio do e-mail corporativo passa para antes do cadastro, e o cadastro da empresa só preenche site e LinkedIn quando é a mesma empresa do lead — mesmo nome normalizado, ou site do cadastro igual ao domínio do lead ou do e-mail.)* *(D34, mesma migração: `title` e `linkedin_url` passam a usar o cadastro da pessoa quando o lead está vazio.)* |

Filtro de robô e exclusões são **exatamente** os da régua §3 e §7. Criada com `security_invoker = true` e sem `select` para `anon`/`authenticated` (carrega telefone).

**Tabela `ob_cold_call_phone_enrich`** — `pk` (PK), `lead_id`, `people_id`, `apollo_person_id`, `status` (`pending` · `found` · `not_found` · `no_match` · `error`), `attempted_at`, `resolved_at`, `attempts`, `credits_est`, `error_reason`, `phone` (reserva: só usada quando não foi possível criar `people`). RLS ligada, sem policies.

**Tabela `ob_cold_call_deliveries`** — `id`, `pk`, `lead_id`, `batch`, `delivered_at`, `market`, `formato`, `faixa`, `pts_30d`, `had_phone`, `delivered_by`. Única por (`pk`, `batch`); só inserção; RLS ligada, sem policies. A RPC lê faixa, pontos e telefone da própria view: a skill envia só os `pk` do lote.

*Notas da tarefa 1.0 (detalhe em `outbound_machine/v2/implementacoes/cold-call/README.md`):* o `pk` troca de `ob_leads.id` para `people_id` quando o enriquecimento cria a pessoa, então a view casa entregas e controle também por lead e por `people_id`, e a RPC aceita o `pk` antigo; o rótulo do lote (`batch`) tem de ser único por entrega; `phone_status` serve ao operador — a RPC de candidatos da 4.0 decide pela tabela de controle, não por essa coluna.

**CSV** — `cold-call-<mercado>-<AAAA-MM-DD>.csv`, UTF-8 com BOM, na pasta da sessão. Colunas: `status, primeira_entrega, subiu_de_faixa, faixa_anterior, faixa, pts_30d, pts_14d, pts_7d, nome, empresa, cargo, telefone, linkedin, email, mercado, pais, motivo, ultimo_sinal, atencao` (`status` é novo/antigo; `atencao` junta as duas notas; `telefone` pode vir em branco). *Desde a tarefa 6.0 (D35): mais `site_empresa` e `linkedin_empresa` no fim, 21 colunas. Desde a tarefa 7.0 (D40, D41): mais `setor_empresa` e `funcionarios_empresa` (em faixa) no fim, 23 colunas; colunas 36 e 37 da view, migração `021`.*

*Definido na tarefa 2.0 (detalhe em `skills/lista-cold-call/references/csv-cold-call.md`, no plugin):* `<mercado>` é `br`, `us` ou `geral`; o separador é **ponto e vírgula**, com aspas só no campo que contém `;` ou aspas (a máquina de quem opera está em pt-BR, e é `;` que o Excel em português abre direto — confirmado pelo dono, D22); as datas dentro da planilha saem em `DD/MM/AAAA`, horário de Brasília (D22); `pts_14d` e `pts_7d` nulos saem em branco; `atencao` leva também "mercado a confirmar" quando `market_ambiguo` é verdadeiro; texto que a planilha leria como fórmula ganha um apóstrofo. A **situação do telefone por pessoa** (`phone_status`) não tem coluna neste contrato, por decisão do dono (D23): aparece só como contagem no resumo. A consulta de leitura devolve as linhas do arquivo já montadas, mais uma impressão digital do arquivo e outra dos identificadores, que a skill confere antes de entregar e antes de registrar.

**Painel** — HTML estático gerado de `references/painel-template.html` com os dados embutidos; abas *Todos* (filtros BR/US, novos ou que subiram de faixa, só com telefone) e *Top 50* (`last_signal_at` desc); marca de novo/antigo com a data e destaque de quem subiu de faixa ("era aquecer"); telefone copiável; sem botões de desfecho e sem `capabilities`. Publicado como artifact privado; se o operador preferir não publicar, o mesmo HTML é entregue como arquivo local. *(Revisto por D29, em 14/10/2026: a skill não publica; o painel sai sempre como arquivo.)*

*Definido na tarefa 3.0 (detalhe em `skills/lista-cold-call/references/receitas-cold-call.md §5`, no plugin):* o painel não tem dados próprios. Ele recebe embutida a **planilha já conferida** (as mesmas 19 colunas — 21 desde a tarefa 6.0 —, inclusive o e-mail, que é por onde se procura a pessoa no HubSpot) e um cabeçalho de cinco linhas que a mesma leitura devolve: título, mercado, data, total e a ordem de recência da lista inteira — que depende da hora do sinal e por isso não sai da planilha, que só tem o dia. A leitura devolve uma terceira impressão digital, a do painel inteiro, e o script de montagem só grava a página se ela bater; a própria página confere o cabeçalho e o total e se recusa a mostrar uma lista incompleta. O modelo é um arquivo só para os dois destinos: inteiro, é o documento que abre do disco; a partir de uma marca, é o fragmento que a publicação espera. A página não carrega nada de fora (nem fonte), porque leva dado pessoal. Os filtros valem para as **duas abas** (D28, que revê o parágrafo acima): a *Top 50* são os 50 sinais mais recentes entre quem passa nos filtros (ou todos, se forem menos de 50). O painel mostra também o e-mail (D25). A pergunta de formato tem três respostas — planilha, painel como página privada, painel em arquivo — e publicar era escolha de quem opera (D26, D27). **Desde 14/10/2026 (D29) a skill não publica**: a pergunta é "planilha ou painel", os dois em arquivo na pasta da sessão, e o modelo perdeu a marca que separava a versão de publicar.

### Endpoints da API

- `POST /functions/v1/ob-cold-call-enrich` — header `x-ob-secret` (`OB_PUSH_SECRET`), falha fechada. Corpo: `{ "dry_run": true, "limit": 50, "max_credits": 450 }` (`dry_run` é `true` por padrão). Resposta: `candidatos`, `religados_sem_custo`, `enviados_apollo`, `sem_match`, `creditos.estimativa_maxima`, `parou_por`, `reinvocar` — mesmo vocabulário da `ob-enrich-leads`.
- `POST /functions/v1/ob-cold-call-phone-webhook/<token>` — `verify_jwt=false`; o Apollo não envia header próprio, então o segredo vai no caminho e é comparado a um secret da função (falha fechada). `202` gravado · `400` payload inválido · `401` token inválido. Reentrega é idempotente.

## Pontos de integração

- **Apollo** — `POST api/v1/people/bulk_match`, até 10 pessoas por chamada, em série. `reveal_phone_number=true` exige `webhook_url`: a resposta síncrona traz pessoa e empresa; os telefones chegam depois no webhook ([docs](https://docs.apollo.io/reference/bulk-people-enrichment)). Custo: 1 crédito por pessoa casada + 8 se vier celular; zero se nada for encontrado. Usa a credencial Apollo já configurada para a `ob-enrich-leads` (nome em `CREDENCIAIS.md` do `outbound_machine`). Erro: distinguir transitório (rede, 429 → tenta no próximo ciclo) de configuração (credencial ausente → `error` e alerta); nunca `catch` vazio.
- **Passos da `ob-cold-call-enrich`** — (1) candidatos por `pts_30d` desc, `last_signal_at` desc; (2) religar sem custo quem já existe em `people` por e-mail/LinkedIn normalizado (`ob_enrich_apply`, `status: reused`); (3) Apollo para o resto; (4) `ob_enrich_apply` com o retorno síncrono (`matched`/`no_match`); (5) registrar `pending` com `apollo_person_id`; (6) parar no teto de créditos (9 por pessoa, pior caso).
- **HubSpot** — nenhuma chamada: só tabelas-espelho já sincronizadas pelos crons `sync-hubspot-*`.
- **Lista de bloqueio** — leitura de `block_company` com `norm_domain`/`norm_name`. Não usar `is_blocked()` nem a coluna `name_norm` (erram o nível "provável" em silêncio — ver `bloqueio-empresas.md` §4).
- **Supabase MCP** — a skill usa `execute_sql`; schema por `apply_migration`; edges por `deploy_edge_function`.

## Abordagem de testes

Não há build nem runner (CLAUDE.md §3): teste é rodar contra o banco, em leitura ou em `dry_run`.

### Testes unitários

Asserções SQL, cada uma devolvendo zero linhas quando passa:

- **Equivalência com a régua**: para 7, 14 e 30, o conjunto de `pk` e os pontos da view são idênticos aos da consulta da régua §7.
- **Filtro de robô**: nenhuma pessoa entra só com eventos a menos de 5 minutos do envio ou com user agent `Mozilla/5.0`.
- **Exclusões**: nenhum `unsubscribed`, `hard_bounced`, `do_not_contact` ou matrícula respondida.
- `pk` único; `market` sempre `br` ou `us`; `faixa` coerente com `pts_30d`; `pts_7d ≤ pts_14d ≤ pts_30d`.
- `ob_clean_phone`: `'+55…` → `+55…`; vazio → nulo.
- `ob_cold_call_phone_apply` em `dry_run` com JSON de exemplo: não sobrescreve telefone existente; segunda aplicação não muda nada.
- `ob_cold_call_register_delivery`: em `dry_run` não grava; depois de gravar, as pessoas do lote passam a `antigo` com a data; repetir o mesmo lote não duplica. `subiu_de_faixa` só é verdadeiro para `antigo` com faixa atual mais quente que a da última entrega.
- Handlers das edges com dependências injetadas (padrão `apollo-visitor-webhook`): 401, 400, 202, reentrega.

### Testes de integração

- `ob-cold-call-enrich` em `dry_run`: zero créditos, contagens batem com `ob_cold_call_enrich_candidates`.
- Piloto real com **2 pessoas** (`limit: 2`, `max_credits: 18`), só após o "sim" do dono: `pending` → webhook → `found` → `phone_status = 'ok'` na view. O payload real do webhook fecha o parser.
- Webhook simulado: token errado, pessoa desconhecida, reentrega.

### Testes E2E

Rodar `/cold-call`, `/cold-call br` e `/cold-call us`, nos dois formatos, e conferir: totais iguais aos da view; ordenação; filtro de mercado; Top 50; tema claro/escuro; teclado; pessoas sem telefone aparecem; recusar o registro não grava nada e aceitar grava só o lote entregue. Playwright não se aplica a esta skill (CLAUDE.md §3) — a conferência do painel é manual, no navegador do app. *Executado na tarefa 5.0 (14/10): sete rodadas reais, mais uma depois do review, cobrindo os pares da matriz e o Brasil vazio; resultado em [`05_task.md`](05_task.md).*

## Sequenciamento do desenvolvimento

### Ordem de construção

1. **View + `ob_clean_phone`** — é a fundação e já valida a régua; nada depende de Apollo.
2. **Skill + comando no plugin** — já entrega as ≈296 pessoas, 40 delas com telefone. CSV primeiro, painel depois.
3. **Registro de entrega** — tabela, RPC, colunas novo/antigo na view e a pergunta final da skill.
4. **Tabela de controle + as duas RPCs de enriquecimento** — em `dry_run`.
5. **`ob-cold-call-phone-webhook`** — precisa existir antes da primeira chamada real.
6. **`ob-cold-call-enrich`** — `dry_run` → piloto de 2 pessoas → lote com teto.
7. **Cron** — só depois do piloto e de um "sim" explícito do dono (gasta créditos sozinho).
8. **Documentação** — snapshots em `outbound_machine/v2/implementacoes/cold-call/`, `INDEX.md`, README do plugin.

### Dependências técnicas

- Créditos Apollo: 23.910 disponíveis no ciclo de 10/10 a 10/11. Confirmar no piloto que o plano revela celular.
- `pg_cron`, `pg_net` e Vault já instalados; Postgres 17.6 (suporta `security_invoker`).
- Acesso de escrita ao repo `Luby-Marketing/outbound-machine`; Supabase MCP em quem opera a skill.
- Git: desde 14/10 o plano mora no repo `outbound-machine`, em `v2/implementacoes/cold-call/` (D33); commit é do dono.

## Monitoramento e observabilidade

O projeto não tem Prometheus nem Grafana; usa-se o que existe.

- **Métricas** por consulta em `ob_cold_call_phone_enrich`: pendentes há mais de 48 h, taxa de `found`, créditos estimados no ciclo, `error` por motivo. O resumo da skill mostra ao operador pessoas por faixa e mercado, % com telefone e quantas aguardam.
- **Execução**: `cron.job_run_details`, `net._http_response` e logs das edges.
- **Logs**: `info` por lote (contagens e ids), `warn` para transitório, `error` para configuração. Nunca registrar telefone, e-mail ou payload bruto.
- **Alerta** (opcional): pendentes > 48 h ou erro em dois ciclos seguidos, pelo canal já usado por `ob-engine-alert`.

## Considerações técnicas

### Principais decisões

1. **Uma view, três janelas.** Entra quem pontua em 30 dias; `pts_7d` e `pts_14d` são agregados filtrados. Descartado: três views ou função parametrizada (três leituras, três contratos).
2. **View comum, não materializada**, com meta de leitura < 3 s. A consulta da régua, como escrita, levou **7,8 s** (o planner parte de todos os envios). A view parte dos eventos da janela e busca o envio por `(enrollment_id, step_id)`. Se a meta não se sustentar: materializar com refresh horário. *Medido na tarefa 1.0 (13/10): 0,52 a 0,60 s em 12 leituras, com 300 pessoas e 40,6 mil matrículas. O plano que o Postgres escolhe parte das matrículas, não dos eventos, então o custo cresce com elas.*
3. **Telefone assíncrono com tabela de controle.** *Desvio de D5* (aprovado pelo dono, D18), que previa a coluna `phone_enrich_attempted_at`: 252 das ≈296 pessoas (85%) não têm `people` no momento da tentativa, o webhook precisa de correlação, e evita-se alterar a tabela compartilhada `people`. O telefone continua indo para `people.phones` (D5). Alternativa conforme: coluna em `people` — não cobre quem o Apollo não casa.
4. **Reusar `ob_enrich_apply`, não a edge `ob-enrich-leads`** (D5): a RPC já resolve empresa obrigatória, dedup e DNC.
5. **Todas as faixas com teto diário** (50 pessoas / 450 créditos por execução), priorizando a faixa mais quente. Pior caso: ≈2.300 créditos no primeiro ciclo, ≈2.660 por mês.
6. **Quem não tem telefone aparece mesmo assim**, com o campo em branco e o `phone_status` (revê O2): as faixas frias podem receber outra ação que não a ligação. O resumo diz quantos aguardam e quantos o Apollo não achou.
7. **Painel estático**: sem desfechos na v1, não precisa de persistência.
8. **Skill fina no plugin**: conhecimento comum fica em `motor-outbound-base`; nada de caminho relativo entre skills.
9. **Novo/antigo por registro de entrega**, não por tempo. Uma view não guarda o que mostrou; a skill registra o lote depois do "sim", por RPC com `dry_run`. É a única exceção ao "somente leitura" e a semente do `cold_call_log` da fase 2. O registro guarda a faixa da entrega, o que permite destacar o antigo que subiu de faixa. Descartado: job diário marcando "entrou há N dias" — não sabe se houve lista no meio.

### Riscos conhecidos

- **"Antigo" não é "ligado".** A marca diz que a pessoa já saiu numa lista, não que recebeu ligação; ela continua aparecendo enquanto pontuar na janela. E registrar uma lista que não chegou ao comercial marca todos como antigos — daí a confirmação; o rótulo do lote permite localizar e desfazer um registro indevido (operação manual).
- **Lista longa e fria.** 250 das ≈296 pessoas estão em 0–2 pontos. A ordenação por faixa é a única mitigação.
- **Efeito colateral de D10 em escala.** Criar `people` para ~250 pessoas/mês semeia todas na jornada legada (era ~30 quando D10 foi decidido). Reconfirmado pelo dono em 13/10: não travar.
- **Nota de HubSpot quase vazia.** O espelho tem 614 contatos e hoje não casa com ninguém da lista; ausência de nota não significa ausência de negócio. O resumo da skill diz isso. *Na tarefa 5.0 (14/10): 1 aviso em 293 pessoas, e é de um contato interno, não de prospect; o aviso fixo da skill e o README do plugin dizem que ele cobre pouco.*
- **A marca de não-ligar não cobre os telefones de hoje** *(tarefa 5.0)*. Ela só existe para números trazidos pela busca a partir da `017`; em 14/10, **nenhum** dos 107 telefones da fila a tem (os do lote de 14/10 vieram antes dela). "0 com telefone em lista de não-ligar" quer dizer "não se sabe", não "liberado": a skill passou a dizer isso no resumo, e o README do plugin também.
- **Cobertura e formato do Apollo.** Telefone pode não vir; o formato do webhook e a rota de consulta `webhook_result` precisam ser confirmados no piloto. *Resolvido em parte na tarefa 4.0: o plano revela celular, o formato do webhook fechou o leitor (um webhook por chamada de 10, segundos depois) e 46 de 50 voltaram no lote. Aberto: 4 não voltaram (D31) e a consulta `webhook_result` pede um identificador que só a execução agendada de 15/10 vai dizer se vem.*
- **Cópia da lista no histórico da sessão** *(achado da tarefa 5.0)*. A resposta da leitura é grande demais para a conversa, e o Claude Code a salva inteira no histórico da sessão de quem opera (`~/.claude/projects/…/tool-results/`). A skill apaga as cópias que ela mesma faz; sobre essa o texto não dizia nada, e as sessões reagiram de jeitos diferentes — duas a apagaram em silêncio, fora da área delas. Fica na máquina de quem opera — não sai dela —, mas é mais uma cópia com telefone e e-mail. **Tratado no review da 5.0:** a skill não mexe nela e avisa onde está (`COPIA-NO-HISTORICO`); apagar é escolha de quem opera. Mudar isso (por exemplo, oferecer apagar) é decisão do dono.
- **Publicação amarrada à 0.5.0** *(tarefa 5.0)*. A 0.6.0 foi escrita por cima da 0.5.0 do plugin, que ainda não está na `main`: o time só recebe `/cold-call` quando as duas forem publicadas, e só depois de `/plugin marketplace update` (a versão do `plugin.json` é o que dispara a atualização).
- **Leitura da fila lenta sob carga** *(tarefa 4.0)*: de ~1 s a ~13 s. A skill lê pelo MCP e não sente; quem lê pela API (PostgREST, corte de 8 s) precisa de tempo limite próprio, como a RPC de candidatos.
- **Exclusão por resposta é por matrícula**, como na régua: quem respondeu numa campanha e abriu em outra entraria. ~~Zero casos hoje.~~ *Um caso achado no review da 1.0: uma pessoa em `aquecer` que respondeu por outro registro de lead com o mesmo e-mail (contexto, item 10).* Mudar é alterar a régua — decisão do dono.
- **Latentes, sem impacto hoje:** três fontes de aceite de LinkedIn (`com_li = 0`); ~7 pessoas com mercado ambíguo *(0 em 14/10, tarefa 5.0)*.
- **A lista mostra o que a base tem, inclusive o que não é prospect** *(tarefa 5.0, 14/10)*: um contato interno da Luby está na fila (é o único aviso de HubSpot), e 10 pessoas dividem 3 telefones, cada um dentro de uma só empresa (cara de número de central). A skill não filtra nada disso, por desenho; quem liga decide.
- **Legal (não é parecer).** BR: legítimo interesse B2B pede avaliação documentada e respeito à oposição. EUA: ligação B2B é em geral fora do registro DNC, mas celular é o ponto sensível — discagem manual, 8h–21h locais. Lista com dado pessoal: nunca por link público.

### Conformidade com rules

A pasta `.claude/rules` não existe neste repositório (CLAUDE.md §6). Valem as convenções dos dois `CLAUDE.md`:

- Deste repo: régua intocada; a skill só escreve o registro de entrega; documentos em português; não commitar.
- Do `outbound_machine`: tudo pelo Supabase MCP; `dry_run` antes de mutar produção; segredos no Vault; edges `verify_jwt=false` com falha fechada; espelhar o que foi implantado no repo.

Pontos do template que não se aplicam: exemplo em Go (interfaces são SQL), Prometheus/Grafana e Playwright.

### Conformidade com skills

A pasta `.claude/skills` não existe neste repositório. Skills do ambiente que se aplicam na implementação:

- `outbound-campaigns:motor-outbound-base` — carregada primeiro; regra de linguagem.
- `outbound-campaigns:bloqueio-empresas` — regra de casamento da lista.
- `supabase` e `supabase-postgres-best-practices` — view, RLS, cron.
- `artifact-design` — painel.
- `skill-creator` — autoria do `SKILL.md`.

### Arquivos relevantes e dependentes

- Este repo: `regra-cold-call-sinais-engajamento.md`; `tasks/prd-cold-call/prd.md`; `tasks/prd-cold-call/contexto-e-decisoes.md`; `fluxo-cold-call-queue.md`.
- `outbound_machine/plugins/outbound-campaigns/`: `.claude-plugin/plugin.json`, `README.md`, `commands/`, `skills/motor-outbound-base/references/{bloqueio-empresas,enriquecimento-people,como-falar-com-usuario}.md`; criados na tarefa 2.0: `skills/lista-cold-call/SKILL.md`, `skills/lista-cold-call/references/{receitas,csv,mensagens}-cold-call.md`, `commands/cold-call.md`; criado na tarefa 3.0: `skills/lista-cold-call/references/painel-template.html`.
- Testes do painel, com dados fictícios: `tasks/prd-cold-call/03_testes/` (gerador, página de testes e como rodar).
- `outbound_machine/`: `CREDENCIAIS.md` (raiz), `v2/implementacoes/INDEX.md`, `v2/implementacoes/smoke-tests.md`; `v2/implementacoes/cold-call/` (SQL e edges implantadas, criada nas tarefas 1.0 e 4.0; o plano mora nela desde 14/10, D33).
- Banco: `ob_activities`, `ob_enrollments`, `ob_leads`, `ob_campaigns`, `ob_campaign_registry`, `li_outbox`, `people`, `targets`, `block_company`, `hubspot_contacts`, `hubspot_deal_contacts`, `hubspot_leads`, `bdr_handoff`, `meeting_requests`; RPC `ob_enrich_apply`; edges `ob-enrich-leads` e `apollo-visitor-webhook` (padrões de referência).
