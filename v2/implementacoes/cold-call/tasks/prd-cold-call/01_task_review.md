# Review: Task 1.0 - Fila no banco — view `ob_cold_call_queue` e registro de entrega

**Revisor**: AI Code Reviewer
**Data**: 2026-10-13
**Arquivo da task**: 01_task.md
**Status**: APROVADO COM OBSERVAÇÕES

> Review adaptado (CLAUDE.md §3 e §6): não há Git, TypeScript, build nem runner. O objeto do review é o SQL espelhado em `outbound_machine/v2/implementacoes/cold-call/` e o estado do banco `nearsmart` (`pbvjsixlqnuzcnqahbxu`), conferido **somente por leitura** (`select` / `explain analyze` de `select`). O BLOCO 3 da suíte não foi executado por mim (ver "O que não foi verificado").

## Resumo

A entrega cumpre o que a tarefa pede. A view reproduz a régua §7 com **zero diferenças** nas três janelas (rodei o BLOCO 1 literal: 79 / 118 / 299 pessoas em 7 / 14 / 30 dias no momento da execução, iguais par a par, pontos e componentes idênticos; a fila é viva e passou a 300 durante o review, por isso alguns números abaixo citam 300), as 23 asserções somente leitura do BLOCO 2 passam, o contrato de colunas da TechSpec está completo (32 colunas), a view é `security_invoker = true`, `anon` e `authenticated` não têm nenhum privilégio em nada do que foi criado, a RPC é `SECURITY INVOKER`, grava só em `ob_cold_call_deliveries`, tem `dry_run` verdadeiro por padrão e recusa sem o nome de quem opera. As quatro migrações estão em `supabase_migrations.schema_migrations` e batem byte a byte com os espelhos (md5 do arquivo sem a quebra de linha final = md5 do `statements[1]`). Nenhuma delas contém DDL contra objeto que não seja `ob_cold_call_*` / `ob_clean_phone`. Leitura completa medida por mim: **1.156 ms** (meta: 3.000 ms).

Não encontrei problema crítico. Os achados relevantes estão em dois lugares:

1. **A troca do `pk` (decisão 3) tem furos reais**, um deles na RPC: quem a skill leu com o `pk` antigo e registra depois da troca volta em `fora_da_fila` e não é gravado. Hoje 256 das 300 pessoas da fila têm `pk` = `ob_leads.id`, ou seja, vão trocar de `pk`; 51 trocam já no primeiro "religar sem custo" da tarefa 4.0. Não bloqueia a 1.0 isolada, mas precisa estar resolvido antes da primeira execução real da 4.0.
2. **A suíte tem buracos de cobertura justamente onde a view diverge estruturalmente da régua**: o ramo do LinkedIn e o mercado BR/ambíguo passam por vacuidade (zero casos nos dados de hoje), e o ramo de `lead_id` da RPC não tem teste.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `outbound_machine/v2/implementacoes/cold-call/001_ob_cold_call_tabelas_apoio.sql` | OK | 0 (1 atenção para a 4.0) |
| `outbound_machine/v2/implementacoes/cold-call/002_ob_clean_phone.sql` | OK | 1 sugestão |
| `outbound_machine/v2/implementacoes/cold-call/003_ob_cold_call_queue.sql` | Problemas | 6 minor |
| `outbound_machine/v2/implementacoes/cold-call/004_ob_cold_call_register_delivery.sql` | Problemas | 1 major, 1 minor |
| `outbound_machine/v2/implementacoes/cold-call/005_ob_cold_call_fila.test.sql` | Problemas | 1 major, 1 minor |
| Registro de resultados (medição e saída da suíte) | Problemas | 1 major (não encontrado) |
| Banco `pbvjsixlqnuzcnqahbxu` (estado no ar) | OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

#### M1 — RPC perde a entrega de quem trocou de `pk` entre a leitura e o "sim"

**Arquivo**: `004_ob_cold_call_register_delivery.sql`, linhas 62–73.

```sql
    from ob_cold_call_queue q
   where q.pk = any (v_pks);
...
  select coalesce(jsonb_agg(x order by x), '[]'::jsonb) into v_fora
```

A RPC só casa o que recebeu com o `pk` **atual** da fila. A conferência por `lead_id` (linhas 75–78 e 89–90) protege a idempotência, não a entrada.

**Cenário concreto.** A skill lê a lista às 9h; a pessoa X não tem `people`, então `pk` = `ob_leads.id`. O enriquecimento da 4.0 roda (cron ou execução manual) e cria/religa a pessoa: o `pk` de X passa a ser o `people_id`. O operador responde "sim" às 11h (ou pede "registra a lista de hoje cedo"). A skill envia o `pk` antigo; `q.pk = any (v_pks)` não acha; X volta em `fora_da_fila` e **não é gravada**. Na próxima lista X aparece como `novo`, embora tenha sido entregue — exatamente o que o RF-11 quer evitar. Até 50 pessoas por execução do enriquecimento (teto da TechSpec).

**Tamanho do problema, medido hoje:** 256 das 300 pessoas da fila têm `pk` = `ob_leads.id`; 51 delas já existem em `people` pelo e-mail e trocam de `pk` na primeira passada de "religar sem custo".

**Correção proposta** — resolver o `pk` recebido para o `pk` atual antes de ler a fila (o `pk` antigo é, por construção, um `ob_leads.id`):

```sql
-- mapa: pk enviado -> pk atual
with enviado as (
  select x as pk_enviado,
         coalesce((select coalesce(l.people_id::text, l.id::text)
                     from ob_leads l where l.id::text = x), x) as pk_atual
    from unnest(v_pks) as x
)
select ... from ob_cold_call_queue q
 where q.pk in (select pk_atual from enviado);
```

`fora_da_fila` passa a listar só o `pk_enviado` cujo `pk_atual` não está na fila. Acrescentar um teste no BLOCO 3: registrar passando o `lead_id` de uma pessoa cujo `pk` é o `people_id` e esperar `na_fila = 1`.

Relacionado, mas por desenho da TechSpec (não é defeito): quem **sai da janela de 30 dias** entre a leitura e o "sim" também volta em `fora_da_fila`. A fila perde cerca de 10 pessoas por dia; com meia hora de intervalo é uma fração de pessoa por lista. Vale só instruir a skill (tarefa 2.0) a registrar logo depois da entrega e a relatar `fora_da_fila` ao operador.

#### M2 — Cobertura da suíte: três ramos passam por vacuidade ou não têm teste

**Arquivo**: `005_ob_cold_call_fila.test.sql`.

1. **Ramo do LinkedIn (BLOCO 1, linhas 74–89; view, linhas 90–97, 102, 107, 113, 120).** É o único ponto em que a view difere estruturalmente da régua (`max(connection_accepted_at)` comparado por janela, em vez de um `distinct` por janela). Por raciocínio é equivalente, mas os dados não exercitam: 349 aceites em 30 dias, **zero** com abertura real (`aceitou_li` é falso nas 300 linhas). Trocar `>` por `<` na linha 113 ou 120 da view passaria no BLOCO 1.
2. **Mercado BR e `market_ambiguo` (asserções 9 e 10).** As campanhas BR não têm **nenhum** envio nem evento de e-mail nos últimos 30 dias: as 300 linhas são `us`, nenhuma ambígua. A asserção 9 passa com qualquer implementação que devolva `'us'`; a 10 só confere "não nulo". O `market` do sinal mais recente e a ambiguidade (decisão 4) não têm nenhum caso.
3. **RPC, ramo de `lead_id` (asserção 82).** O teste de "repetir não duplica" repete os mesmos `pk`; quem pega é o `d.pk = f.pk`. O ramo `d.lead_id = f.lead_id` — a razão de existir da decisão 3 — nunca é exercitado. O mesmo vale para o casamento do controle por `people_id` (view, linha 174): só `pk` e `lead_id` têm caso (asserções 30–35).

**Cenário de falha.** Uma regressão em qualquer um desses três pontos passa pela suíte inteira e só aparece quando os dados mudarem (primeiro lead com aceite + abertura; primeira campanha BR com abertura; primeira execução da 4.0).

**Correção proposta** — casos novos no BLOCO 3, dentro do mesmo bloco desfeito:

- inserir um aceite em `li_outbox` para uma pessoa da fila com abertura real há mais de 14 dias e esperar `aceitou_li = true`, `pts_30d` +2, `pts_14d` e `pts_7d` conforme a data do aceite (único trigger de `li_outbox` é o `set_updated_at`, sem efeito externo);
- inserir uma matrícula de teste numa campanha BR para um lead da fila e esperar `market_ambiguo = true` com `market` inalterado;
- inserir uma entrega com `pk` diferente e `lead_id` igual no lote `zz-lote-1` **antes** de registrar, e esperar `ja_registrados` contando essa pessoa;
- inserir uma linha de controle só com `people_id` preenchido e esperar o `phone_status` correspondente.

#### M3 — Medição de desempenho e resultado da suíte não estão registrados

**Onde**: `outbound_machine/v2/implementacoes/cold-call/` (só os cinco `.sql`); `smoke-tests.md` e `INDEX.md` não citam cold call; `01_task.md` e `tasks.md` seguem com as caixas desmarcadas.

O critério de sucesso diz "leitura abaixo de 3 s, **medida e registrada**" e as subtarefas 1.10 e 1.11 pedem o registro da medição e das asserções. O arquivo `005` guarda as asserções, mas não o resultado de nenhuma execução nem a medição. Não bloqueia: é um registro de dez minutos.

**Correção proposta**: registrar (no cabeçalho do `005` ou em `smoke-tests.md`, que a task aponta como modelo) data, total de linhas, saída do BLOCO 1, do BLOCO 3 e os tempos do BLOCO 4. Minha medição de hoje, para servir de linha de base: 300 linhas, **1.156 ms** de execução, 17,8 ms de planejamento, 403.365 páginas lidas do cache (zero de disco), com as duas tabelas de apoio vazias.

### 🟢 Problemas Minor

#### m1 — Desempate de `faixa_ultima_entrega` pode acender `subiu_de_faixa` errado

**Arquivo**: `003_ob_cold_call_queue.sql`, linha 184.

```sql
(array_agg(d.faixa order by d.delivered_at desc, d.id desc))[1] as faixa_ultima_entrega
```

Há hoje **um humano em duas linhas da fila** (mesmo e-mail, um lead com `people` em `ligar`, outro sem `people` em `cadencia`). Registrado o lote, ficam duas entregas com o mesmo `delivered_at` e faixas diferentes. Quando a 4.0 religar o segundo lead, as duas linhas viram um `pk` só, as duas entregas casam, e o desempate é `d.id` — um uuid aleatório. Metade das vezes a "última faixa" sai `cadencia` e a pessoa aparece como "subiu de faixa (era cadência)" sem ter subido.

**Correção**: desempatar pela faixa mais quente.

```sql
(array_agg(d.faixa order by d.delivered_at desc,
   case d.faixa when 'ligar_urgente' then 4 when 'ligar' then 3 when 'aquecer' then 2 else 1 end desc,
   d.id desc))[1]
```

#### m2 — `lead_ids` só tem os leads com sinal na janela, não "os leads da pessoa"

**Arquivo**: `003_ob_cold_call_queue.sql`, linhas 67, 164–169, 174, 186.

`lead_ids` é `array_agg(distinct b.lead_id)` sobre `base`, isto é, leads **com evento real em 30 dias**. Três usos dependem dele:

- **Entregas (linha 186).** Humano com leads La e Lb. Entregue como `pk` = La (sem `people`). A 4.0 liga os dois à pessoa P. Semanas depois os eventos de La saem da janela e Lb abre: a linha é `pk` = P, `lead_ids` = {Lb}. A entrega (`pk` = La, `lead_id` = La) não casa por nenhum dos dois critérios e a pessoa volta como `novo`.
- **Controle (linha 174).** Mesmo cenário; aqui o terceiro critério (`c.people_id = l.people_id`) salva, desde que a 4.0 preencha `people_id` na linha de controle.
- **`market_ambiguo` (linhas 164–169).** O comentário diz "os leads da pessoa têm matrícula em campanhas dos dois mercados", mas um lead irmão sem sinal na janela, matriculado no outro mercado, não entra na conta.

Incidência hoje: 5 das 300 pessoas têm outro `ob_leads` com o mesmo e-mail; na base inteira são 395 e-mails com mais de um lead. Nenhum caso de mercado cruzado hoje.

**Correção**: casar também pelos leads da pessoa, não só pelos que têm sinal.

```sql
where d.pk = p.pk
   or d.lead_id = any (p.lead_ids)
   or (l.people_id is not null
       and d.lead_id in (select l2.id from ob_leads l2 where l2.people_id = l.people_id))
```

(`ob_leads.people_id` já tem o índice parcial `idx_ob_leads_people`, então a busca é barata; medir de novo mesmo assim). O mesmo conjunto serve para `amb`. No mínimo, corrigir o comentário da linha 164.

#### m3 — Duplicidade da RPC confere um `lead_id` só; a view casa pelo conjunto

**Arquivo**: `004_ob_cold_call_register_delivery.sql`, linhas 75–78 e 89–90.

`f.lead_id` é o `max(lead_id::text)` da pessoa naquele momento. Humano registrado como `pk` = La no lote B; a 4.0 o funde em P, que também tem Lb (uuid maior). Repetir o lote B com o `pk` novo: `d.pk` (La) ≠ P e `d.lead_id` (La) ≠ `f.lead_id` (Lb) → grava uma segunda linha do mesmo humano no mesmo lote; `unique (pk, batch)` não pega porque o `pk` é outro. Efeito: `ultima_entrega_em` e `faixa_ultima_entrega` passam a ser os da repetição, apagando um eventual destaque de "subiu de faixa".

**Correção**: expor `lead_ids` na view (ou recalcular na RPC) e conferir com `d.lead_id = any (...)`, igual à view. Resolve junto com M1.

#### m4 — Contrato do nulo em `pts_7d` / `pts_14d` não está escrito onde a skill vai ler

**Arquivo**: `003_ob_cold_call_queue.sql`, linhas 99–121 (decisão correta; falta documentar). A TechSpec ("Modelos de dados") não diz nulo nem zero; só o comentário da view diz.

Armadilhas concretas para as tarefas 2.0 e 3.0:

- `order by pts_7d desc` no Postgres põe **nulos primeiro**: as 220 pessoas sem evento em 7 dias sairiam no topo.
- `case when pts_7d >= 5 … else 'cadencia' end` joga os nulos em "cadência": o resumo "pessoas por faixa × janela" contaria 292 pessoas em cadência na janela de 7 dias, em vez das 72 reais, divergindo da tabela da régua §5.
- No CSV o campo sai em branco; o operador pode ler como zero.

**Correção**: registrar na TechSpec e nas tarefas 2.0/3.0 que nulo = "sem evento real naquela janela" (a régua não devolveria a pessoa), que a contagem por faixa × janela filtra `is not null`, e que toda ordenação por essas colunas usa `nulls last`.

#### m5 — `phone_status`: `error` e `found` sem telefone viram `nao_tentado`

**Arquivo**: `003_ob_cold_call_queue.sql`, linhas 142–145 e 172–176.

Para o operador a simplificação é aceitável (o contrato tem quatro valores). O risco está na tarefa 4.0: se `ob_cold_call_enrich_candidates` filtrar por `phone_status = 'nao_tentado'`, quem deu `error` ou `found` sem telefone gravado é reenviado ao Apollo a cada ciclo — até 9 créditos por pessoa por dia útil. A decisão 5 só é segura se a 4.0 decidir pela tabela de controle (`attempted_at` + `p_retry_days`), nunca pela coluna da view.

Dois pontos ligados:

- A ordenação do controle é só `attempted_at desc` (linha 175). Com duas linhas casando (uma por `pk` antigo, outra por `pk` novo), uma tentativa `pending` mais recente esconde um `found` anterior com telefone de reserva. Sugestão: `order by (c.phone is not null) desc, c.attempted_at desc`.
- A tabela é "uma linha por pessoa" com `pk` como chave primária (`001`, linha 7). Quando o `pk` trocar, um `upsert` por `pk` na 4.0 cria a segunda linha da mesma pessoa. A 4.0 precisa atualizar o `pk` da linha existente ou fazer o upsert por `lead_id`.

`found` sem telefone é uma inconsistência (créditos gastos, nada para discar) que hoje fica invisível. Vale uma consulta de monitoramento na 4.0.

#### m6 — Desempenho: a meta é cumprida, mas o plano não "parte dos eventos"

**Arquivo**: `003_ob_cold_call_queue.sql`, linhas 4–5 e 25–51; TechSpec, decisão 2.

O `explain analyze` mostra que o planner parte de **todas as matrículas** (hash de 40.549 matrículas com 29.686 leads) e sonda `ob_activities` por matrícula (39.981 buscas no índice `(enrollment_id, created_at desc)`, 212.821 páginas), e só então busca o envio por `lateral` (12.888 buscas, 173.021 páginas). Não existe índice que permita partir dos eventos da janela (`(event_type, created_at)` não existe sem `campaign_id`). O ganho sobre os 7,8 s vem de não agregar todos os envios, não de partir dos eventos.

Consequências: o custo cresce com o número de matrículas (40,6 mil hoje), não com o de eventos; a medição foi com cache quente (zero leitura de disco) e com as tabelas de apoio vazias; a folga hoje é de 2,6×. Criar índice em `ob_activities` seria tocar no motor, então o caminho continua sendo o plano B da TechSpec.

**Correção**: ajustar o comentário das linhas 4–5 para o que o plano faz de fato; registrar a medição com o número de matrículas ao lado; repetir a medição depois da primeira entrega real e do primeiro lote da 4.0.

#### m7 — Fallback de fuso: qualquer fuso desconhecido vira `us` em silêncio

**Arquivo**: `003_ob_cold_call_queue.sql`, linhas 14–21.

Hoje só existem `America/New_York` e `America/Sao_Paulo`, e 8 campanhas dependem do fallback (7 em Nova York, com 10.274 matrículas; 1 em São Paulo, sem matrícula). Uma campanha futura sem registry e com fuso nulo, `UTC` ou `America/Buenos_Aires` é rotulada `us` sem aviso, e a lista vai para o operador errado.

**Correção** (sem mudar a view): asserção no BLOCO 2 que falha se alguma campanha sem `market` válido no registry tiver fuso fora de uma lista conhecida (as brasileiras + as americanas em uso).

#### m8 — Fragilidades da suíte

**Arquivo**: `005_ob_cold_call_fila.test.sql`.

- **Asserção 26 (linhas 197–199)** chama-se "motor intocado" e prova só que não há FK. Renomear, ou acrescentar a conferência de que nenhuma tabela `ob_*` existente tem índice, trigger ou coluna criados por esta feature (rodei essa consulta: zero).
- **Asserção 84 (linhas 418–422)** confere o corpo da RPC por expressão regular: não vê `execute` dinâmico, `perform` de outra função nem `merge`, e quebra com a palavra `update` num comentário. Serve como alarme, não como prova.
- **Asserções 44, 101 e 110** dependem do estado de produção (nenhuma nota de bloqueio real na fila; tabelas de apoio vazias; nenhum lead da fila sem e-mail). A 110 já avisa; a 44 e a 101 falham por motivo errado no dia em que uma empresa bloqueada tiver alguém na fila. Trocar por comparação com o retrato inicial (`_s0`).
- **Linha 450**: o `update ob_leads set email = null` roda numa linha real de produção. Conferi que `ob_leads` não tem trigger de usuário e que tudo fica na subtransação desfeita, então o efeito é uma trava de linha por alguns segundos e uma tupla morta. É aceitável e está documentado no cabeçalho, mas é a única escrita da suíte numa tabela do motor: vale rodar fora do horário de envio.
- Falta o caso `p_dry_run => null` (o código trata, linha 33 da RPC) e o caso `found` sem telefone (decisão 5).
- `subiu_de_faixa` só é exercitado com faixa atual `ligar` e `cadencia`; `aquecer` e `ligar_urgente` como faixa atual não têm caso.

#### m9 — Nota de HubSpot: "reunião marcada para" uma data que já passou

**Arquivo**: `003_ob_cold_call_queue.sql`, linhas 228–233.

As 39 linhas de `meeting_requests` estão `booked` e **todas com data no passado**. A nota sai "reunião marcada para 12/05/2026", que lê como compromisso futuro, e não há corte de recência. Há uma pessoa da fila com essa nota hoje.

**Correção**: redigir conforme a data — "reunião em DD/MM/AAAA" quando passada, "reunião marcada para DD/MM/AAAA" quando futura.

#### m10 — `ob_clean_phone` não trata dois números no mesmo campo

**Arquivo**: `002_ob_clean_phone.sql`, linha 14.

Em `people.phones` (8.956 preenchidos) há 3 valores com mais de um número, 1 com letras e 1 com aspas no meio. Nenhum está na fila hoje. Fora do escopo da função como especificada; fica como sugestão para a 4.0.

## Decisões atacadas (resposta ponto a ponto)

1. **`pts_7d` / `pts_14d` nulos — mantida.** É a única forma de cumprir o critério "conjunto de pessoas idêntico por janela": a régua devolve na janela de 7 dias quem tem evento real e zero ponto (61 pessoas hoje), e não devolve quem não tem evento (220). Com zero no lugar do nulo os dois grupos ficariam indistinguíveis. O custo é o contrato não escrito (m4).
2. **`lateral` em vez do CTE `s` — equivalente; não achei contraexemplo.** `step_id` nulo: `x.step_id = ev.step_id` não casa, `min()` devolve nulo, `ts - nulo >= 5 min` é nulo e a linha cai, igual ao `join … using` da régua. Evento sem envio: idem. Vários envios do mesmo passo: `min` nos dois lados. Bordas: as duas condições (`created_at` e `ts`) estão nas três janelas, como na régua. Aceite de LinkedIn: `max(aceito_em) > agora − N` equivale a "existe aceite na janela N". O `join camp` é interno, mas é seguro: `ob_enrollments.campaign_id` é `not null` com FK, e `ob_campaign_registry.campaign_id` é `unique`, então não descarta nem multiplica eventos. Incidência dos casos de borda nos 13.329 eventos de 30 dias: `step_id` nulo 0, sem envio 0, mais de um envio 0, `ts` a mais de 1 h do `created_at` 0 — ou seja, a equivalência nessas bordas está provada por raciocínio, não por dado. O que não confere é a descrição do plano (m6).
3. **Troca do `pk` — há furo.** M1 (RPC não resolve `pk` antigo), m1 (desempate), m2 (`lead_ids` parcial) e m3 (duplicidade por um `lead_id` só). Para a pessoa de um lead só — 295 das 300 — o desenho funciona.
4. **Mercado — coerente com a TechSpec, com duas ressalvas.** `market_ambiguo` não olha "todas as matrículas da pessoa", só as dos leads com sinal (m2); o fallback `else 'us'` é silencioso (m7). E nada disso é exercitado: não há evento BR em 30 dias (M2).
5. **`phone_status` — aceitável para o operador, perigoso como filtro de candidatos** (m5).
6. **RPC `SECURITY INVOKER` — confirmada.** ACL no ar: `postgres` (dono) e `service_role` têm `execute`; `anon` e `authenticated` não. `definer` só faria sentido para dar a escrita a um papel sem acesso à tabela, o que não existe aqui; `invoker` é a escolha de menor privilégio e mantém a regra "quem chama precisa ter acesso à fila". Observação para a 2.0: a skill só consegue registrar se o MCP de quem opera estiver em modo de escrita (o papel de leitura do Supabase lê a view, mas não insere).
7. **Nota de bloqueio — conforme o §4 de `bloqueio-empresas.md`.** Domínio quando há e-mail, nome só sem e-mail, `norm_name(b.company_name)` calculado na hora, sem `is_blocked()` nem `name_norm` (conferido também na definição no ar). O filtro `blocked = true` é o mesmo de `ob_block_check_job`. Na prática o nível "nome" é quase inalcançável nesta fila: entrar exige abertura de e-mail, logo o lead tem e-mail (zero leads sem e-mail na fila). Não é defeito; é a regra canônica aplicada a uma fila de e-mail.
8. **Sem FK — concordo.** Uma FK para `ob_leads` ou `people` cria triggers de integridade nessas tabelas e toma trava nelas na criação, o que é tocar no motor; além disso `pk` é polimórfico (lead ou pessoa) e não comporta FK. O preço são órfãos se um lead for apagado: a entrega fica sem dono e a pessoa volta como `novo`. Aceitável.

## Fatos de negócio para o dono (não são defeitos da implementação)

- **Uma pessoa em `aquecer` respondeu à cadência em 04/09**, por outro registro de lead com o mesmo e-mail. A régua exclui por matrícula e não pode ser mudada aqui; `contexto-e-decisoes.md` registrava "zero casos" (a conferência anterior não cruzava por e-mail). Decisão do dono.
- **Um humano aparece em duas linhas** (mesmo e-mail; uma em `ligar` com 4 pontos, outra em `cadencia` com 0). É a unidade de contagem da régua; o "religar sem custo" da 4.0 funde as duas.
- **A lista BR está vazia hoje**: as campanhas BR não têm envio de e-mail nos últimos 30 dias. `/cold-call br` devolve zero pessoas.
- **O rótulo do lote precisa ser único por entrega** (tarefa 2.0): a RPC é idempotente por rótulo, então reusar o mesmo rótulo em outro dia faz a segunda entrega ser tratada como "já registrada".
- **A RPC grava a faixa do momento do registro**, não a do momento em que a lista foi lida (como manda a TechSpec). Quem ganhar um ponto nesse intervalo fica registrado com a faixa nova.

## ✅ Destaques Positivos

- **Equivalência com a régua demonstrada, não alegada**: BLOCO 1 literal com `dif_pontos_ou_conjunto = 0` e `dif_componentes_30 = 0`, incluindo `lead_id` e faixa.
- **Telefone melhor que o especificado**: `coalesce(ob_clean_phone(pe.phones), ob_clean_phone(ctl.phone))` cai na reserva quando `people.phones` é só um apóstrofo; a fórmula da TechSpec não cairia.
- **Segurança fechada de verdade**: `revoke` explícito de `public`, `anon` e `authenticated` em tabelas, view e funções (o padrão do schema `public` no Supabase daria tudo); `service_role` com `select` + `insert` apenas na tabela de entregas; RLS ligada sem policies. Os advisors de segurança do Supabase só acusam o aviso informativo esperado ("RLS sem policy") nas duas tabelas.
- **RPC defensiva**: lista vazia nunca significa "todos", `dry_run` nulo vira verdadeiro, formato validado, nome de quem opera obrigatório, `on conflict do nothing` para corrida, retorno com `fora_da_fila`.
- **`ob_clean_phone` com `search_path = ''`**, imutável, sem ler tabela.
- **Suíte com boas práticas raras**: guarda contra vacuidade (asserção 51), prova de rollback (110), caso do nome com domínio preenchido (prova que `name_norm` não é usado), casos negativos de HubSpot, teste de acesso com `set local role`.
- **Espelhos fiéis**: md5 idêntico entre os quatro arquivos e as quatro migrações aplicadas.
- **Nada do motor foi tocado**: nenhuma das migrações tem DDL fora de `ob_cold_call_*` / `ob_clean_phone`; nenhuma tabela `ob_*` existente ganhou índice, trigger ou coluna; nenhuma view depende da nova.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (SQL: nomes, comentários, rollback documentado) | ✅ |
| TypeScript/Node.js | Não se aplica (CLAUDE.md §3 e §6) |
| REST/HTTP | Não se aplica |
| Logging | Não se aplica |
| React | Não se aplica |
| Régua idêntica (§2, §3, §7) | ✅ |
| Contrato de colunas da TechSpec | ✅ (nulo de `pts_7d`/`pts_14d` a documentar) |
| Segurança (`security_invoker`, grants, RLS) | ✅ |
| Bloqueio canônico (sem `is_blocked()` / `name_norm`) | ✅ |
| RPC (só `ob_cold_call_deliveries`, `dry_run` padrão, nome obrigatório) | ⚠️ (M1, m3) |
| Motor, view legada e `ob_tick` intocados | ✅ (pelo conteúdo das migrações) |
| Testes | ⚠️ (M2, M3, m8) |

## Recomendações

1. **Antes da primeira execução real da tarefa 4.0**: corrigir M1 (RPC resolve `pk` antigo) junto com m3 (duplicidade pelo conjunto de leads), e decidir como a 4.0 trata a linha de controle quando o `pk` troca (m5).
2. **Antes de marcar a 1.0 como concluída**: registrar a medição e o resultado da suíte (M3).
3. **Na mesma migração de correção da view**: m1 (desempate pela faixa mais quente), m2 (casar pelos leads da pessoa) e o comentário de m6.
4. **Na suíte**: os quatro casos de M2 e os ajustes de m8; a asserção de fuso conhecido (m7).
5. **Na TechSpec e nas tarefas 2.0/3.0**: o contrato do nulo (m4), rótulo de lote único, `fora_da_fila` relatado ao operador, registro logo após a entrega.
6. **Levar ao dono**: a pessoa que respondeu por outro lead e está em `aquecer`; a lista BR vazia; o texto da nota de reunião (m9).

## Veredito

**APROVADO COM OBSERVAÇÕES.** A fila está no ar, bate com a régua sem nenhuma diferença, está fechada para `anon` e `authenticated`, e não tocou no motor. A tarefa 2.0 pode começar sobre ela.

Os três itens major não bloqueiam a 2.0, mas têm prazo: M3 fecha a própria 1.0; M1 e a parte de RPC de M2 precisam estar resolvidos antes de o enriquecimento da 4.0 rodar de verdade, porque é ele que troca o `pk` de 85% da fila. Qualquer correção na view ou na RPC é nova migração por `apply_migration`, com o espelho atualizado e os BLOCOS 1 e 2 rodados de novo.

## O que não foi verificado

- **BLOCO 3 da suíte** (grava e desfaz): não executei, por instrução. Tudo o que depende de escrita — inserção real pela RPC, idempotência, `phone_status` com linhas de controle, notas de bloqueio e de HubSpot com dados de teste, negação de acesso com `set role` — foi conferido só por leitura do código e pelo catálogo (ACL, `has_table_privilege`, `has_function_privilege`).
- **BLOCO 4**: não rodei o bloco em si (cria tabela temporária); rodei um `explain (analyze, buffers)` da mesma leitura, uma vez, com cache quente. Não medi cache frio nem com as tabelas de apoio populadas.
- **View legada `cold_call_queue` e `ob_tick` inalterados**: não há retrato anterior para comparar. Verifiquei que as quatro migrações não os citam e que nenhuma tabela `ob_*` ganhou objeto novo. Para referência futura, hoje: md5 da definição da view legada `6f21b4d241bb935c9af91dd5f7ac0991`; md5 do corpo de `ob_tick` `c2445bab260ced0b2e0de57fb0df615c`.
- **"Schema só por `apply_migration`"**: as quatro migrações existem e batem com os espelhos; não há como provar que nada foi aplicado por fora, embora o estado no ar (ACL, `reloptions`, colunas) seja coerente com elas. Não comparei `pg_get_viewdef` com o arquivo (o Postgres normaliza o texto).
- **Ramo do LinkedIn, mercado BR e `market_ambiguo` com dados reais**: zero incidência hoje; equivalência só por raciocínio.
- **Sessão fora de UTC**: `ts::date` depende do fuso da sessão; conferi apenas em UTC (o fuso do banco).
- **Comportamento com a tarefa 4.0**: ela não existe ainda; os cenários de troca de `pk` são deduzidos do código e dos números atuais, não observados.
- **Advisors do Supabase**: li apenas as entradas que citam os objetos novos, não a saída inteira (84 mil caracteres).
- **Memória do agente**: não atualizada, por instrução de não editar nenhum arquivo além deste.


---

## Tratamento dos achados (13/10/2026, por quem executou a tarefa)

Migração `ob_cold_call_006_review_ajustes` (espelho `006_ob_cold_call_review_ajustes.sql`), aplicada depois deste review. Depois dela: bloco 1 com zero diferenças (79 / 119 / 300), bloco 2 com 24 de 24, bloco 4 entre 522 e 570 ms. O bloco 3 rodou com 64 de 66; as duas falhas (56 e 57) eram o valor esperado do próprio teste, corrigido no arquivo e não reexecutado inteiro — detalhe no `README.md` da pasta `cold-call`.

| Achado | O que foi feito |
|---|---|
| **M1** — RPC perde quem trocou de `pk` | **Corrigido na `006`**: a RPC resolve o `pk` recebido (um `ob_leads.id`) para o `pk` atual antes de ler a fila. Teste 85. |
| **M2** — ramos sem teste | **Corrigido na suíte**: LinkedIn (56–58), mercado `br` e ambíguo (45–48), RPC por `lead_id` (86), controle por `people_id` (39). Para isso o bloco 3 passou a inserir duas linhas em `li_outbox` e uma em `ob_campaign_registry`, desfeitas no rollback. |
| **M3** — medição e resultado não registrados | **Corrigido**: `README.md` da pasta `cold-call`, `01_task.md` e `tasks.md` marcados. `INDEX.md` e `smoke-tests.md` do motor ficam para a tarefa 5.0 (documentação). |
| **m1** — desempate de `faixa_ultima_entrega` | **Corrigido na `006`**: em empate de data vale a faixa mais quente. Teste 67. |
| **m2** — `lead_ids` só com leads com sinal | **Corrigido na `006`**: entregas, controle e `market_ambiguo` olham todos os leads do mesmo `people_id`. **Sem teste**: não há hoje, na fila, pessoa com dois leads no mesmo `people_id`. |
| **m3** — duplicidade da RPC por um lead só | **Corrigido na `006`**: confere por `pk`, pelo lead e por qualquer lead da mesma pessoa. |
| **m4** — contrato do nulo em `pts_7d`/`pts_14d` | **Documentado** na TechSpec ("Modelos de dados") e no `README.md`. |
| **m5** — `phone_status` | **Parcial**: a `006` passou a usar a tentativa mais recente para a situação e o telefone de reserva mais recente que existir (teste 34). `error` segue como `nao_tentado`; o risco de reenvio ao Apollo é da 4.0 e ficou registrado como contrato (a RPC de candidatos decide pela tabela de controle). A chave primária do controle continua sendo `pk`. |
| **m6** — o plano não parte dos eventos | **Documentado** (cabeçalho da `006`, TechSpec, `README.md`). Mudar o plano pediria um índice em `ob_activities`, tabela do motor. |
| **m7** — fallback de fuso silencioso | **Corrigido na suíte**: asserção 27. |
| **m8** — fragilidades da suíte | **Parcial**: 26 renomeada; casos novos para `p_dry_run` nulo (87) e `found` sem telefone (29). A 84 segue por regex e a 44/101 seguem dependendo de não haver nota de bloqueio real na fila. Faixa atual `aquecer`/`ligar_urgente` segue sem caso. |
| **m9** — texto da nota de reunião | **Corrigido na `006`**: "reunião marcada (data)". |
| **m10** — dois números no campo de telefone | **Não tratado**: 3 casos em `people`, nenhum na fila. |

Para o dono: a pessoa que respondeu por outro registro de lead, a lista BR vazia e o rótulo único do lote estão em `contexto-e-decisoes.md` (§3, "Execução da tarefa 1.0", e §5).
