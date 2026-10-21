# Resumo das tarefas de implementação de Gerar campanha a partir das conexões de 1º grau

> **Base:** [`prd.md`](./prd.md) (RF-01…RF-34) e [`techspec.md`](./techspec.md), nesta pasta.
> **Alvo:** motor `ob_*` no Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`), as quatro edges novas (`ob-cx-list`,
> `ob-cx-enrich`, `ob-cx-ai`, `ob-cx-sheet`), o cron `ob_cx_enrich_poll` e o plugin `outbound-campaigns`.
> **Arquitetura:** Supabase-native, como o resto do motor ([`../../CLAUDE.md`](../../CLAUDE.md)): regra de negócio em
> plpgsql, edge como adaptador fino, skill como roteiro de conversa. Não é Clean Architecture.
> **Feito antes desta lista, e por isso fora dela:** a prova de premissa do **RF-33** (2026-10-13 — 811 conexões em 3
> páginas pela Unipile; perfil e empresa sem sessão pela Apify) e a **trava da copy fixa** do RF-21
> (`../../001_ob_copy_fixa_status.sql` + `../../003_ob_copy_fixa.test.sql`, aplicadas em 2026-10-14, 11 OK).

## Tarefas

- [x] 1.0 Esquema `ob_cx_*`, catálogo de ofertas e rodada (inerte) — [01_task.md](01_task.md) · ✅ 14/10, review tratado · ⏳ falta rodar `004…apagamento` no SQL Editor
- [x] 2.0 `ob-cx-list`: a rede de 1º grau em `ob_cx_network` — [02_task.md](02_task.md) · ✅ 14/10, review e re-verificação tratados ([02_task_review.md](02_task_review.md)) · sonda apagada
- [x] 3.0 `ob-cx-enrich`, `ob_cx_enrich_runs` e o cron de espera — [03_task.md](03_task.md) · ✅ 14–15/10 (review tratado em 15/10) · ⚠️ apagar a sonda `ob-cx-probe-apify` pelo painel (já desativada)
- [x] 4.0 `ob_cx_screen`: corte determinístico e supressões — [04_task.md](04_task.md) · ✅ 14–15/10, review tratado ([04_task_review.md](04_task_review.md)) · ⚠️ a Luby entrou no `block_company` (todo o motor); pendências da dona na `04_task.md`
- [x] 5.0 Revisão 1: `ob-cx-ai score`, `ob-cx-sheet` e `ob_cx_apply_review` — [05_task.md](05_task.md) · ✅ 15/10 · ✅ review com mudanças solicitadas, tratadas no mesmo dia ([05_task_review.md](05_task_review.md)) · rodadas de teste abortadas e `024b` aplicada pela dona · ⚠️ a meta dos 60% só se mede no piloto
- [x] 6.0 Revisão 2: cartão de voz e copy individual — [06_task.md](06_task.md) · ✅ 15/10 · cartão aprovado pela dona, a reescrita dela no Google Sheets voltou com os mesmos md5 · rodada de teste `685ec17e` em `revisao2` (entrada da 7.0) · review tratado (`025d`/`025e`, edges v7/v4)
- [x] 7.0 `ob_cx_build_campaign` e `ob_cx_status`: campanha pausada com a copy fixa — [07_task.md](07_task.md) · ✅ 15/10 · suítes `030` 26/26 e `006` 12/12 · campanha de teste `c02d8568…` **pausada** (nada enviado; **arquivada**, e a rodada `685ec17e` **abortada** com o "sim" da dona) · ✅ review com ressalvas tratado no mesmo dia ([07_task_review.md](07_task_review.md)): `031` (reconferência, sincronização do opt-out, bloqueio reconferido na carga) e o cron `ob_cx_sync_supressao` (`032`, com o "sim" dela), `030` 30/30
- [x] 8.0 Plugin 0.7.0: comando `/gerar-campanha-conexoes`, skill e docs — [08_task.md](08_task.md) · ✅ 16/10 · skill `campanha-conexoes` + receitas + mensagens, `ob_cx_activate` (`033`) e `ob_cx_nao_contatar` (`034`), base e docs acertados · suítes `035` 20/20, `036` 24/24 (27/27 mutantes), `006` 12/12 · ✅ review com ressalvas tratado no mesmo dia (`037`, [08_task_review.md](08_task_review.md)) · branch `feat/conexoes-plugin-0.7.0`, **sem push nem merge** (9.0)
- [x] 9.0 Piloto do RF-34, E2E byte a byte e go-live — [09_task.md](09_task.md) · ✅ 16–20/10 · piloto pela skill até a campanha pausada (`0ef9752f…`, **arquivada, nunca ativa — decisão da dona**) · prova do RF-21: 8/8 md5 no gerador + 1 envio real interno (Wagner) · metas medidas em [`PILOTO-conexoes.md`](../../PILOTO-conexoes.md) · ⚠️ go-live não feito; merge do plugin é gesto da dona

## Ordem e dependências

Segue a "Ordem de construção" da spec, com dois ajustes: o **cartão de voz** ganha tarefa junto do copy (a spec o
tratava como etapa da mesma fase, mas ele é objeto persistido e reusado entre rodadas), e o **piloto** sai da tarefa do
plugin, para que a entrega de software esteja fechada antes de alguém gastar e disparar.

| Tarefa | Depende de | Observação |
|---|---|---|
| 1.0 | — | **Bloqueia todas.** Fica inerte: nada chama as peças novas, nenhuma tabela viva muda. |
| 2.0 | 1.0 | Primeira chamada externa. Não gasta e não consome cota da conta. |
| 3.0 | 1.0, 2.0 | A única etapa que gasta dinheiro. Assíncrona, com teto duro por run. |
| 4.0 | 1.0, 3.0 | **Só supressões e marcas.** Depende do enriquecimento porque a empresa só existe depois dele. **Não altera nada vivo** (decisão 10). |
| 5.0 | 3.0, 4.0 | Pontua quem sobreviveu à triagem, **aplica o corte por nota** (decisão 21) e fecha a revisão 1. |
| 6.0 | 5.0 | O cartão de voz é pré-requisito do copy; fecha a revisão 2. |
| 7.0 | 6.0 | A única etapa que pode mandar mensagem — e por isso nasce `paused`. |
| 8.0 | 7.0 | A skill é a camada real da conferência da copy fixa (decisão 6 da spec). |
| 9.0 | todas | Gasto real e envio real, com o "sim" explícito em cada porta. |

### Nenhuma janela de manutenção

**Nenhuma tarefa desta lista altera tabela ou função viva do motor** (decisão 10, revista em 2026-10-14): a 4.0 chama o
dono único como ele é, e a 7.0 só **insere** linha em `ob_campaigns`, `ob_leads`, `ob_steps`, `ob_campaign_senders` e
`prompts`/`prompt_configs`. Logo não há rotina a pausar, e as suítes `009`–`015` do v1 — que recusam rodar com rotina
`active` — não entram em jogo.

A dívida que isso deixa está escrita na 4.0: o casamento de empresa passa a existir em dois lugares, e o que os mantém
honestos é a **suíte de paridade** contra `ob_eng_lead_suppression`.

## Decisões já tomadas

Da spec (2026-10-13/14), que estas tarefas não reabrem:

1. **O texto aprovado sai pelo modo `template` do `gen-li-copy`**, sem tocar numa função v38 compartilhada com a Talent
   Pool — ao custo das duas armadilhas (corte silencioso no limite; `people_id` não nulo zera a copy).
2. **CSV com vírgula**, UTF-8 com BOM na ida, tolerante a `,`/`;` com ou sem BOM na volta; `#id` opaco é a chave.
3. **A regra determinística corta, a IA só pontua quem sobrou.**
4. **Espera por cron, não por webhook da Apify.**
5. **Sequência plana e um único sender** — 1º grau já aceitou, logo não há convite.
6. **`msg_char_limit` fica em 500 como default e passa a ser sempre explícito na receita.**
7. **A trava limpa dentro do `gen-li-copy` é dívida registrada, não escopo.** `002_ob_copy_fixa_guard.sql` segue
   **escrito e não instalado** (recusado em 14/10): a camada real é a skill, na 8.0.

Tomadas com a dona ao aprovar esta lista (2026-10-14):

8. **O plugin vai para `0.7.0`, não `0.6.0`.** O `plugin.json` já está em 0.6.0 — a `/cold-call` levou esse número.
9. **O cartão de voz ganha tabela:** `ob_cx_voices` por conta (nasce na 1.0, inerte) e `voice_snapshot` em
   `ob_cx_rounds`, pelo mesmo motivo do `offer_snapshot` — aprovar voz nova não pode mudar rodada aprovada nem campanha
   no ar (RF-23 + RF-14).
10. **O dono único da supressão é chamado como está — nenhuma função viva é alterada.** Conferido no banco:
    `ob_eng_lead_suppression(p_lead_ids uuid[])` lê `ob_leads` por `id`, e no corte o lead ainda não existe. A primeira
    recomendação foi dar uma **segunda porta** ao dono (por `ref`/e-mail/empresa/url); a dona preferiu não mexer em
    função viva, e o desenho final honra isso: item **com** lead passa pelo dono sem cópia; item **sem** lead só pode
    cair na regra de **empresa**, que lê `block_company` e `norm_name`/`norm_domain` direto. Uma **suíte de paridade**
    compara o veredito de empresa com o do dono. A segunda porta fica como **dívida** registrada, não escopo.
11. **RF-32 ganha motivo próprio no corte:** `ja_abordado_nesta_oferta`, por rodadas anteriores da mesma `offer_id`.
12. **Fase nova `triada`**, entre `enriquecendo` e `pontuada`: sem ela, uma rodada interrompida no corte não é
    retomável (RF-03).
13. **A unique de `ob_cx_round_items` é o par `(round_id, public_identifier)`** — a mesma pessoa tem de poder voltar
    numa oferta seguinte (RF-32).
14. **O catálogo de ofertas chama-se `ob_offers_luby`** (nome escolhido pela dona em 14/10), não `ob_cx_offers`. Duas
    razões: ele é objeto **do motor**, não desta feature — guarda as ofertas de serviço da Luby e serve qualquer
    campanha que venha a cruzar oferta com lista —, e o nome precisa ser explícito porque existem no banco
    `offer_candidates`, `ob_offer_person_state` e mais sete tabelas `offer_*`/`ob_offer_*` da **Talent Pool**: mesma
    palavra, significado diferente (candidato ofertado a cliente). Nada ali é reusável. As RPCs acompanham:
    `ob_offers_luby_upsert` / `ob_offers_luby_disable`.
15. **O conteúdo da primeira oferta sai da página viva** `https://luby.com.br/legacy-modernization/` (extraída em
    2026-10-14). O rascunho dos campos está em [01_task.md](01_task.md) § "Conteúdo da primeira oferta"; as
    **contraindicações não estão na página** e são as únicas a confirmar com a dona.

### Correções vindas da revisão do plano (2026-10-14)

Todas provadas no banco vivo e no código publicado; o detalhe de cada uma está em
[`revisao-do-plano.md`](./revisao-do-plano.md).

16. **O token da copy não pode ter hífen** (C1): `copy_slug_prefix = 'cx' || left(round_id::text, 8)`, com `CHECK`. O
    `gen-li-copy` v38 substitui com `/\{(\w+)\}/g` e `-` não é `\w`: o token sairia **literal para o prospect**, e
    `ob_copy_fixa_status`, que espelha o regex, diria `bloqueia = 0`. A RPC da 7.0 **recusa** `template_message` fora
    de `^\{\w+\}$`.
17. **Copy fixa exige três linhas por toque** (C2): `prompts` (obrigatória mesmo em `template` — 404 antes do modo),
    `prompt_configs` e **`ob_steps.content.prompt_id`**, de onde o `ob_tick` copia `li_outbox.prompt_version`. Sem o
    terceiro, o gerador cai em `li-offer-ai-v1` (`mode='ai'`, conferido) e **reescreve a copy aprovada**. A skill
    confere **três números**: `passos_template > 0`, `bloqueia = 0`, `tokens` não vazio.
18. **Lead novo herda a supressão da pessoa e grava `ob_suppression(type='linkedin_url')`** (C3). Conferido:
    `ob_suppression` tem 509 linhas, **todas `email`**, e a trava por valor do tick no LinkedIn é
    `ob_is_suppressed(v_li_url,'linkedin_url')` — a rede está vazia neste canal.
19. **A prova byte a byte não usa `dry_run`** (C4): o tick não cria `li_outbox` ali, e pausada/fora de janela sai
    antes. Vira duas partes na 9.0 — fixture chamando `gen-li-copy` direto, e um toque real para destinatário interno
    consentido —, depois de conferir qual freio impede o envio sem impedir o rascunho.
20. **O cron novo vai em minutos ÍMPARES** (`17,27,47,57`): os pares colidiriam com `ob_tick_*` (`*/2`) em 100% das
    execuções — o techspec afirmava o contrário.
21. **O corte por nota sai da 4.0 e vai para a 5.0:** `cut_score` compara contra uma nota que só existe depois do
    `score`. A 4.0 fica com supressões e marcas.
22. **`ja_respondeu` marca, não corta:** o RF-16 não o lista, e cortar por isso tiraria os contatos mais quentes da
    rede. Vai para a planilha como marca, junto de `em_campanha`.
23. **Janela da campanha explícita** (sem ela, o default é `America/New_York` 9–18) e **um único mecanismo de
    intervalo** — passo `wait` ou `content.days`, não os dois, porque as referências de tempo são diferentes.
24. **Apify: manter `harvestapi` nos dois atores**, com três provas na 3.1 (fixar `profileScraperMode` em "no email",
    US$ 4/mil; provar o elo pessoa → empresa por `experience[].companyLinkedinUrl`; resolver o preço real do ator de
    empresa) e **um teto de gasto só** para a rodada. A divergência `queries` × `publicIdentifiers` que o plano
    registrava **era falso alarme**: o ator aceita os dois. Plano B: `dev_fusion` a US$ 10/mil.
25. **Contratos têm destino:** `conexoes/README.md`, numeração própria `CX-NN`. E a volta da planilha passa por **URL
    de upload assinada** (`create-upload` → `PUT` → `import`), porque o bucket é privado.
26. **Sobre o `notify`** (decisão da dona): no **envio** de mensagem, `notify` diferente de `false` não é problema. O
    que **precisa** ir com `notify=false` é a **verificação de conexão de 1º grau** — a ação `lookup` do
    `unipile-push`, que lê `network_distance`. Conferir no corpo **publicado** antes do piloto.

## Parâmetros a fixar com a dona, antes da tarefa

Cada um é um contrato a registrar, no padrão da 2.2 da `engajamento/`:

| Tarefa | O que falta decidir | Sugestão de partida |
|---|---|---|
| 1.0 | Os campos da primeira oferta (refatoração de legado, RF-04/13) e quem os escreve | a dona escreve em conversa, pela própria RPC |
| 1.0 | `cut_score` default e `budget_usd` default da rodada | corte 70 de 100; teto US$ 15 (a meta do PRD) |
| 3.0 | Autorização do primeiro run pago e do run da rede inteira | piloto de 5 (feito: US$ 0,0401), depois 811 (pior caso US$ 6,49 pelo `plan`; **não medido**) |
| 5.0 | Modelo do OpenRouter e teto de gasto da fase de IA | ✅ **fixado em 15/10:** `anthropic/claude-haiku-5.5`, **sem teto para a IA**, planilha no Google Sheets (vírgula) — CX-49/CX-50 |
| 6.0 | Os exemplos colados e a aprovação do cartão de voz (gesto humano, uma vez) | — |
| 7.0 | Cadência (quantos toques, qual intervalo), `msg_char_limit` explícito e o nome da campanha | ✅ **fixado em 15/10** para a campanha de teste: 2 toques, 4 dias úteis (só pelo passo `wait` — CX-63), limite `ceil(maior × 1,1)` por toque (482/244), `[TESTE] Conexões Karime – Legado – Out/26`; numa rodada nova são parâmetros da RPC, perguntados pela skill |

## Pontos que exigem o "sim" do dono

- **3.0** — qualquer run da Apify que gaste (teto duro por run, projeção antes).
- **4.0** — se a Luby entrar no `block_company`: muda o comportamento de **todas** as campanhas e da rotina v1.
  ✅ **Decidido em 15/10: entra** (CX-42 do `../../README.md`; 11 leads passaram a ser bloqueados). Fica pendente o
  "sim" para parar a 1 matrícula de colega na campanha pausada do Daniel.
- **5.0 / 6.0** — as duas revisões humanas (RF-22). Nenhuma fase avança sem elas.
- **7.0** — a carga real depois do `dry_run`, com `ob_copy_fixa_status` em `bloqueia = 0`.
- **9.0** — a ativação da campanha, que é quando mensagem começa a sair, e o merge/publicação do plugin.

## Convenções válidas para todas as tarefas

- O **como** está em [`techspec.md`](./techspec.md); as tarefas referenciam, não repetem.
- Tudo no banco pelo **Supabase MCP** em `pbvjsixlqnuzcnqahbxu`: `execute_sql` para ler, `apply_migration` para
  esquema, `deploy_edge_function` para edge. **`dry_run` antes de qualquer escrita em produção.**
- **Suíte em arquivo**, no padrão das 001–035 da `engajamento/`: asserção que falha `raise exception` e aborta; placar
  por `raise warning` + `query_logs` (`raise notice` é descartado com `log_min_messages=warning`); **md5 do arquivo
  impresso** para provar qual byte rodou. Teste que grava roda em transação com `rollback` ou em lote identificado,
  removido ao fim.
- ⚠️ **`execute_sql` do MCP recusa qualquer bloco com `DELETE`**, inclusive em tabela temporária. Suíte que precise
  apagar roda por um canal que leia do disco (SQL Editor do painel), como as 024/029/031.
- O que for implantado é **espelhado** em `v2/implementacoes/conexoes/` (migration numerada a partir de `004`, edge em
  `edge-functions/<slug>/index.ts`) e registrado no [`../../INDEX.md`](../../INDEX.md).
- **Segredo no Vault ou em Edge Function Secret**, nunca em arquivo. `APIFY_API_TOKEN` fica nos Edge Function Secrets;
  `LI_PUSH_SECRET` autentica as quatro edges (`x-li-secret`), todas com `verify_jwt=false` e **falhando fechadas**.
- **Nada de `catch {}` vazio e nada de lista vazia virando "sem dados"**: erro de configuração (`secret_ausente`) é
  distinto de falha transitória (`secret_lookup_failed`, `http_429`, `apify_run_failed`, `zero_linhas`).
- **Idioma explícito** por toque (`content.language`) e **campanha nasce `paused`** — `draft` não impede envio.
- Toda saída para o usuário em **pt-BR**, pela regra de `references/como-falar-com-usuario.md`: esconder a máquina,
  nunca esconder decisão de negócio.

## Matriz RF → tarefa

Foi escrevendo esta matriz que apareceram dois RFs sem dono (RF-14 e RF-15, agora na 8.0 e na 5.0). Nenhum RF pode
ficar sem linha aqui.

| RF | Tarefa | RF | Tarefa |
|---|---|---|---|
| RF-01 comando conduz as fases | 8.0 | RF-18 planilha de aderência | 5.0 |
| RF-02 conta conectada, remetente é o dono | 1.0 + 7.0 | RF-19 ajuste no arquivo, lido pelo servidor | 5.0 |
| RF-03 rodada retomável | 1.0 (fase + view) + 2.0/3.0/5.0 | RF-20 planilha de copy | 6.0 |
| RF-04 uma oferta por rodada | 1.0 | RF-21 o texto aprovado é o que sai | 6.0 + 7.0 + 9.0 |
| RF-05 listar pela sessão, sem visita | 2.0 | RF-22 "sim" explícito após cada planilha | 5.0 + 6.0 + 8.0 |
| RF-06 enriquecer sem sessão | 3.0 | RF-23 cartão de voz | 1.0 (tabela) + 6.0 |
| RF-07 rede inteira, perfil e empresa | 3.0 | RF-24 copy individual | 6.0 |
| RF-08 comentários fora | — (fora de escopo, indisponível) | RF-25 regras do texto | 6.0 |
| RF-09 posts das conexões não lidos | 6.0 (asserção) | RF-26 idioma por rodada | 1.0 + 7.0 |
| RF-10 sem dado não é erro | 3.0 + 4.0 | RF-27 cadência na hora, sem convite | 7.0 |
| RF-11 enriquecimento guardado e reusado | 3.0 | RF-28 nasce pausada | 7.0 |
| RF-12 nota e justificativa | 5.0 | RF-29 teto, janela e parar ao responder | 7.0 |
| RF-13 catálogo no banco | 1.0 | RF-30 resumo de confirmação | 7.0 (`ob_cx_status`) + 8.0 |
| **RF-14 catálogo pela conversa** | 1.0 (RPCs) + **8.0** (a conversa) | RF-31 aparece no `/campanha-status` | 7.0 + 9.0 (conferir) |
| **RF-15 corte sugerido e lista completa** | 4.0 (contagem) + **5.0** (corte e lista) | RF-32 mesma rede, outra oferta | 1.0 + 3.0 + 4.0 |
| RF-16 supressões do motor | 4.0 + 7.0 (herança) | RF-33 prova de premissa | **feito em 13/10**, antes desta lista |
| RF-17 já em campanha é marcado | 4.0 | RF-34 piloto | 9.0 |

## Matriz metas → onde se medem

| Meta do PRD | Onde se mede | Situação |
|---|---|---|
| ≥ 20% de resposta à 1ª mensagem | 9.6 | ⚠️ **não medido:** nenhuma mensagem foi a prospect (decisão da dona); rodada seguinte com **≥ 100 mensagens** (±8 pontos) |
| 0 visitas de perfil, 0 contas restringidas | 2.0 (listar não visita) + 9.1 (`notify=false` no `lookup` publicado) + 9.6 | ✅ 0 visitas (leitura sem sessão; `lookup` com `notify=false`, só o do Wagner); conta segue ativa |
| ≥ 60% das linhas aprovadas sem ajuste | **5.6** (carimbo igual/editada/removida) + 9.6 | ⚠️ revisão 1: **20%** (corte escolhido para chegar a 5, não por confiança na nota); revisão 2: **100%** |
| 100% das mensagens com o texto aprovado | 6.4 (md5 na aprovação) + 7.6 + **9.3/9.4** | ✅ **8/8** no gerador + **1/1** enviada, por md5 |
| 100% de rastreabilidade | 1.0 (`ob_cx_events`, itens) + `ob_cx_status` | ✅ 4/4 carregados com nota, justificativa, oferta, idioma e md5; 807 descartes, 0 sem motivo |
| 0 mensagens para quem pediu para parar | 4.0 + **7.0** (herança + `ob_suppression`) + 9.6 | ✅ 0, mas sem caso real (a rede não tinha opt-out; limite dos 32 só por e-mail) |
| menos de um dia útil até a campanha pausada | 3.0 (tempo real de 811, medido) + 9.6 | ✅ máquina ~55 min para 811 (leitura 25 min, nota 29 min); ⚠️ tempo humano das revisões não medido |
| custo abaixo de US$ 15 por rodada | 3.0 (teto único + `plan`) + `ob_cx_cost_daily` + 9.6 | ✅ **US$ 6,54** para 811 (~US$ 12 para 1.500); a nota custou 2× a projeção |
