# Tarefa 3.0: Opt-out com dono único e refatoração do v1 (janela de manutenção 1)

## Visão geral

Criar `ob_lead_opt_out(p_lead_ids uuid[])`, o dono único de "pediu para parar", com as quatro fontes do contrato #35.
A `ob_eng_lead_suppression`, da rotina do v1, passa a chamá-la. Assim a rotina e os passos novos nunca discordam sobre
quem pediu para parar.

A função nova existe porque o passo não pode usar o motivo único da `ob_eng_lead_suppression`: lá o bloqueio vem antes
do opt-out (#41), e bloqueio não barra passo (RF-32). O opt-out de um lead de empresa bloqueada sumiria.

A refatoração mexe numa função que as rotinas no ar usam, e a regressão do v1 só roda sem rotina ativa (#60). Por isso
a tarefa acontece numa janela de manutenção.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`supabase-postgres-best-practices`** — função `security definer`, plano da consulta sobre lotes de leads.
- **`supabase`** — `apply_migration` e `execute_sql`.
- **`outbound-campaigns:motor-outbound-base`** — `bloqueio-empresas.md`, para a diferença entre bloqueio e opt-out.
</skills>

<requirements>
- **As quatro fontes do #35**, sem mais nem menos, extraídas do corpo vivo da `ob_eng_lead_suppression`:
  - os booleanos de `ob_leads`;
  - `ob_enrollments.status in ('unsubscribed','do_not_contact')`;
  - `ob_activities` com `enrollment_stopped_unsubscribe` ou `enrollment_stopped_complaint`;
  - `ob_suppression` com `reason` unsubscribe, complaint ou manual.
- **`ob_lead_opt_out`** devolve, dos leads recebidos, os que pediram para parar por qualquer uma das fontes.
- **A `ob_eng_lead_suppression`** mantém assinatura, prioridade dos motivos (#41) e resultado. Só o predicado de opt-out
  vira chamada à função nova, num patch derivado do corpo vivo e conferido por md5 (#84, #111).
- **A `ob_eng_load_targets` (008) não muda**, de propósito (#53). A asserção de equivalência entre ela e a supressão de
  runtime tem de continuar verde.
- **Blindagem** (#117). A função nova entra na suíte de blindagem de catálogo criada na 2.0.
- **Janela de manutenção:**
  - pausar as rotinas `active` do dia só com autorização explícita de Karime Kumagai, fora da janela comercial das
    contas (em 2026-09-14: `Engagement Networking - Rodrigo - Set/26` e `Engagement Networking - Tiago - Set/26`);
  - antes de rodar as suítes, conferir que nenhum disparo ficou na fila do `pg_net` (#69);
  - religar pelo gesto normal, simulação e depois aplicação, conferindo que o resumo bate com o estado de antes da
    pausa (pessoas, contas, teto e fim);
  - registrar os horários de pausa e retorno. Os embeds de pausa e ativação no Discord são esperados.
</requirements>

## Subtarefas

- [x] 3.1 Reler o corpo vivo da `ob_eng_lead_suppression` e extrair as quatro fontes. *(md5 normalizado `679718…`,
  igual ao `009`; único chamador real é o `ob_eng_tick`.)*
- [x] 3.2 Criar `ob_lead_opt_out` e a suíte dela. Pode acontecer antes da janela, porque nada a chama. *(`021`,
  ensaiada e aplicada; 32/32, e 33/33 depois do review. `020` ampliada: 11/11.)*
- [x] 3.3 Preparar o patch da supressão e capturar o resultado atual dela sobre os leads das rotinas e sobre o lote
  sintético. *(`022` ensaiado com a suíte numa transação desfeita: 14/14. Captura das 12:35 sobre os 744 leads das rotinas
  e os 25.483 do banco; o lote sintético ficou como cópia congelada do corpo de antes, dentro da suíte.)*
- [x] 3.4 Pedir a autorização, abrir a janela, pausar as rotinas e conferir a fila do `pg_net`. *(Karime autorizou pausar
  já, dentro da janela comercial. Pausa às 12:46:19 UTC; fila vazia, nada em voo.)*
- [x] 3.5 Aplicar o patch e provar a equivalência. *(Guarda e prova da migration passaram; hashes iguais aos das 12:35;
  `022` 14/14 com o patch no ar.)*
- [x] 3.6 Rodar as suítes 008–016 do v1 a partir dos arquivos. *(008–014 e 016 verdes; 015 não executável.)*
- [x] 3.7 Religar as rotinas e fechar a janela. *(Simulação igual à captura; religadas às 13:05:12 UTC.)*
- [x] 3.8 Snapshot, `INDEX.md` e contratos. *(`021`, `022`, nota no `009`; contratos #131–#133.)*

## Detalhes de implementação

Ver `techspec.md` § "Máquina de estados do passo" (item 1, por que não usar o motivo único), § "Ordem de construção"
(item 3) e § "Dependências técnicas" (janelas). A definição atual está em `../../009_ob_eng_tick.sql`, e as asserções
que exercitam cada fonte sozinha e a equivalência com a 008 estão em `../../009_ob_eng_tick.test.sql` (#53). O snapshot
novo passa a ser a referência da `ob_eng_lead_suppression` na conferência arquivo = banco (#111).

## Critérios de sucesso

- Cada uma das quatro fontes, sozinha, marca o lead, e o lead de empresa bloqueada com opt-out é devolvido.
- A `ob_eng_lead_suppression` devolve exatamente o mesmo resultado de antes, para todos os leads das rotinas e para o
  lote sintético.
- Suítes 008–014 e 016 verdes a partir dos arquivos. A 015 fica registrada como **não executável** enquanto não houver
  conta BR ativa (em 2026-09-14 as 3 contas `br` estavam inativas), nunca como aprovada.
- Rotinas religadas com o mesmo resumo de antes, e nenhuma reação saiu durante a janela.

## Testes da tarefa

- [x] **Testes unitários** (banco) — cada fonte sozinha, com as outras em falso; `ob_suppression` por cada `reason`
  aceito; lead sem fonte não volta; lead de empresa bloqueada com opt-out volta; array vazio, `NULL` e ids duplicados;
  grants. *(`021`, 32/32.)*
- [x] **Testes de integração** — equivalência da `ob_eng_lead_suppression` antes e depois; md5 normalizado fora do
  predicado trocado; suítes 008–016 do v1 na janela; asserção de equivalência com a 008 (#53); blindagem de catálogo.
  *(`022` 14/14; 008–014 e 016 verdes, 015 não executável; `009`/77 e `021`/28; `020` 11/11; `019` 50/50.)*
- [x] **Testes E2E** — não se aplica.

## Arquivos relevantes

- `techspec.md` § "Máquina de estados do passo", § "Ordem de construção" e § "Dependências técnicas".
- `../../009_ob_eng_tick.sql` e `../../009_ob_eng_tick.test.sql` — definição atual e asserções de cada fonte.
- `../../008_ob_eng_load_targets.sql` — o outro lado do par simétrico (#53).
- `../../README.md` — contratos #35, #41, #53, #60, #69, #84 e #111.
- `../../GO-LIVE.md` § 3.2 (suítes que recusam rodar com rotina ativa) e § 4 (parada de emergência).
- **Criados:** `../../021_ob_lead_opt_out.sql` + `.test.sql` · `../../022_ob_eng_lead_suppression_opt_out.sql` +
  `.test.sql`. **Alterados:** `../../020_ob_li_funcoes_blindagem.test.sql` (asserção 11) · `../../009_ob_eng_tick.sql`
  (só a nota de corpo superado).

---

## Resultado (2026-09-16)

**Status: concluída.** A supressão da rotina do v1 tira o opt-out do dono único, com o mesmo resultado para todo lead,
e as duas rotinas voltaram ao ar com o mesmo resumo de antes.

### Migrations aplicadas em `pbvjsixlqnuzcnqahbxu`

| Migration | Espelho | O que fez |
|---|---|---|
| `ob_lead_opt_out_v1` | `021_ob_lead_opt_out.sql` | Cria `ob_lead_opt_out(uuid[]) returns setof uuid`: as quatro fontes do #35, sem prioridade de motivo. Inerte até o patch |
| `ob_eng_lead_suppression_opt_out_v1` | `022_ob_eng_lead_suppression_opt_out.sql` | **Função viva da rotina do v1.** Guarda (corpo vivo = `679718…`), corpo novo, prova (corpo = `b9fc8491…` e recorte fora do predicado = `656c58f6…`), comentário e grants |

**Onde os arquivos diferem do texto aplicado, e por quê** (os corpos das duas funções batem por md5 normalizado):
- **`021`:** só comentário de cabeçalho — "asserção 26" virou "28", e o bloco sobre as duas propriedades de que o tick
  depende veio do review (m3).
- **`022`:** a guarda e a prova passaram a conferir também atributos e grants, e a prova foi para depois dos grants
  (review, m2). Corpo, comentário e grants são os aplicados. As duas partes novas foram rodadas contra o banco e
  passaram; os canários de `alter function` e de `grant` foram recusados.

### As quatro fontes, extraídas do corpo vivo (3.1)

1. `ob_leads.do_not_contact or ob_leads.unsubscribed` (os dois `NOT NULL`, sem armadilha de `NULL`);
2. `ob_enrollments.status in ('unsubscribed','do_not_contact')`;
3. `ob_activities.event_type in ('enrollment_stopped_unsubscribe','enrollment_stopped_complaint')`;
4. `ob_suppression` com `type='email'` e `reason in ('unsubscribe','complaint','manual')`, contra o e-mail do lead em
   minúsculas e sem espaço nas pontas.

A refatoração tirou **três pedaços** do corpo da supressão, todos só do opt-out: a coluna `opt_out` da CTE `base`, a CTE
`sup` e o miolo da CTE `parou`, que virou `select o.lead_id from public.ob_lead_opt_out(p_lead_ids) as o(lead_id)`.

### Decisões desta tarefa

1. **O arquivo `022` é a migration, com guarda e prova dentro** (contrato #132). A alternativa do #84 (derivar por
   `regexp_replace` e checar o md5 contra o arquivo) exigiria dois textos do mesmo patch. Aqui um só texto recusa corpo
   vivo divergente, grava o corpo inteiro (que o `drift.py` lê) e prova no banco que só o predicado mudou.
2. **Equivalência por cópia congelada, não por hash de antes e depois.** O hash compara instantes diferentes; a cópia
   congelada em `pg_temp` é comparada com o corpo vivo **num statement só** (mesmo snapshot), linha a linha, em **todos**
   os 25.483 leads reais do banco. Os hashes das 12:35 e 12:47 também bateram, como prova adicional.
3. **Tipos `domain` e `linkedin_url` de `ob_suppression` ficaram fora, e a suíte fixa isso** (asserções 16, 17 e 33 da
   `021`). A tarefa pede "sem mais nem menos", só existem linhas `email` hoje, e alargar muda os dois lados do par
   simétrico (#53).
4. **`020` cobre a função nova pelo nome**, com qualquer sobrecarga futura. O escopo por prefixo `ob_li_*` não a pegaria.

### A janela de manutenção

| Momento (UTC) | O que aconteceu |
|---|---|
| 12:35:52 | Captura de antes: 744 leads das rotinas → 1 suprimido (`5b1ed20d…`); 25.483 leads → 140 (33 opt-out, 97 responderam, 10 bloqueados; `d23ccf40…`) |
| 12:42 | Pergunta à Karime: janela comercial das contas abre às 13:00. **Ela escolheu pausar já**, dentro do horário |
| 12:46:11 | Estado de antes da pausa: Rodrigo 368 pessoas, Tiago 370; teto 80; curtir; 20 dias; fim 02/10 00:27 e 00:26; triagem ligada; 3 por pessoa, 1 por dia; 87 e 76 reações no ar |
| 12:46:19 | `ob_eng_stop(…, 'pausar')` nas duas, com simulação antes; 0 disparo em voo; avisos postados às 12:46:20 |
| 12:46:37 | Fila do `pg_net` vazia, 0 rotina ativa, 0 alvo travado |
| ~12:47 | Patch aplicado; hashes dos dois recortes **iguais** aos das 12:35 |
| 12:49 · 12:59 | Ticks do cron rodaram sem erro com as rotinas pausadas |
| 12:47–13:04 | `022` e as suítes 008–016, todas do arquivo |
| 13:05:01 | Simulação da ativação: **igual à captura das 12:46**, campo a campo, sem aviso |
| 13:05:12 | `ob_eng_activate(…, false)` nas duas; avisos de ativação postados às 13:05:12 |

**Nenhuma reação saiu durante a pausa:** zero linha do registro das duas rotinas com `reacted_at` ou `updated_at`
entre 12:46:19 e 13:05:13, zero evento em `ob_eng_events`, e as 163 reações no ar continuaram 163. A pausa durou 19
minutos, e as rotinas ficaram fora dos 5 primeiros minutos da janela comercial de hoje.

### Suítes (rodadas do arquivo, com o md5 do texto impresso pelo banco — #90/#110)

| Suíte | Placar |
|---|---|
| `021_ob_lead_opt_out.test.sql` | **33/33** depois do review (na janela, 32/32) |
| `022_ob_eng_lead_suppression_opt_out.test.sql` | **14/14** depois do review (na janela, 14/14) |
| `020_ob_li_funcoes_blindagem.test.sql` | **11/11** depois do review (na janela, 11/11) |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** |
| `008` · `009` · `010` · `011` · `012` · `013` · `014` · `016` | **72/72 · 83/83 · 12/12 · 98/98 · 60/60 · 31/31 · 45/45 · 10/10** |
| `015_roteiro_dados_reais.test.sql` | **não executável** — não rodada: a guarda de SETUP exige a conta BR da Juliana ativa, e a pré-condição foi conferida por consulta (as 3 contas `br` inativas) |

Os md5 estão no `README.md`, "Rodar os testes da 3.0". As suítes 008–016 estão em CRLF no checkout Windows; o md5 de
referência é o da versão LF, igual ao `git HEAD`.

**Um defeito pego pelo ensaio, em teste e não em produção:** `returning id into v_enr[i]` não compila em plpgsql
(elemento de array não é destino de `INTO`). A `021` passou a usar uma variável intermediária.

### Critérios de sucesso

- [x] Cada uma das quatro fontes, sozinha, marca o lead, e o lead de empresa bloqueada com opt-out é devolvido
  (`021`, 01–10 e 19–21).
- [x] A `ob_eng_lead_suppression` devolve exatamente o mesmo resultado de antes, para todos os leads das rotinas e para
  o lote sintético (`022`, 08–12, e os hashes das 12:35 × 12:47).
- [x] Suítes 008–014 e 016 verdes a partir dos arquivos; a 015 registrada como não executável.
- [x] Rotinas religadas com o mesmo resumo de antes, e nenhuma reação saiu durante a janela.

### Achados que valem para as próximas tarefas

- **Um lead real tem opt-out escondido atrás do bloqueio.** Dos 34 leads com opt-out, 1 aparece como
  `empresa_bloqueada` na supressão. Nenhum dos 34 é alvo ativo de rotina hoje. É o caso que a 5.0 cobre ao usar o dono.
- **Para a 5.0 e a 8.0:** o roteiro de patch (#132) e o de janela (#133) estão prontos para reuso. Na 8.0 as rotinas
  terminam em 02/10; depois disso pode não haver o que pausar.
- **O dono não pode ser renomeado nem dropado sozinho**, e tem de devolver uma linha por lead: o tick depende das duas
  coisas e o banco não registra a dependência (#131).

### Resposta ao review (`3_task_review.md`), aplicada em 2026-09-16

Veredito: **APROVADO COM OBSERVAÇÕES** — nenhum problema crítico nem major, 8 menores. O revisor provou a equivalência
por três caminhos independentes (cópia congelada igual byte a byte ao corpo da migration original, hashes das 12:35
reproduzidos com o patch no ar, sonda com duplicatas e `NULL`) e conferiu a janela pelos logs. Nenhum achado tocava
produção; os oito foram tratados, **sem nenhuma escrita em produção**.

| # | Achado | O que foi feito |
|---|---|---|
| m1 | As asserções 16 e 17 da `021` não provavam o filtro `type='email'` (um mutante sem o filtro passava nelas) | Lead 24 com uma linha `domain` cujo valor **é** o e-mail dele; asserção 33. Com o mutante, a suíte cai para **29/33** (33, 24, 28 e 32) |
| m2 | A guarda e a prova da `022` conferiam só o corpo; um `alter function` feito por fora sumiria em silêncio | Guarda e prova conferem atributos; a prova foi para depois dos grants e confere o #117. Rodadas contra o banco: passam. Canários numa transação desfeita: `set search_path` recusado pela guarda, `grant` a `authenticated` recusado pela prova. A sonda também pegou que `format('%s', bool)` dá `t` |
| m3 | O tick depende de o dono existir com esse nome e de devolver uma linha por lead, e isso não estava escrito | Cabeçalho da `021`, contrato #131 e cabeçalho da suíte `021` (22 e 26 são load-bearing) |
| m4 | A `020` incluía o dono pela assinatura exata | Escopo por nome, cobrindo sobrecargas; 11/11 |
| m5 | "No mesmo instante" era mais forte do que o comparador: eram dois statements | O comparador da `022` virou um statement só; textos corrigidos |
| m6 | A 12 contava os sintéticos (25.499); a 11 aceitava vazio contra vazio | A 12 exclui o lote sintético e exige supressão > 0 (agora 25.483 leads, 140 suprimidos, 33/97/10); a 11 soma o lote e exige ≥ 13 |
| m7 | `v_lote` declarada e não usada na `021` | Removida |
| m8 | Registros desalinhados | `tasks.md` marcado; INDEX sem "`017`–`022` aplicadas"; `engajamento/CLAUDE.md` atualizado; a 015 descrita como "não rodada, pré-condição conferida por consulta"; nota no #53 |

**Placares finais, rodados do arquivo salvo depois da última edição:** `021` **33/33** (`1a3a3fae…`), `022` **14/14**
(`b72743fd…`), `020` **11/11** (`1f8d6a4d…`). As funções vivas seguem com o corpo e os atributos de antes do review
(`b9fc8491…` e `6364d204…`).
