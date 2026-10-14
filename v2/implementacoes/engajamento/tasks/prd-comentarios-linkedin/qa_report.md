# Relatório de QA — Visitar, curtir e comentar como passos da cadência

> ✅ **Os bugs deste relatório foram tratados no mesmo dia** — ver [`bugs.md`](./bugs.md) para a correção de
> cada um. Este documento fica **como foi escrito**, com o estado que o QA encontrou: é o registro de o que a
> piloto revelou, e a régua contra a qual a correção foi medida. **Não o atualize** para refletir o conserto.
>
> Resumo do que mudou depois dele: 10 dos 12 bugs fechados, 1 pela metade (a parte de edge do BUG-02 depende
> de republicação pela CLI) e 1 aberto com guarda (BUG-12). Duas migrations em produção —
> `ob_li_status_origem_pre_conferencia` e `ob_li_record_engagement_nao_acompanha_herdado`. **A taxa de resposta
> agora lê `leads_comentados = 2`**, que é o número certo para medir a meta de ≥ 8% quando os 14 dias fecharem.
> O que o QA não conseguiu medir continua sem medir: a taxa em si (até 08–09/10) e "0 contas restringidas".

## Resumo

- **Data:** 2026-09-25 · **Projeto:** `pbvjsixlqnuzcnqahbxu` (somente leitura) · **Branch:** `feat/passos-engajamento-plugin-0.5.0`
- **Status: REPROVADO** — para **publicar o plugin (10.8)** e para **medir a meta principal**. Não é "a
  feature não funciona": o motor fez o que promete e a piloto passou em todos os critérios de parada. O que
  reprova são **dois defeitos Alta na medição e na lista de remoção** (a informação que chega à pessoa) e
  **dois requisitos entregues pela metade**.
- **Requisitos verificados:** 28 (RF-18 a RF-45) · **Atendidos:** 25 · **Parciais:** 2 (RF-41, RF-43) ·
  **Não exercitado:** 1 (RF-40 — nenhum lead respondeu ainda)
- **Bugs abertos:** 11 — **2 Alta**, 3 Média, 6 Baixa. Detalhe em [`bugs.md`](./bugs.md). Dois já estavam
  enfileirados como P1/P2 em [`tasks.md`](./tasks.md); **nove são novos**.

### Nota de método — por que não houve Playwright

O `execute_qa.md` é escrito para aplicação web com Playwright MCP em `localhost`. **Esta feature não tem UI**:
a superfície é o terminal (skills pt-BR do plugin) e o produto vive dentro do Supabase. O próprio
[`10_task.md:11`](./10_task.md) já registrava isso ("A superfície é o terminal, então Playwright não se
aplica"), e a techspec repete em § "Testes E2E". Mantive as etapas obrigatórias do prompt e troquei **só o
instrumento**:

| Etapa do `execute_qa.md` | Instrumento usado aqui |
|---|---|
| Testes E2E com Playwright | **A piloto do RF-45 rodando em produção** (24–25/09) + consulta ao ledger, ao status e aos logs da edge |
| `browser_snapshot` / estado da página | `execute_sql` sobre `ob_li_engagements`, `ob_li_post_screenings`, `li_sender_engagement_usage`, `ob_activities`, `cron.job` |
| `browser_console_messages` (erros JS) | `ob_engine_alerts()` + `cron.job_run_details` + status HTTP das 21 chamadas da edge |
| `browser_network_requests` | `function_edge_logs` da `ob-li-engage` |
| Acessibilidade WCAG 2.2 | Os critérios que o **PRD** define (§ Experiência do usuário → Acessibilidade): zero jargão, erros acionáveis, saída textual e estruturada, **sem depender de cor**, números e estados rotulados |
| Verificações visuais | Revisão dos **blocos de saída** das skills (são o que o usuário vê) |

Nada foi alterado: **nenhuma migration, nenhum deploy, nenhuma campanha tocada.** Confirmado — a última
migration do projeto é de **2026-09-21 16:04 UTC** (`ob_engine_alerts_li_engage_v2_review`).

---

## 1. Análise de documentação

PRD (RF-18…RF-45), techspec e `tasks.md` lidos. **Tarefa 10.0 não está completa** — e isso importa para o
veredito: `execute_qa.md` pede "Tasks verificadas (todas completas)".

| Subtarefa | Estado declarado | Confere? |
|---|---|---|
| 10.1 RF-44 reconferido | ✅ | ✅ **reconferido hoje por mim** — ver §3 |
| 10.2 suítes do arquivo + arquivo = banco | ✅ | ✅ segue válido: nenhuma migration desde 21/09 16:04 |
| 10.3 E2E `035` | ✅ 50/50 | ✅ correções M-1/M-2/M-3/M-14 presentes nos arquivos |
| 10.4 roteiro humano | ❌ não executado | — |
| 10.5 GO-LIVE | ✅ | ✅ |
| 10.6 piloto | ✅ | ✅ evidência em §3 |
| 10.7 acompanhar a piloto | 🔶 parcial | 🔶 falta o que só o tempo dá |
| 10.8 PR do plugin | ❌ | — |

---

## 2. Preparação do ambiente

| Verificação | Resultado |
|---|---|
| Tabelas novas existem | `ob_li_engagements` (30 col.), `ob_li_post_screenings` (11), `li_sender_engagement_usage` (5) ✅ |
| Funções novas | 10 conferidas: `search_path` fixo e EXECUTE só para `postgres`/`service_role` ✅ |
| Exceção rotulada | `ob_li_campaign_key_guard` tem EXECUTE público **porque é função de trigger** — exceção testada com canário na `020` (asserções 05 e 10) ✅ |
| Edge `ob-li-engage` | ACTIVE, **v7** ✅ |
| Crons | `ob_li_comment_watch` jobid 64 `37 * * * *`; `ob_tick_linkedin` jobid 33 `*/2 * * * 1-5` ✅ |
| Detector de alertas | `md5(prosrc) = 684c0890f6a635647255adead89ef2ef` — **idêntico** ao espelho vivo ✅ |
| `ob_tick` | `md5 = c2445bab260ced0b2e0de57fb0df615c` — **idêntico** ao registrado no review da 10.0 ✅ |
| Alertas abertos da feature | **zero** `li_engage_error`, `li_comment_uncertain`, `li_comment_watch`, `li_engage_sem_progresso` ✅ |
| Sonda `ob-li-engage-probe` | **ainda publicada**, v7 — P5 segue aberta ⚠️ |

---

## 3. Testes E2E — a piloto do RF-45 como sistema em produção

Campanha `Piloto passos de engajamento - Karime - Set/26` (`f0bc0147-…`), ativada 24/09 22:50:32 UTC, pausada
25/09 11:35:38 UTC, **4 matrículas `completed`**. Saída real: **4 visitas, 3 curtidas, 3 linhas `done` de
comentário — das quais 2 publicadas** (a terceira é o contrato #180).

| Fluxo | Resultado | Evidência |
|---|---|---|
| Campanha criada pausada → passos → chave → leads → resumo → "sim" → ativar | **PASSOU** | `created_at` 22:37:09; prévia às 22:38:41; ativação 22:50:32 |
| **Prévia do RF-42 antes do "sim"** | **PASSOU** | chamada de **56,5 s** à edge às 22:38:41 — 12 min **antes** da ativação; as outras 20 chamadas levam 1,5–13 s |
| Visita (RF-23/24) | **PASSOU** | 4 `done`, inclusive no lead que não tinha post elegível |
| Curtida (RF-25) | **PASSOU** | 3 `done`, 2 descartadas por triagem, 1 passo pulado |
| Comentário (RF-27/29) | **PASSOU** | 2 publicados (201) + 1 pré-conferência que **não publicou segundo comentário** |
| **Pré-conferência do RF-27 exercitada de verdade** | **PASSOU** | post da Febraban: achou o comentário existente, gravou `done` com o `comment_id` dele, **sem POST** |
| Passo pulado com motivo (RF-22) | **PASSOU** | 2 `skipped` com `li_engage:sem_post_elegivel`; 2 eventos `step_skipped`; matrículas seguiram até `completed` |
| Teto por conta (RF-21) | **PASSOU** | 4/30 visitas, 3/15 curtidas, **3/5** comentários |
| Cota não invade a do v1 (RF-21) | **PASSOU** | **0** linhas em `ob_eng_actions` para os posts curtidos; `daily_react_cap` intacto em 80 |
| Mesma publicação curtida **e** comentada (RF-26) | **PASSOU** | 2 posts com `comment+like` da mesma conta |
| Nunca 2 comentários no mesmo post (RF-27) | **PASSOU** | `uidx_ob_li_eng_comment_slot` vivo; 1 linha por post |
| Pausa interrompe só o futuro | **PASSOU** | nada saiu depois de 11:35:38; o publicado permanece |
| Erros | **PASSOU** | **21/21** chamadas da edge com HTTP 200; zero `failed`, zero `uncertain` |

### Reauditoria independente do RF-36

Reapliquei o validador por conta própria sobre os **2 textos que esta campanha publicou** (excluindo a linha
`achado_por`, conforme #180):

| | Wagner | Maise |
|---|---|---|
| Frases / caracteres | 1 / 135 | 1 / 112 |
| Quebra de linha · URL · `@` · `#` | não · não · não · não | idem |
| Travessão (U+2012–2015) · emoji | **não** · **não** | **não** · **não** |
| Menção a Luby/Nearsmart | não | não |
| Idioma do passo × idioma da linha | `en-US` = `en-US` | `en-US` = `en-US` |

Prova extra: os dois textos são **ASCII imprimível puro** (zero caracteres com codepoint > 126). **Os dois
passam.**
*(Registro de método: minha primeira consulta acusou "emoji" nos dois — a regex estava errada, `ἀ0` tem
5 dígitos e degenerou num intervalo que casa letras. Refeita, deu zero.)*

### Triagem (RF-30…RF-35)

9 posts analisados, 4 aprovados → **aproveitamento 44,4%**, dentro da meta de 40–80%. As quatro famílias
apareceram em dados reais: `tema_sensivel` 5, `contexto_post` 1, `nao_avaliavel` 1, `validacao` 1 (reprovação
do juiz). **RF-33 confirmado no vivo:** os posts com veredito `duro` barraram **curtida e comentário** no
mesmo post; os `leve` barraram **só o comentário**.

---

## 4. RF-44 e RF-19 — reconferidos hoje

| Verificação | Resultado |
|---|---|
| Campanhas no motor | **35** |
| Campanhas com `li_engagement_steps = true` | **1** — só a piloto, `paused` |
| Passos `linkedin_visit` / `react_post` / `comment_post` em qualquer sequência | **1 de cada**, todos da piloto |
| `linkedin_reply_comment` em qualquer sequência | **0** |
| Campanhas criadas depois de 13/09 | 4 — as 3 que não são a piloto estão com a chave **desligada** |

**"0 passos novos executados em campanha criada antes desta feature": confirmado.**

---

## 5. Requisitos — quadro completo

| RF | Requisito | Status | Evidência |
|---|---|---|---|
| RF-18 | passos combináveis; campanha só de engajamento | **PASSOU** | piloto **é** uma campanha só de engajamento; `criar…/SKILL.md:126` · combinação com convite/mensagem coberta pela `035` |
| RF-19 | só campanhas novas | **PASSOU** | §4 |
| RF-20 | regras dos demais passos de LinkedIn | **PASSOU** | janela **da conta** (`br`); 4/4 matrículas fixadas em `WFlzk3F2…`; `stop_on_reply=true`; pausa funcionou |
| RF-21 | cotas próprias por conta | **PASSOU** | §3 |
| RF-22 | passo pulado com motivo | **PASSOU** | §3 |
| RF-23 · RF-24 | visitar perfil | **PASSOU** | §3 |
| RF-25 · RF-26 | curtir publicação | **PASSOU** | §3 |
| RF-27 | comentar sem nunca repetir | **PASSOU** | §3 — exercitado de verdade |
| RF-28 | sugerir 2 comentários a cada 4 dias, sem impor | **PASSOU** | `criar…/SKILL.md:145,151` — "é sugestão, não regra" |
| RF-29 | publicação automática depois das barreiras | **PASSOU** | §3 |
| RF-30 · RF-31 | triagem; na dúvida não comenta | **PASSOU** | §3 |
| RF-32 · RF-33 | impedimentos e efeitos | **PASSOU** | §3 |
| RF-34 | triagem do v1 intacta | **PASSOU** | `eng-screen-post-v1` rodou em todos os 9 posts, antes da de comentário |
| RF-35 | descartes com motivo, por família | **PASSOU** | `descartes_por_familia` com 4 famílias e motivos |
| RF-36 | regras do texto | **PASSOU** (com ressalva) | reauditoria acima · ressalva = **BUG-02** |
| RF-37 | validação antes de publicar | **PASSOU** | 1 descarte `li_engage:juiz`, família `validacao` |
| RF-38 | idioma da campanha, sem fallback | **PASSOU** | passo `en-US`; `comentarios_sem_idioma = 0`; `criar…/SKILL.md:158` |
| RF-39 | acompanhar a thread por 14 dias | **PASSOU** (com observação) | `watch_until = done_at + 14d` nas 3 linhas; 2 leituras provadas cada · observação em §6 |
| RF-40 | aviso no Discord, sem contar como resposta | **NÃO EXERCITADO** | 0 respostas em ~13 h. Template existe; nenhum evento de resposta de campanha contaminado · **BUG-03** |
| RF-41 | lista de remoção manual | **PARCIAL** | lista completa e sem limite ✅, mas **não diz qual a campanha publicou** — **BUG-02** |
| RF-42 | resumo de ativação com exemplos reais | **PASSOU** | prévia às 22:38:41 · `criar…/SKILL.md:336-358` cobre tetos, visita visível, modo privado, permanência e exemplos |
| RF-43 | status junto de convite e mensagem | **PARCIAL** | 6 blocos entregues ✅, mas **o motivo do passo pulado não tem onde aparecer** — **BUG-06** |
| RF-44 | conferência das sequências antes de ligar | **PASSOU** | §4 |
| RF-45 | piloto | **PASSOU** | campanha nova, pausada, teto 5, "sim" explícito, nenhuma campanha no ar mudou |

### Metas do PRD

| Meta | Resultado |
|---|---|
| ≥ 8% dos leads comentados respondem | **NÃO MEDÍVEL AINDA** — 0% com ~13 h de vida (janela até 08–09/10) **e o denominador está errado** (BUG-01) |
| 0 contas restringidas | **SEM CONSULTA** — é observação humana dos perfis no LinkedIn; pendente |
| 100% dentro do teto | **ATINGIDA** — 4/30, 3/15, 3/5 |
| 100% dentro da janela da conta | **NÃO VALE NESTA RODADA** — a janela `br` foi aberta 0–24h de propósito durante a piloto (revertida 25/09 11:37:40) |
| 0 comentários em impedimento duro | **ATINGIDA** |
| 100% dos publicados aderentes ao RF-36 | **ATINGIDA** nos 2 publicados |
| Aproveitamento da triagem 40–80% | **ATINGIDA** — 44,4% |
| 100% de rastreabilidade | **PARCIAL** — BUG-02 (o texto aprovado do 3º lead foi sobrescrito e não existe mais), BUG-04, BUG-05 |
| 0 passos novos em campanha anterior | **ATINGIDA** |

---

## 6. Acessibilidade e observações operacionais

Critérios do PRD (não WCAG 2.2, que pressupõe página web).

| Critério | Status |
|---|---|
| Saída textual e estruturada | ✅ seis blocos nomeados, tabela com cabeçalho |
| Erros acionáveis | ✅ `sql-receitas.md:191-195` (recusa → "o que fazer") e `:227-232` (8 traduções de `motivo_parada`) |
| Regra escrita e correta | ✅ `status…/SKILL.md:84-86` — "nada depende de cor (o 🟢/🔴 pode existir, mas sempre ao lado da palavra)" |
| Zero jargão | ⚠️ **BUG-06** — 2 dos 4 motivos de passo pulado não têm tradução; `perfil_nao_encontrado` não aparece em lugar nenhum do plugin |
| Estados rotulados | ⚠️ **BUG-08** — `{janela_aberta_agora}` e `{ativa}` renderizam `false` cru, contra a regra duas linhas acima |
| Sem depender de cor | ⚠️ **BUG-09** — `✅` sozinho na coluna "Lê respostas?" (superfície herdada da Fase 2) |

### Observações operacionais (não são bugs — são decisões a tomar)

1. **A agenda de leitura da piloto está inteiramente fora da janela da conta.** As próximas checagens caem
   **20:38, 20:54 e 21:16 de São Paulo**, e a janela `br` é 9h–18h; o `watch_until` (08/10) também cai fora.
   Não é defeito — `029:163-166` prevê que checagens vencidas juntas viram **uma** leitura, e a última só
   encerra com leitura provada. Mas a cadência real **não é** a do techspec (+2h, +6h, 1, 2, 4, 7, 10, 14
   dias): as duas primeiras leituras só aconteceram porque a janela estava artificialmente aberta. Vale
   escrever isso antes de ler a taxa de resposta.
2. **Pré-condições da piloto não revertidas.** `li_senders.active` da conta da Karime segue **`true`** (era
   `false`) — ela é remetente da campanha `IA Agêntica - BR - Daniel - Ago/26`, hoje `paused`, e voltaria a
   ser elegível se alguém a reativasse; **0 matrículas vivas** apontam para ela hoje. E `daily_comment_cap`
   segue **5** (o anterior era 8) — direção segura, e coerente com a piloto ainda em acompanhamento. As duas
   precisam de decisão explícita, não de conserto. A janela do mercado **foi** revertida ✅.
3. **P3, P4 e P5 de [`tasks.md`](./tasks.md) seguem abertas.** A sonda `ob-li-engage-probe` (v7, morta) ainda
   está publicada — conferido hoje.

---

## 7. Conclusão

**O que a piloto provou, e é o mais difícil de provar:** o motor publica comentário no idioma certo, dentro
do teto, com as barreiras funcionando (44,4% de aproveitamento, 1 reprovação do juiz, `duro` barrando curtida
e comentário no mesmo post), pula passo sem post elegível sem quebrar a cadência, **não publica um segundo
comentário quando a conta já tinha comentado** — e nenhum critério de parada do RF-45 disparou. Isso é a
feature fazendo o que o PRD pediu, contra pessoas reais.

**Por que mesmo assim reprova.** A piloto exercitou de verdade a pré-conferência do RF-27 e, ao fazer isso,
expôs que **uma linha `done` não significa que esta campanha publicou** — e que **cinco leitores** tratam
essas linhas como se significasse: a métrica principal (BUG-01), a lista de remoção manual e o que o operador
lê na tela (BUG-02), o acompanhamento e o aviso do Discord (BUG-03), o log append-only (BUG-05) e a
documentação (BUG-04). Dois deles são Alta porque atingem exatamente as duas coisas que esta feature existe
para entregar com segurança: **medir se o comentário funciona** e **saber o que precisa ser apagado à mão**.

Some-se a isso que o RF-40 **nunca foi exercitado** — nenhum lead respondeu ainda — e que a única guarda dele
no E2E teve de ser corrigida no review da 10.0 justamente por vigiar eventos que não existem no motor.

**O que desbloqueia, em ordem:**

1. **BUG-01 e BUG-02** — uma condição no `where` e um campo de origem, mais as asserções na `031`. São
   pré-requisito para medir a meta de ≥ 8%, e a piloto fecha a janela dos 14 dias em **08–09/10**.
2. **BUG-03** — decidir se o acompanhamento segue sobre o comentário herdado, **antes** de 08/10.
3. **BUG-06 e BUG-07** — as duas lacunas da superfície do usuário; BUG-07 é a porta por onde novas pessoas
   entram numa campanha que comenta, sem ver nenhum aviso.
4. **10.4**, o roteiro humano — é o único teste que mostra se uma pessoa entende a irreversibilidade. Nenhuma
   suíte substitui.
5. BUG-04, BUG-05 e os quatro Baixa de texto/apresentação.
6. Só então **10.8** (PR e merge do plugin 0.5.0), com pedido explícito.

**O que não deve mudar:** as barreiras, os tetos, a ordem de construção e a disciplina de parar antes do ato
irreversível. Nada no que encontrei sugere afrouxar nenhuma delas.
