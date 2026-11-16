# Tarefa 11.0: O banco da etapa 5 e do "sim"

> **Revisão de 26/10** ([`revisao-leitura-local.md`](revisao-leitura-local.md)). Terceira tarefa da leitura do site no
> computador.

## Visão geral

O banco passa a falar da leitura do site como ela é agora: **tempo e cota, não dinheiro**. O plano da etapa 5 mostra o
site em tempo e em cota estimada; o **teto da análise volta a ser só dos perfis**, sem reserva do site (decisão E da
dona); o `ob_cx_site_retomar` conhece a **causa nova** (a cota do Claude, o leitor quebrado); o `ob_cx_site_kick` deixa de
chamar a edge aposentada; os parâmetros do site são **recalibrados pelo que a 9.0 e a 10.0 mediram**; e o status ganha os
contadores de que a skill da 12.0 precisa — entre eles, se o leitor da análise está trabalhando ou parado.

São mudanças pequenas, quase todas em **funções vivas**: cada uma com guarda de md5 e prova reversa, no padrão das tarefas
5.0 a 8.0. O "sim" do site continua sendo pedido (decisão E), e a triagem continua recusando sem ele (CX-137).

<skills>
### Conformidade com skills

- `supabase`, `supabase-postgres-best-practices` — funções vivas, `dry_run`, guarda de md5.
- `verification-before-completion`.
</skills>

<requirements>
- **O plano** (`ob_cx_enrich_plan`, `ob_cx_site_plan`): a linha do site diz o **tempo estimado** e a **cota estimada**
  (em equivalente de API) — por empresa e no total —, e **nenhum dinheiro**. O total da análise volta a ser só a leitura dos
  perfis (RF-07 e RF-22 revistos). O que acontece com as chaves de dinheiro do site que a skill 0.7.1 e as suítes `035`/
  `036` leem hoje (`site_usd`, `site_margem_reserva_usd`, a parte do site no `total_pior_caso_usd` e no `cabe_no_teto`,
  `mais_espera_do_cron_ate_min`) é decidido aqui, com a lista escrita para a 12.0.
- **O teto só dos perfis:** sem reserva em dinheiro do site — na claim (`home_reserva`, `deep_reserva`), no
  `ob_cx_enrich_reserve` e no `has_work`. O site deixa de parar por `sem_saldo` ou `site_teto_insuficiente` (CX-138); a parada
  pelo teto fica só nos perfis. Os **presumidos** (CX-97) deixam de ser criados para o site.
- **O retomar** (`ob_cx_site_retomar`, `054`): a causa nova — a cota do Claude, o Claude Code sem login, o leitor quebrado
  (os motivos de configuração que a 9.0 nomeou) —, com o serviço que parou (o leitor do computador ou a IA). Continua sem
  conferir se a causa foi resolvida: se a cota não voltou, a 1ª empresa seguinte para de novo pelo disjuntor, sem custo.
- **O leitor parado não é configuração:** computador desligado é pausa (RF-24 revisto). Não se grava parada. A pendência
  (`ob_cx_site_pendencia`) e o status passam a dizer se há **leitor ativo** na rodada (lease válido) — é com isso que a
  skill da 12.0 diz "a leitura está parada; religo?".
- **O kick** (`ob_cx_site_kick`): não chama mais a edge `ob-cx-site` (aposentada), nem para purgar. A skill 0.7.1 ainda o
  chama: ele passa a responder sem efeito, com um motivo legível.
- **`ob_cx_site_parametros()`** recalibrado pelo **medido** na 9.0 e na 10.0 (o tempo por home e por aprofundamento, a
  cota estimada, o ritmo, o lease). O que não foi medido fica com o valor de hoje e com a nota "não medido".
- **Os contadores do status** (`ob_cx_status`, `ob_cx_round_status`, a pendência): lidos, aprofundados, a ler, leitor
  ativo ou parado, o tempo decorrido e a cota consumida (equivalente).
- Toda função viva com **guarda de md5 e prova reversa**; `dry_run` padrão `true` nas RPCs; nada fora do prefixo `ob_cx_`;
  migration espelhada (a numeração segue da última da 10.0).
</requirements>

### Herdado da 5.0 e do review dela ([`05_task_review.md`](05_task_review.md), seção "Tratamento"; contratos CX-127–CX-142)

- **O plano com a linha do site e o total somado** (CX-128/CX-129) e **a margem da reserva no total e no `cabe_no_teto`**
  (CX-139) — é o que esta tarefa desfaz para o site.
- **A espera da triagem** (`ob_cx_site_pendencia`, CX-130/CX-131) e **a recusa sem o "sim"**
  (`leitura_do_site_nao_autorizada`, CX-137) — ficam.
- **O teto que acaba no meio** (`sem_saldo`, `site_teto_insuficiente`, CX-138) — sai para o site; fica para os perfis.
- **O `sem_tempo_no_inicio` e o `nao_cabe_no_poll`** (CX-140) — ficam (o orçamento de tempo de cada `poll` continua no
  código do leitor).

### Herdado da 8.0 e do review dela ([`08_task_review.md`](08_task_review.md), seção "Tratamento"; contratos CX-171–CX-184)

- **`ob_cx_site_retomar`** (`054`, CX-171): só religa a parada **por configuração**, recusa a parada pelo teto
  (`parada_pelo_teto`), devolve `nada_a_retomar` com a leitura andando e grava um evento `site_retomado` só com códigos. A
  parada pelo teto do site deixa de existir aqui.
- **A skill acorda a fila com o kick a cada volta** (CX-182) — substituído na 12.0 por "conferir e religar o leitor".

### Herdado da 9.0 e da 10.0

- Os **motivos novos de configuração** (a lista fechada na 9.0) e as **fontes de custo novas** com o equivalente em API.
- O **lease por rodada** (um leitor por análise) — é ele que diz se há leitor ativo.
- As **medidas** de tempo e cota por home e por aprofundamento (`INTEGRACAO-site-9-0.md`, `INTEGRACAO-site-10-0.md`).

## Subtarefas

- [ ] 11.1 **Terreno:** md5 dos corpos vivos que esta tarefa muda (`ob_cx_enrich_plan`, `ob_cx_site_plan`,
  `ob_cx_enrich_reserve`, `ob_cx_site_claim`, `ob_cx_site_has_work`, `ob_cx_site_pendencia`, `ob_cx_site_retomar`,
  `ob_cx_site_kick`, `ob_cx_site_parametros`, `ob_cx_status`); a lista das chaves que a skill 0.7.1 e as suítes `035`/`036`
  leem do plano e do status.
- [ ] 11.2 **O plano** em tempo e cota; o total da análise = os perfis.
- [ ] 11.3 **O teto só dos perfis:** a reserva do site fora da claim, do `reserve`, do `has_work` e da pendência.
- [ ] 11.4 **O retomar com a causa nova** e o **leitor ativo/parado** na pendência e no status.
- [ ] 11.5 **O kick sem a edge aposentada.**
- [ ] 11.6 **`ob_cx_site_parametros()` recalibrado** pelo medido.
- [ ] 11.7 **Os contadores do status.**
- [ ] 11.8 **Suítes:** `045`, `054`, `040`, `042`, `044`, `013`, `009` e `006`, do arquivo, mais os casos novos (o plano
  sem dinheiro do site; uma rodada com teto baixo cuja leitura do site anda até o fim; o retomar de cada causa nova; o
  leitor parado sem parada gravada; o kick sem chamada). A prova reversa de cada função viva.
- [ ] 11.9 **Integração:** uma rodada de teste na rede da dona — o plano em tempo e cota, o "sim", o leitor (ligado à mão),
  a triagem; o teto baixo provando que o site não para nele. **Encerrar a rodada no fim** (gesto da sessão principal com o
  "sim" da dona). Registro em `INTEGRACAO-site-11-0.md`.

## Detalhes de implementação

`techspec.md`, nas partes marcadas *(revisão 26/10)*: § "Visão dos componentes" (as linhas 11.0), § "Modelos de dados"
(`ob_cx_site_jobs` e os presumidos), § "Monitoramento e observabilidade". As regras de hoje estão em
`045_ob_cx_site_etapa5.sql` + `045d_ob_cx_site_review_5_0.sql` (estado atual) e `054_ob_cx_site_retomar.sql`.

## Critérios de sucesso

- O plano da etapa 5 sem dinheiro do site, com o tempo e a cota estimados; o total da análise igual ao custo dos perfis.
- Uma rodada com teto baixo lê todos os sites; o teto só para os perfis.
- O retomar religa cada causa nova; o leitor parado aparece no status sem virar parada gravada.
- O kick não chama edge nenhuma.
- Toda função viva mudada com o md5 de antes provado pela troca reversa; as suítes verdes do arquivo.

## Testes da tarefa

- [ ] Testes unitários — as suítes SQL listadas e os casos novos, do arquivo, com o md5 em `query_logs`.
- [ ] Testes de integração — a rodada de teste com teto baixo.
- [ ] Testes E2E — não se aplica (13.0).

## Arquivos relevantes

- `045_ob_cx_site_etapa5.sql`, `045d_ob_cx_site_review_5_0.sql`, `047b_ob_cx_screen_review_5_0.sql`,
  `054_ob_cx_site_retomar.sql`, `044d_ob_cx_site_review_4_0.sql` (o kick), `041d_ob_cx_site_review_funcoes.sql` (a claim e
  o plano do site; os patches posteriores estão nas `045*` e `049b` — o corpo vivo é o que vale, conferido pelo md5),
  `029_ob_cx_status.sql`
- `045_ob_cx_site_etapa5.test.sql`, `054_ob_cx_site_retomar.test.sql`, `035_ob_cx_receitas.test.sql` (o que a skill lê)
- **Criados:** a migration desta tarefa e a suíte dela, `INTEGRACAO-site-11-0.md`
- **Alterados:** as suítes tocadas, `../../README.md` (contratos `CX-NN` e Dívidas)
