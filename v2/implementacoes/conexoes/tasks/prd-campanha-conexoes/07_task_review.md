# Review: Task 7.0 - `ob_cx_build_campaign` e `ob_cx_status`: campanha pausada com a copy fixa

**Revisor**: AI Code Reviewer
**Data**: 2026-10-15 (UTC)
**Arquivo da task**: 07_task.md
**Status**: APROVADO COM RESSALVAS

## Resumo

A 7.0 entrega a etapa que entrega a rodada ao motor:

- `029_ob_cx_status.sql`: `ob_cx_status`, o resumo do RF-30, só leitura;
- `030_ob_cx_build_campaign.sql`: `ob_cx_copy_template_ok` (a trava do token), `ob_cx_build_campaign_exec` (interna) e a
  RPC `ob_cx_build_campaign`, com `dry_run` padrão `true` que roda tudo e desfaz;
- a suíte `030_ob_cx_build_campaign.test.sql` (26/26);
- a campanha de teste `c02d8568…`, pausada, com 2 matrículas e `li_outbox` vazio.

O núcleo está certo, e eu conferi contra o banco e contra o código publicado, não contra a documentação:

- **C1, C2 e M10 se sustentam no código vivo.** O token é `\w` puro (`cx685ec17e_t1`). As três linhas existem por toque.
  O `gen-li-copy` **v38 publicado** resolve `version = stepPv` a partir de `li_outbox_steps.prompt_version`, e o
  `ob_tick` grava esse valor a partir de `content.prompt_id` **do passo** (linha 779). Por isso a 2ª mensagem usa
  `_t2`, mesmo com o `li_outbox` nascendo com `prompt_version = _t1` (linha 588).
- **CX-63 é verdadeiro.** `v_is_first` é o 1º grau por `network_distance` (`ob_tick:618`), e o vencimento por
  `content.days` só é conferido fora dele (`:740`). Com `days = 0`, nem fora do 1º grau o toque espera.
- **CX-62 (correção do M10) é verdadeiro.** `ob_in_window(` aparece uma vez só, no ramo `email` (`:212`). O LinkedIn
  passa só por `ob_li_in_window` (mercado). O `wait` usa `ob_next_sending_day(days, active_days, start_hour, timezone)`
  da campanha, que conta **dias úteis** e retoma às 9h de São Paulo.
- **A mensagem que sai é a aprovada.** O md5 de cada chave gravada em `variables` é conferido contra `copy_md5` antes
  da carga. Na campanha real, os 4 md5 conferem. Depois de carregar, a RPC aborta tudo se `ob_copy_fixa_status` não
  der os três números.
- **Nada sai antes do "sim".** A campanha nasce `paused`, e o `ob_tick` exclui `paused` na seleção e de novo por linha.
  A simulação é limpa: os gatilhos das tabelas tocadas só fazem `UPDATE` local, sem `net`.
- **O desvio do `hard_bounced` se sustenta.** Os 491 leads `hard_bounced` têm e-mail e atividade de e-mail. Quem grava
  a coluna é só `ob_stop_on_bounce`. Herdar a coluna pararia a matrícula LinkedIn inteira (`ob_tick:161`) por um fato
  de e-mail.

Os achados estão **no tempo**: no que pode mudar entre a triagem, a construção e o envio.

1. **Opt-out que chega depois da construção não alcança o lead próprio** (M1). O "lead próprio" cria uma segunda linha
   da pessoa. A supressão é copiada **uma vez**, na construção. Um opt-out gravado depois no lead antigo, inclusive
   durante os 4 dias úteis entre as mensagens, não chega à linha nova. Experimento: `do_not_contact=false`,
   `ob_lead_opt_out` vazio, `ob_is_suppressed=false` e `ob_copy_fixa_status` com `bloqueia=0` e 2 em voo. Nada
   antes da ativação reconfere isso: a 8.0 só pede `ob_copy_fixa_status`.
2. **A construção não reconfere o bloqueio de empresa** (M2). A empresa bloqueada **depois** da triagem é matriculada.
   O experimento deu `blk_matriculado=true`, com `ob_cx_block_match` reconhecendo a empresa. Na rodada real, triagem e
   construção ficaram 4h40 separadas. Numa rodada com planilhas humanas, serão dias.

Os dois só ficam perigosos na ativação (9.0). A campanha existente está pausada e não é para ativar. Por isso o veredito
é **com ressalvas**, e o fechamento de M1 e M2 é **condição para a 8.0/9.0 oferecerem ativar**.

### Reconferido no banco (só leitura, 15/10 ~20:30 UTC)

- **Migrations = arquivos.** `md5(statements)` de `schema_migrations`:
  - `ob_cx_status_v1` (`20261015184715`) `1ecdf8c2…` = `029`;
  - `ob_cx_build_campaign_v1b_invariantes` (`20261015190039`) `d99ad083…` = `030`.

  A `ob_cx_build_campaign_v1` (`03e1d16e…`) é a versão substituída, como o cabeçalho diz. Existe uma assinatura de cada
  função, então a v1 não deixou sobra.
- **Corpos = arquivo.** O `md5(prosrc)` de cada função é igual ao do corpo extraído do disco por `split("$$")`:
  - `ob_cx_status` `33886969…`;
  - `ob_cx_copy_template_ok` `1002c861…`;
  - `ob_cx_build_campaign_exec` `9cf79bf4…`;
  - `ob_cx_build_campaign` `7e92dfcf…`.
- **Suíte.**
  - `query_logs`: `[ARQUIVO md5=411ada54…] PLACAR 030 … 26/26 OK` às 19:07:56 UTC, com `md5sum` do disco =
    `411ada54eacc4d2f973e2e6ad15cb71f`, construção em 797 ms.
  - A rodada anterior (`c5322029…`, 19:04) caiu na 16, como o README diz.
  - `006` 12/12 às 19:09.
  - As duas rodaram **depois** da v1b (19:00:39).
- **Nada vivo mudou.**
  - As 385 funções fora de `ob_cx_*` dão `8d7f72d5…`, e os 10 md5 nomeados são os da asserção 24.
    `ob_copy_fixa_status` = `6dd89c83…`, o mesmo registrado na revisão do plano, antes da 7.0.
  - Fora delas mesmas, ninguém chama as funções novas, e nenhum `cron.job` as chama.
- **Dependências lidas no corpo vivo:** `ob_load_campaign` (`1e0133f6…`), `ob_lead_opt_out` (`7f3a24e8…`),
  `ob_is_suppressed` (`d2df93c8…`), `ob_tick` (`c2445bab…`, linhas 161/212/566/588/618/740/779) e o `gen-li-copy`
  **v38** (`get_edge_function`).
- **Campanha `c02d8568…`.**
  - Estado: `paused`, `America/Sao_Paulo` 9–18 seg–sex, `stop_on_reply`, `li_engagement_steps=false`.
  - Um `ob_campaign_senders` (`WFlzk3…`, sem e-mail) e uma sequência `A`.
  - Passos `{prompt_id, language pt-BR, days 0}` → `wait {days 4}` → `{…_t2}` → `end`.
  - `prompt_configs` `template` `{cx685ec17e_t1}`/`{…_t2}` com limite 482/244 (= `ceil(438×1,1)`/`ceil(221×1,1)`).
  - 2 matrículas `active` na conta, **0 `li_outbox`**.
  - Leads com `people_id`/e-mail nulos, 3 chaves e md5 = `copy_md5`.
  - Registro e evento `campanha_construida` só com números.
- **Escala.** `ob_load_campaign(…, false)` com 811 leads levou **1.611 ms**, porque o dedup por pessoa é O(N²) por
  regex; o `dry_run` dele levou 106 ms. A construção de uma rede de 811 deve ficar em ~2–3 s, abaixo dos 8 s. A
  medida foi feita num bloco desfeito.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `conexoes/030_ob_cx_build_campaign.sql` | ⚠️ Problemas | M1, M2, m1, m2, m3, m4 |
| `conexoes/029_ob_cx_status.sql` | ⚠️ Problemas | m5 |
| `conexoes/030_ob_cx_build_campaign.test.sql` | ⚠️ Problemas | m6 (lacunas que deixam M1/M2/m1 passar) |
| `conexoes/README.md` (CX-61…CX-67, integração, dívidas) · `INDEX.md` · `07_task.md` · `tasks.md` | ⚠️ Problemas | m2 (o que a linha de `ob_suppression` protege), m7 (campanha de teste × CX-26) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

- O texto gravado é o aprovado (md5 por chave).
- O token é substituível.
- A guarda dos três números roda **dentro** da RPC.
- A campanha nasce pausada.
- O `dry_run` não escreve.
- Nenhuma peça viva foi tocada.

### 🟡 Problemas Major

**M1. Opt-out que chega DEPOIS da construção não alcança o lead próprio, e nada reconfere antes de ativar nem entre as
mensagens**
— `030:259-306` (a supressão é calculada uma vez, no plano da construção), `030:386-390` (o lead novo é uma linha
separada) e `08_task.md:55` (a ativação só confere `ob_copy_fixa_status`).

No motor, uma pessoa normalmente tem **uma** linha em `ob_leads` (o dedup da ingestão reaproveita a linha). Por isso um
opt-out marcado nela vale para toda matrícula. A 7.0 cria, de propósito, uma **segunda linha** para a mesma pessoa
(`people_id` nulo; o motivo é o C2 do risco da spec). A herança do C3 copia as marcas **no instante da construção**, e
depois as duas linhas não conversam mais:

- `ob_lead_opt_out` olha só as linhas que recebe;
- o `ob_tick` olha `r_lead.do_not_contact` da linha matriculada (`:161`) e `ob_is_suppressed` por string exata (`:566`);
- `ob_copy_fixa_status` exclui só quem tem a marca **na própria linha**.

O motor não grava `ob_suppression(linkedin_url)` quando alguém pede para parar: `ob_suppression` hoje tem 521 linhas,
todas `email`. Isso não mudou com a 7.0. O ajuste (b) do C3 da revisão do plano ("quando alguém pedir para parar por
LinkedIn, gravar `ob_suppression`") foi atendido só para quem **já** tinha pedido.

Experimento num bloco que termina em `raise exception`:

1. rodada sintética em `revisao2`, construção gravando;
2. **depois**, um lead antigo da mesma pessoa (`http://www.linkedin.com/in/zzrev07-late`, a forma do pool) com
   `do_not_contact=true`.

Resultado:

```
late: lead_novo_dnc=false opt_out_do_lead_novo=false ob_is_suppressed(url_novo)=false
      copia_fixa leads_em_voo=2 bloqueia=0 status_ve_supr=0
```

Ninguém vê o pedido, nem o `ob_cx_status`, nem os três números que a skill vai mostrar no "sim" de ativação. A janela
vai da construção ao último toque: o tempo até a dona ativar, mais 4 dias úteis entre `t1` e `t2`. Um descadastro por
e-mail de outra campanha nesse intervalo **não impede a 2ª mensagem**. A meta "0 mensagens para quem pediu para não ser
contatado" depende disso.

**O que fazer** (nada disso toca função viva):

- **`ob_cx_recheck(p_round_id)`, só leitura.** Rodar de novo, contra os itens `carregado`, o mesmo cálculo do plano: o
  dono do opt-out sobre os leads **antigos** casados pela chave, `supr_url` e, com o M2, o bloqueio de empresa. Ela
  devolve quem passou a ser barrado. A 8.0 chama antes de oferecer ativar e **não oferece** com resultado > 0. A 9.0
  registra o zero.
- **`ob_cx_sync_supressao()`, que só escreve nos leads criados pela feature.** Ela propaga `do_not_contact` dos leads
  antigos para os leads `ob_cx` em voo (os `lead_id` estão em `ob_cx_round_items`), via o cron `ob_cx_*` que já existe
  ou um novo a cada poucos minutos. Isso fecha a janela entre `t1` e `t2`. É função nova, num caminho que o motor não
  lê, e é o que a revisão do plano pedia no C3(b).
- **Caso na suíte.** Construir, marcar o lead antigo, e afirmar que o recheck acusa e que a sincronização marca.

**M2. A construção não reconfere o bloqueio de empresa: empresa bloqueada depois da triagem é matriculada**
— `030:258-306`: o plano reconfere opt-out, `ob_suppression` e CX-26, mas não chama `ob_cx_block_match` (`013:119`)
nem o dono `ob_eng_lead_suppression`. Nenhuma ocorrência de `block` no `030`.

O bloqueio de empresa é a regra "a Luby não prospecta", que inclui cliente e parceiro. A triagem (4.0) o aplica uma
vez. Entre ela e a construção, a rodada passa por nota, revisão 1 humana (planilha), voz, copy e revisão 2 humana
(planilha). Na rodada de teste, foram **4h40** (`triagem_concluida` às 14:57, `campanha_construida` às 19:37). Numa
rodada de verdade, são dias.

O `/bloqueio` ainda oferece a varredura (`ob_block_scan_enrollments`), mas ela olha **matrículas**. Item de rodada não
é matrícula, então a empresa bloqueada nesse intervalo não aparece para ninguém.

Experimento (mesmo bloco desfeito do M1): empresa `Zzrev07 Bloqueada Sistemas` inserida em `block_company` depois de os
itens estarem em `revisao2`.

```
block_match_reconhece=1 | acao=construida matriculadas=2 blk_matriculado=true
```

Depois da construção, a varredura do `/bloqueio` até pegaria o lead novo, mas só pelo nível "provável" (nome, sem
e-mail) e só se alguém a rodar.

**O que fazer:**

- no plano da construção, para cada item, chamar `ob_cx_block_match` com as empresas atuais do perfil e o site, como a
  triagem faz (a regra já é uma só e tem a paridade da `014`). Item barrado sai `suprimido`/`empresa_bloqueada`
  `{fonte: carga}`, sem lead, como o CX-26 já faz;
- incluir o mesmo teste no `ob_cx_recheck` do M1;
- caso na suíte: bloquear depois de `revisao2` → a pessoa não vira lead, e o `ob_cx_status` conta.

### 🟢 Problemas Minor

**m1. O `hard_bounced` não é herdado pela coluna, mas 26 bounces puros chegam como `opt_out` pelo evento que o
`ob_tick` grava**
— `030:275-277` (`parou` = `ob_lead_opt_out`) × `ob_tick:161-169`.

Quando a linha tem `hard_bounced`, o tick grava a matrícula como `do_not_contact` com o evento
`enrollment_stopped_unsubscribe`. Esse é o mesmo evento e o mesmo status que as fontes 2 e 3 de `ob_lead_opt_out` leem
como opt-out. Medido:

- dos **491** leads só com `hard_bounced` (sem `do_not_contact`/`unsubscribed`), **26** são vistos como opt-out pelo
  dono, e **10** deles têm URL de LinkedIn;
- a construção cortaria essas pessoas como `opt_out` e gravaria `ob_suppression(linkedin_url, reason 'manual')`
  **permanente**, por um bounce de e-mail;
- hoje há 0 na rede da dona.

O erro é o oposto do perigoso (corta, não envia), mas contradiz a frase do CX-65 ("bounce não é herdado") e suja a
lista de supressão com uma razão errada. A fixture `zzt30-bnc` da suíte não tem matrícula, então passa sem exercitar
esse caminho.

**O que fazer:**

- registrar no CX-65 que o dono herda essa ambiguidade do tick (é semântica do motor, `#35`);
- na linha de `ob_suppression`, gravar `reason` pela fonte real: `unsubscribe` só com `unsubscribed`; para evento ou
  matrícula, algo como `opt_out_inferido`;
- fixture com matrícula `do_not_contact` gerada por bounce.

**m2. A linha de `ob_suppression` que a construção grava protege o próprio lead, não "o motor"**
— `030:393-396` + `ob_is_suppressed` (`value = LOWER(p_value)`, string exata).

O valor gravado é a URL da rede (`https://www.linkedin.com/in/<id>/`). No pool, **3 de 12.829** leads com URL estão
nessa forma: 12.826 não têm barra final e 10.260 são `http://`. No experimento:

```
supp forma_rede=true forma_pool_http_sem_barra=false forma_https_sem_barra=false
```

Então a 2ª camada vale para o lead criado aqui (que já nasce `do_not_contact`) e para as próximas rodadas `ob_cx`, que
comparam pela chave canônica (`supr_url`). Para lead de CSV/Apollo da mesma pessoa, ela é inócua. O README é honesto
("a URL exata"), mas o cabeçalho do `030` e a `07_task.md` chamam isso de "a trava por valor que o `ob_tick` aplica no
LinkedIn", o que sugere alcance no motor inteiro.

**O que fazer:** gravar também as formas que o pool usa para essa pessoa (as `lower(btrim(linkedin_url))` dos leads
antigos casados), ou ajustar o texto. Tornar `ob_is_suppressed` canônica é proposta para função viva, fora desta
tarefa.

**m3. "Ordem de id = sem deadlock" é falso: duas construções da mesma oferta ao mesmo tempo sempre se travam**
— `030:133` trava a **própria** rodada primeiro; `030:253-256` trava as outras da oferta em ordem de id, **excluindo**
a própria.

A segura A e quer B; B segura B e quer A. O Postgres resolve com `40P01` numa delas, depois do `deadlock_timeout`. O
resultado é seguro (falha fechada, nada é gravado, e a outra vê o `carregado` certo ao reler). Mas a mensagem não é
`22023`, então a skill vai mostrar erro cru.

**O que fazer:** na entrada, travar **todas** as rodadas da oferta, inclusive a própria, numa instrução só com
`order by id`; depois reler a própria. Ou capturar `40P01` e devolver `rodada_concorrente`.

**m4. `p_actor` tem default, então `autor_obrigatorio` só dispara com texto em branco**
— `030:522` (`p_actor text default 'ob_cx_build_campaign'`) e `030:129-131`.

Se a skill esquecer o parâmetro, `ob_campaigns.created_by`, o registro e a trilha ficam com o nome da função, e o
registro de **quem disse "sim"** se perde. Na integração ele foi passado ("Karime Kumagai (sim no chat, 15/10/2026)").

**O que fazer:** sem default; ou recusar o valor default quando `p_dry_run = false`.

**m5. O `ob_cx_status` mostra "em outra campanha" da triagem, não de agora, e com definição diferente do teto**
— `029:73-89` lê `ob_cx_round_items.em_campanha`, gravado na 4.0. `029:129-138` conta as campanhas "no ar" com
`e.status in ('enrolled','active','waiting')`, mas o CX-43 inclui `paused_sender`/`error`.

Depois da construção, o item 9 do RF-30 pode estar dias desatualizado. A estimativa (item 7) conta o total de mensagens
desde o início, não as que faltam, e ignora `restam_hoje`, que ela mesma devolve.

**O que fazer:** calcular o item 9 ao vivo (a definição do `ob_block_scan_enrollments`), ou rotular "na triagem";
alinhar a lista de status; dizer "mensagens no total" na estimativa.

**m6. Suíte: asserções que passam sem provar o que dizem**

- **25** confere o texto `NOT v_is_first`, mas não **o que** `v_is_first` é. Se ele virar "primeiro passo", o CX-63
  muda de sentido e a asserção continua verde. Fixar também a linha 618
  (`upper(COALESCE(r_lo.network_distance,'')) LIKE 'FIRST%'`).
- **13** prova `ob_is_suppressed` só com a URL exata gravada, que é verdadeira por construção. Não prova alcance (m2).
- **14** usa um lead `hard_bounced` sem matrícula, então não exercita o caminho do m1.
- **26** mede com 8 itens. O custo O(N²) do `ob_load_campaign` só aparece com centenas (1,6 s com 811, medido aqui).
  Vale um caso com ≥ 500 itens sintéticos.
- **Nenhum caso cobre o tempo:** opt-out depois da construção (M1) ou bloqueio depois da triagem (M2).

**m7. A campanha de teste prende 2 pessoas reais fora da próxima rodada da mesma oferta**
— `README.md:304` e `:348`.

A rodada `685ec17e` está em `campanha_pausada` (não `abortada`), com os 2 itens `carregado`. Pelo CX-26 e pelo CX-43,
**qualquer** rodada futura de `modernizacao-de-legado` corta essas pessoas como `ja_abordado_nesta_oferta`, inclusive
o piloto da 9.0 na **mesma** conta e rede. Elas nunca receberam nada. Arquivar a campanha (o gesto previsto) não muda
isso, porque o CX-26 olha a fase da rodada.

As 2 matrículas estão `active` com `next_run_at` = 15/10 19:37: uma ativação por engano dispararia as duas no tick
seguinte. Uma delas é a pessoa na Índia com texto em pt-BR. O README já avisa "nunca ativar".

**O que fazer:** registrar que arquivar inclui **abortar a rodada** (a guarda permite sair de `campanha_pausada`), para
liberá-las no piloto; ou registrar que elas ficam de fora de propósito.

## ✅ Destaques Positivos

- **A conferência dos três números mora dentro da RPC**, contra as matrículas de verdade, e aborta tudo. O buraco
  "ativar vazia e carregar depois" do `002` deixa de existir para campanha construída assim: construir e carregar são
  um ato só.
- **A conferência é mais forte que "três números".** Cada passo tem de ter `tokens = [prompt_id]` (o token da própria
  chave), `token_sem_valor = 0` e `leads_conferidos` = matriculados. Os 8 mutantes do executor são recusados pela
  própria RPC, cada um pelo motivo certo.
- **A prova "byte a byte" está no lugar certo**, entre o lead gravado e o `copy_md5` aprovado, antes da carga.
- **O `dry_run` roda o executor inteiro e desfaz.** O número da simulação é o que o real faria, inclusive a carga e os
  três números, e a resposta não carrega id de linha desfeita.
- **O loader é conferido, não confiado.** `errors = 0`, `skipped` = suprimidos, `skipped_pessoa_duplicada = 0` e
  `li_pool_slots = 1`. O `WARNING` engolido do `ob_load_campaign` deixa de virar matrícula a menos em silêncio.
- **CX-62/CX-63 foram decididos lendo o motor**, e a asserção 25 trava a dependência. As duas leituras que eu refiz
  conferem: `ob_in_window` só no e-mail, `days` ignorado para 1º grau.
- **O desvio do `hard_bounced` é a decisão certa**, sustentada por dado (os 491 têm e-mail e atividade de e-mail) e
  escrita como desvio, não escondida.
- **`url_divergente`**: a chave da supressão por valor é conferida antes de gravar (0 divergências nas 811 conexões).
- **UTF-16 contado como o gerador conta** no limite, e `ceil(maior × 1,1)` explícito por toque.
- **Integração com o "sim" da dona**, pausada, com o estado conferível: tudo o que o README afirma sobre `c02d8568…`
  confere no banco.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (nomes em pt-BR por decisão do techspec; regra em plpgsql) | ✅ |
| SQL / Postgres (`security definer` + `search_path` + `lock_timeout`, transação única, `dry_run` default `true`, exec interno sem `EXECUTE` para `service_role`) | ⚠️ (m3: ordem de trava; m4: `p_actor` com default) |
| Contrato com o motor vivo (`ob_tick`, `ob_load_campaign`, `gen-li-copy` v38, `ob_copy_fixa_status`) | ✅ (C1, C2, CX-62, CX-63 conferidos no corpo publicado) |
| RF-21 / CX-59 (texto aprovado = gravado) | ✅ |
| RF-16 / C3 ("0 mensagens para quem pediu para parar") | ⚠️ (M1: só no instante da construção; m1, m2) |
| Bloqueio de empresa | ⚠️ (M2) |
| CX-26 (concorrência) | ⚠️ (m3: falha fechada, mas com `40P01`) |
| RF-30 (`ob_cx_status`) | ⚠️ (m5) |
| Logging / trilha (evento só com números) / LGPD | ✅ |
| Nada vivo muda | ✅ |
| Testes | ⚠️ (26/26 com mutantes; m6) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério da `07_task.md` | Situação |
|---|---|
| Campanha `paused`, 1 sender, cadência, idioma em todo toque, janela explícita, limite > maior texto | ✅ |
| Três linhas por toque; fixture sem `prompt_id` recusada pela RPC | ✅ |
| Token `{cx<8 hex>_t<n>}`, hífen recusado | ✅ |
| `people_id` nulo, texto idêntico por md5, supressão herdada de quem já existia | ✅ no instante da construção; ❌ depois dele (M1) |
| Três números; cada fixture quebrada derruba exatamente um | ✅ |
| `dry_run` não escreve; a carga matricula exatamente as pessoas aprovadas | ✅ à letra; ⚠️ "aprovadas" inclui empresa bloqueada depois da triagem (M2) |
| Nada sai: pausada e `li_outbox` vazio | ✅ |

## Recomendações

1. **M1 + M2, antes de a 8.0 escrever o "sim" de ativação.**
   - `ob_cx_recheck(p_round_id)`, só leitura: opt-out dos leads antigos casados, `supr_url` e bloqueio de empresa,
     contra os itens `carregado`. A skill não oferece ativar com resultado > 0.
   - Na construção, o bloqueio de empresa entra no plano (`suprimido`/`empresa_bloqueada` `{fonte: carga}`).
   - Casos na `030`: opt-out depois de construir e empresa bloqueada depois da triagem.
2. **M1, a parte da cadência (antes da 9.0 ativar):** `ob_cx_sync_supressao`, que propaga o opt-out dos leads antigos
   para os leads `ob_cx` em voo, só nessas linhas. Decidir com a dona se roda por cron.
3. **m7:** decidir com a dona o destino da rodada `685ec17e`. Abortar a rodada libera as 2 pessoas para o piloto;
   arquivar só a campanha não libera.
4. **m1 + m2:** `reason` pela fonte real; também gravar as formas de URL do pool; texto do CX-65 e do cabeçalho do
   `030`.
5. **m3, m4, m5:** trava única em ordem, `p_actor` sem default, item 9 ao vivo.
6. **m6:** fixar a linha 618 do `ob_tick` na asserção 25, fixture de bounce com matrícula, caso de volume.
7. Depois de tratar: re-rodar a `030` no envelope com md5, mais a `006`, e conferir de novo md5 de `schema_migrations`
   = arquivo, `prosrc` = arquivo e as 385 funções fora de `ob_cx_*`.

## Veredito

**APROVADO COM RESSALVAS.** O que a 7.0 se propôs a garantir está garantido e provado no código publicado:

- a copy que sai é a aprovada (md5 por chave);
- o token é substituível pelo `\w` do JavaScript;
- o `prompt_id` está em todo toque, e a 2ª mensagem usa a própria config;
- o intervalo é só o `wait`, em dias úteis de São Paulo;
- a janela que vale é a do mercado;
- nada vivo mudou;
- a campanha nasce e fica pausada, sem `li_outbox`.

As ressalvas são de **tempo**. A supressão e o bloqueio são conferidos uma vez, num instante que pode estar dias antes
da ativação e do último toque. O "lead próprio", exigido pelo C2, quebra a propagação natural do opt-out entre linhas
da mesma pessoa (M1). E a empresa bloqueada no meio do caminho entra (M2).

Nenhuma das duas tem efeito hoje: a única campanha está pausada e não é para ativar. Mas são exatamente a classe
"sair para quem pediu para parar / para quem não se prospecta". **M1 e M2 têm de estar fechados antes de a 8.0 oferecer
ativar e antes de a 9.0 disparar o piloto.**

## Tratamento (15/10/2026, mesmo dia)

Os dois maiores e os sete menores foram tratados; as duas decisões da dona (o cron e a rodada de teste) foram perguntadas e executadas com o "sim" dela. Uma migration delta,
aplicada duas vezes (a segunda com o atalho de desempenho): `031_ob_cx_build_review.sql` — `ob_cx_build_review_v1`
(`c8648150…`) e **`ob_cx_build_review_v1b_rapido`** (`f29657ed…`, o arquivo inteiro; md5 de `schema_migrations` =
disco). Ela é o **estado atual** de `ob_cx_status`, `ob_cx_build_campaign_exec` e `ob_cx_build_campaign`; os arquivos
`029`/`030` ficam como a v1 (o md5 deles segue igual ao das suas migrations). Funções novas: `ob_cx_leads_da_pessoa`,
`ob_cx_carga_vetos`, `ob_cx_recheck`, `ob_cx_sync_supressao`. Nenhuma função, tabela ou gatilho do motor mudou
(asserção 24: as 385 funções fora de `ob_cx_*` com `8d7f72d5…`).

| Achado | O que mudou | Prova |
|---|---|---|
| **M1** opt-out depois da construção | **`ob_cx_recheck(round)`**, só leitura: os vetos **de agora** contra quem está na lista ou carregado com matrícula em voo — `a_parar`, `sincronizaveis`, `pendentes_de_bloqueio`, `por_motivo`; entra também no `ob_cx_status` (`reconferencia`), que é o resumo do "sim". **`ob_cx_sync_supressao(round, actor, dry_run default true)`** marca o lead **próprio** da feature `do_not_contact` (o `ob_tick:161` para a matrícula no tick seguinte), grava `ob_suppression` se o opt-out é explícito e põe o item `suprimido`/`opt_out` `{fonte: sincronizacao}`; só escreve em linhas cujo id está em `ob_cx_round_items.lead_id`. O **cron** que a chama sozinho foi escrito como proposta (escrita automática em lead de gente real) e **instalado com o "sim" da dona**: `032_ob_cx_sync_cron.sql` (`ob_cx_sync_cron_v1`, `b13d3259…`), `ob_cx_sync_supressao` em `25,55 * * * *`. A skill (8.0) continua conferindo o recheck antes de oferecer ativar | `030`/28: lead antigo marcado depois de construir → recheck 1, status 1, sync simulando sem escrita (retrato), sync gravando marca o lead, linha `manual`, evento, `leads_em_voo` 4→3, recheck 0 |
| **M2** bloqueio de empresa na carga | **`ob_cx_carga_vetos(round)`** — a regra da triagem (todas as empresas atuais + site por `ob_cx_block_match`, mais o veredito do dono por lead) para os itens já aprovados; no plano da construção, empresa bloqueada sai `suprimido`/`empresa_bloqueada` `{fonte: perfil, block_company_id, nivel, carga: true}`, **sem lead**. Prioridade do CX-43 (empresa > opt-out > já abordado). Depois de construída, o recheck acusa e o sync **não** escreve (parar é o `/bloqueio`, decisão da dona) — devolve `pendentes_de_bloqueio` e um aviso | `030`/14 (bloqueada depois de `revisao2` não vira lead), `030`/29 (bloqueada depois de construir: recheck 3, sync 0 com aviso), `030`/07 (status antes: 4 opt-out + 1 empresa) |
| **m1** bounce lido como opt-out | os vetos dizem a **marca**: `explicita` (flag `do_not_contact`/`unsubscribed` num lead, ou linha em `ob_suppression`) ou `inferida` (só a matrícula/evento, que o `ob_tick` também grava para bounce). Inferida = lead `do_not_contact` (o dono é quem decide, como na triagem) **sem** linha permanente em `ob_suppression`; `reason` pela fonte real (`unsubscribe` só com `unsubscribed`) | `030`/13 (fixture `zzt30-inf`: bounce gravado como `do_not_contact` na matrícula → lead parado, sem linha) |
| **m2** alcance da linha de `ob_suppression` | texto corrigido (cabeçalho do `031`, CX-69, dívida): a linha casa por **string exata** — protege o lead criado aqui e as próximas rodadas `ob_cx` (que comparam pela chave), não um lead de CSV da mesma pessoa noutra forma. Gravar as outras formas foi descartado de propósito: estenderia o descadastro de e-mail para campanhas vivas de LinkedIn de outras pessoas sem "sim" | `030`/13 (a forma `https://linkedin.com/in/zzt30-opt` não é pega) |
| **m3** deadlock entre duas construções | o executor trava **todas** as rodadas da oferta, **inclusive a própria**, numa instrução só em ordem de id, e só então relê a própria | corpo do `031` (a suíte é de uma sessão só; concorrência real não cabe nela) |
| **m4** autor default | gravar com `p_actor` vazio **ou** o default `ob_cx_build_campaign` → `autor_obrigatorio` | `030`/02 |
| **m5** status | `em_outra_campanha` tem `fonte: triagem` **e** `agora` (a definição do CX-43, sem a própria campanha); a estimativa conta o que **falta** por matrícula em voo (`mensagens_restantes`, `pessoas_sem_nenhuma`, além de `mensagens_total`). "Outras campanhas no ar" (o teto) continua só com campanhas **ativas** que podem enviar — é outro conceito, registrado no CX-71 | `030`/07, `030`/20 |
| **m6** suíte | 25 fixa também **o que** `v_is_first` é (linha 618) e que há uma atribuição só; 13 e 14 com o bounce matriculado e o alcance; retrato do `dry_run` **só das linhas da fixture** (o global dava falso positivo — ver abaixo); caso de **volume** com 600 pessoas; casos 28/29 de tempo | `030` 30/30 |
| **m7** rodada de teste prende 2 pessoas | perguntado à dona: **rodada `685ec17e` abortada e campanha `c02d8568…` arquivada** com o "sim" dela (15/10); evento `rodada_abortada` | `ob_cx_rounds.phase = 'abortada'`, `ob_campaigns.status = 'archived'` |

**Desempenho, medido.** A chave canônica nos 12,8 mil leads custava ~1,5 s por passada, e o status fazia duas: 4,4 s.
`ob_cx_leads_da_pessoa` casa pelo texto do identificador e só passa pela chave canônica quem tem `%XX`/acento (186
leads); **0 de 12.829** leads com chave ficam fora dos candidatos, e o resultado é igual ao da chave cheia numa amostra
(`030`/27). Status: **1,7 s**. Construção: 10 pessoas em 2,5 s; **600 pessoas em 6,8 s** (`030`/30) — abaixo dos 8 s do
`statement_timeout` de quem chama por PostgREST, mas perto: uma rede de 811 aprovados pode passar. A skill chama por
SQL (sem esse teto); está nas dívidas.

**Suítes depois do tratamento:**

| Suíte | Placar |
|---|---|
| `030` | **30/30** (`ef25b564…`, 21:05 UTC). A rodada anterior (`b34ba531…`, 21:00) parou na 08 com "o dry_run escreveu": o retrato contava tabelas inteiras e rodou em **minuto par**, quando os ticks reais escrevem em `ob_activities`/`li_outbox`. O retrato passou a olhar só as linhas da fixture; a construção em si não mudou entre as duas rodadas |
| `006` | **12/12** (`35bbc9cf…`), com as 4 funções novas no escopo |

Na rodada real (`685ec17e`, campanha `c02d8568…`, pausada, `li_outbox` 0): `ob_cx_recheck` → `a_parar 0`, 2 conferidos.
