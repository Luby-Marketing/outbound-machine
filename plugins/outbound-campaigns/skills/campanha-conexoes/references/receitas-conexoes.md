# Receitas da rodada de conexões — o bastidor de cada fase

Os comandos exatos que a skill `campanha-conexoes` roda. **Nada daqui aparece para o usuário**: ele ouve as
frases de `mensagens-conexoes.md`. O contrato do motor (campanha, sequência, copy fixa, janela) está em
`contrato-motor.md` da skill-base — aqui só o que é desta feature.

**Projeto:** Supabase `pbvjsixlqnuzcnqahbxu` (nearsmart), sempre. SQL por `execute_sql`; edge por `curl`.

## §0 — As peças e as regras que valem para todas as fases

### As RPCs que esta receita chama (assinatura exata, conferida no banco pela suíte `035`)

| RPC | Assinatura |
|---|---|
| `ob_offers_luby_upsert` | `(p_id text, p_name text, p_resolve text, p_setores text[], p_porte_minimo jsonb, p_cargos_decidem text[], p_cargos_influenciam text[], p_sinais jsonb, p_contraindicacoes text[], p_mercados text[], p_by text, p_dry_run boolean)` |
| `ob_offers_luby_disable` | `(p_id text, p_by text, p_dry_run boolean)` |
| `ob_cx_round_create` | `(p_account text, p_offer_id text, p_language text, p_budget_usd numeric, p_created_by text, p_cut_score integer, p_dry_run boolean)` |
| `ob_cx_enrich_plan` | `(p_round_id uuid)` |
| `ob_cx_screen` | `(p_round_id uuid, p_actor text, p_dry_run boolean)` |
| `ob_cx_score_recut` | `(p_round_id uuid, p_cut_score integer, p_actor text, p_dry_run boolean)` |
| `ob_cx_voice_approve` | `(p_voice_id uuid, p_round_id uuid, p_by text, p_dry_run boolean)` |
| `ob_cx_voice_freeze` | `(p_round_id uuid, p_actor text, p_dry_run boolean)` |
| `ob_cx_build_campaign` | `(p_round_id uuid, p_cadencia jsonb, p_nome text, p_actor text, p_dry_run boolean)` |
| `ob_cx_status` | `(p_round_id uuid)` |
| `ob_cx_recheck` | `(p_round_id uuid)` |
| `ob_cx_sync_supressao` | `(p_round_id uuid, p_actor text, p_dry_run boolean)` |
| `ob_copy_fixa_status` | `(p_campaign_id uuid)` |
| `ob_cx_activate` | `(p_round_id uuid, p_actor text, p_dry_run boolean)` |
| `ob_cx_nao_contatar` | `(p_round_id uuid, p_linkedin_url text, p_actor text, p_dry_run boolean)` |
| `ob_cx_setores` | `()` |
| `ob_cx_mercados` | `()` |
| `ob_cx_site_kick` | `(p_secret_name text)` |
| `ob_cx_site_retomar` | `(p_round_id uuid, p_actor text, p_dry_run boolean)` |
| `ob_cx_site_cancel` | `(p_round_id uuid, p_actor text, p_dry_run boolean)` |

**Toda RPC que escreve tem `p_dry_run` com padrão `true`.** Chamar sem ele **simula**. Gravar é sempre
`p_dry_run => false`, e **sempre** depois de simular, relatar e ouvir o "sim". (O `ob_cx_site_kick` não grava
nada da análise: ele só acorda a leitura dos sites — chame **sem argumento**, como na §4.)

**`p_actor` / `p_by` / `p_created_by` é o nome de quem disse "sim"**, perguntado na conversa — nunca o seu, nem
o da skill, nem o e-mail da conta. Use o formato `'<Nome> (sim no chat, DD/MM/AAAA)'`. O banco recusa gravar
com o autor padrão (`autor_obrigatorio`) — **menos o `ob_cx_site_cancel`**, cujo padrão é o nome da edge e que
aceita até 60 caracteres: nele, mande sempre o nome (abrevie o sobrenome se passar de 60).

### As quatro edges

Todas em `https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/<slug>`, `POST`, header `x-li-secret`. O
segredo sai do Vault pela conexão com o banco, nunca de arquivo:

```sql
select decrypted_secret from vault.decrypted_secrets where name = 'LI_PUSH_SECRET' limit 1;
```

O terminal **não guarda variável entre comandos**: cada chamada repete a linha do segredo. Modelo:

```bash
SECRET='<valor do Vault>'; curl -s --max-time 160 -w '\nHTTP %{http_code}\n' -X POST \
  https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/<slug> \
  -H "x-li-secret: $SECRET" -H 'Content-Type: application/json' -d '<corpo>'
```

| Edge | Ações | Padrão |
|---|---|---|
| `ob-cx-list` | `list` | **`dry_run` true**: lista de verdade (é de graça e não visita ninguém), mas não grava |
| `ob-cx-enrich` | `plan` · `start` · `cancel` | `plan` só lê; `start`/`cancel` com **`dry_run` true** |
| `ob-cx-ai` | `score` · `voice` · `copy` | **`dry_run` true**: só projeta |
| `ob-cx-sheet` | `export` · `create-upload` · `import` | `import` com **`dry_run` true** |

**A leitura dos sites não tem edge para a skill chamar.** Ela anda sozinha (o relógio do banco, de hora em hora) e
sai do mesmo "sim" da leitura dos perfis (§4): a skill **acorda** a fila com `ob_cx_site_kick()` logo depois do
`start`, **religa** uma leitura parada com `ob_cx_site_retomar` e **desiste** do resto dela com `ob_cx_site_cancel`
— os três por SQL, na §4.

### O estado da rodada (é por aqui que se retoma — RF-03)

```sql
select round_id, conta, oferta, oferta_versao, language, phase, idade_da_fase, cut_score, campaign_id,
       itens, listado, sem_dado, suprimido, cortado, pontuado, aprovado, removido, copy_pronto, carregado,
       marcados_em_campanha, marcados_ja_respondeu, budget_usd, spent_usd, saldo_usd, acima_do_teto, runs_abertos
  from ob_cx_round_status
 where round_id = '<ROUND_ID>';
```

A fase diz o próximo passo:

| `phase` | Próximo passo |
|---|---|
| `criada` | §3 ler a rede |
| `listada` | §4 o plano e o "sim" — **sempre**, mesmo com os perfis já lidos: o `start` é o que autoriza a leitura dos sites |
| `enriquecendo` | §4 acompanhar perfis e sites; com `completo = true` **e** `autorizado = true` no `plan`, §5 |
| `triada` | §6 nota |
| `pontuada` | §6 corte → §7 revisão 1 |
| `revisao1` | §8 voz |
| `voz` | §9 copy |
| `copy` | §9 continuar o copy → §10 revisão 2 |
| `revisao2` | §11 campanha pausada |
| `campanha_pausada` | §12 resumo → §13 ativar |
| `ativada` | campanha no ar: acompanhar por `/campanha-status`. Campanha **pausada**: retomar é §12 → §13 |
| `abortada` | acabou; para seguir, rodada nova |

### Erro de edge: traduza pela `natureza`

Toda falha de edge volta com `ok: false`, `motivo`, **`natureza`** e `o_que_fazer`. Decida pela natureza:

| `natureza` | O que é | O que a skill faz |
|---|---|---|
| `transitorio` | o provedor ou o banco não respondeu agora | **reler a fase** (abaixo) e tentar de novo em alguns minutos |
| `conta` | a conta do LinkedIn caiu ou foi recusada | reconectar a conta (**nunca recriar** — `contrato-motor.md`, gotcha 4) ou falar com quem administra a Unipile |
| `configuracao` | falta segredo, prompt, crédito ou o banco recusou por contrato | parar e chamar quem mantém o motor, com o `motivo` |
| `dado` | a rodada não está pronta para isso, ou a planilha veio errada | seguir o `o_que_fazer` (cada caso está nas fases abaixo) |
| `provedor` | resposta estranha do provedor | tentar mais uma vez; repetindo, chamar quem mantém o motor |
| `pedido` | a chamada saiu errada (corpo, segredo, id) | erro **seu** — corrigir a chamada, não falar disso ao usuário |

⛔ **Antes de dizer que a rodada não andou, releia a fase** em `ob_cx_round_status`. Num `db_indisponivel` por
timeout do cliente, o banco pode ter terminado o trabalho: a listagem, por exemplo, pode já estar `listada`.

---

## §1 — Conta, oferta e o que já existe (só leitura)

**Contas que podem ser o remetente** (o remetente é sempre o dono da rede — RF-02):

```sql
select s.unipile_account_id, s.display_name, s.market, s.active, s.daily_message_cap,
       m.business_tz as fuso, m.hour_start as inicio, m.hour_end as fim, m.days_mon_fri as seg_a_sex,
       (select count(distinct c.id) from ob_campaign_senders cs join ob_campaigns c on c.id = cs.campaign_id
         where cs.linkedin_account_id = s.unipile_account_id and c.status = 'active') as campanhas_no_ar
  from li_senders s left join li_market_config m on m.market = s.market
 where s.active
 order by s.display_name;
```

**O catálogo de ofertas:**

```sql
select id, name, version, active, resolve, setores, porte_minimo, cargos_decidem, cargos_influenciam,
       sinais_v2 as sinais, contraindicacoes, mercados, updated_by, updated_at
  from ob_offers_luby
 order by active desc, name;
```

`setores` e `mercados` vêm em **código**: para mostrar ao usuário (e para ele escolher, na §2), traduza pelas duas
listas fechadas do catálogo — a ordem dos setores é a da lista, os países pelo nome:

```sql
select s.ordem, s.codigo, public.ob_cx_setor_legivel(s.codigo) as setor
  from unnest(public.ob_cx_setores()) with ordinality as s(codigo, ordem)
 order by s.ordem;
select m.key as codigo, public.ob_cx_pais_legivel(m.key) as pais
  from jsonb_each(public.ob_cx_mercados()) m
 order by 2;
```

`porte_minimo` é por mercado (`{"BR": 200, "US": 10}` = 200 funcionários no Brasil, 10 nos EUA); `sinais` é uma lista de
`{texto, onde, peso}` (`onde`: `perfil` = no perfil da pessoa, `empresa` = no cadastro da empresa, `site` = no site da
empresa; `peso`: `forte` ou `medio`).

**Rodadas abertas** (para oferecer continuar em vez de começar outra) — inclui a que já foi ao ar e está com a
campanha **pausada** (para retomar, §13):

```sql
select s.round_id, s.conta, s.oferta, s.language, s.phase, s.idade_da_fase, s.created_by, s.created_at,
       c.status as status_campanha
  from ob_cx_round_status s left join ob_campaigns c on c.id = s.campaign_id
 where s.phase not in ('ativada', 'abortada')
    or (s.phase = 'ativada' and c.status = 'paused')
 order by s.created_at desc;
```

## §2 — Oferta pela conversa (RF-14) e a rodada

**Cadastrar ou editar** (o mesmo comando; editar sobe a versão só quando o conteúdo muda):

```sql
select ob_offers_luby_upsert(
  p_id => '<id-minusculo-com-hifen>', p_name => '<nome>', p_resolve => '<o que resolve>',
  p_setores => array['<setor da lista>'], p_porte_minimo => '{"<MERCADO>": <funcionarios>}'::jsonb,
  p_cargos_decidem => array['<cargo que decide>'], p_cargos_influenciam => array['<cargo que influencia>'],
  p_sinais => '[{"texto": "<sinal>", "onde": "<perfil|empresa|site>", "peso": "<forte|medio>"}]'::jsonb,
  p_contraindicacoes => array['<contraindicação 1>'], p_mercados => array['<MERCADO>'],
  p_by => '<quem pediu>', p_dry_run => true);
```

Volta `acao` (`criada` · `editada` · `sem_mudanca` · `reativada`), a `version`, a `oferta` como vai ficar e um
`aviso` (a edição só vale da próxima rodada em diante). Gravar: o mesmo com
`p_dry_run => false`. **São obrigatórios** id, nome, o que resolve, setores, cargos que decidem, sinais,
contraindicações, mercados e quem pediu — `oferta_incompleta` lista todos os que faltam de uma vez, para você
perguntar só eles; `p_porte_minimo` e `p_cargos_influenciam` podem ir nulos. Setores só da lista `ob_cx_setores`,
mercados só da lista `ob_cx_mercados` (código do país), sinais com `onde` e `peso`, e contraindicação escrita como
algo que se vê — senão `setor_fora_da_lista`, `mercado_invalido`, `sinal_invalido` ou `contraindicacao_como_ausencia`.

**Da conversa para o comando** (blocos `OFERTA-CAMPOS` e `OFERTA-CONFIRMA`):

| O usuário diz | Vai em | Como |
|---|---|---|
| nome curto | `p_name` | — |
| o que ela resolve | `p_resolve` | uma ou duas frases; é o que a mensagem pode dizer da oferta |
| setores (escolhidos da lista) | `p_setores` | os **códigos** da lista de setores (§1) — mostre os nomes, grave os códigos |
| países que ela atende | `p_mercados` | os códigos dos países (§1), ex. `array['BR','US']` |
| tamanho mínimo da empresa, por país | `p_porte_minimo` | `{"BR": 200, "US": 10}`; só países de `p_mercados`; pode ir nulo (sem mínimo) |
| cargos que decidem a compra | `p_cargos_decidem` | um por item, como o usuário escreveu |
| cargos que influenciam | `p_cargos_influenciam` | idem; pode ir nulo |
| sinais de que a pessoa ou a empresa tem a ver | `p_sinais` | cada um com **onde aparece** (perfil, cadastro da empresa, site da empresa) e **peso** (forte, médio) — pergunte os dois |
| quando não serve | `p_contraindicacoes` | escrito como **algo que se vê** ("a empresa vende desenvolvimento sob demanda"); a frase de ausência ("sem sinal de legado", "não tem TI") é recusada — reescreva com o usuário |
| apelido | `p_id` | minúsculo, sem acento, com hífen; você sugere a partir do nome |

`contraindicacao_como_ausencia` → "essa frase descreve o que a empresa **não** tem; o catálogo só aceita o que dá para ver —
como ficaria dito pelo que ela **faz**?". `setor_fora_da_lista` → mostre a lista de novo. Editar uma oferta que já existe é o
mesmo comando com o mesmo `p_id`: mostre o antes e o depois de cada campo que mudou.

**Desativar** (não apaga e não toca rodada nem campanha que já usa a oferta):

```sql
select ob_offers_luby_disable(p_id => '<id>', p_by => '<quem pediu>', p_dry_run => true);
```

Volta `rodadas_em_andamento` e um `aviso`. Gravar com `p_dry_run => false`.

**Criar a rodada** (conta, oferta, idioma, teto de gasto, corte):

```sql
select ob_cx_round_create(
  p_account => '<unipile_account_id>', p_offer_id => '<id da oferta>', p_language => '<pt-BR|en-US>',
  p_budget_usd => null, p_created_by => '<quem pediu>', p_cut_score => null, p_dry_run => true);
```

`p_budget_usd => null` = o teto padrão (US$ 15) e `p_cut_score => null` = o corte padrão (70) — os dois vêm do
banco e voltam na resposta (`teto_usd`, `corte`). Se o usuário escolheu outro valor, passe o número. Volta
também `rodadas_abertas_da_conta` (diga se for maior que zero). Gravar com `p_dry_run => false` e guardar o
`round_id`.

**O teto limita a leitura dos perfis e a dos sites das empresas** (inclusive a IA que lê os sites). **A nota, o juiz, o
cartão de voz e as mensagens não param no teto** (decisão da dona, CX-49: nenhuma RPC da nota ou da copy confere o saldo) — o
custo de cada uma aparece antes (`CUSTO-NOTA`, `COPY-PARAMETROS`) e entra no gasto da análise (`spent_usd`). Nunca diga que o
teto garante o gasto total, nem faça conta de "quanto sobra para a IA". O teto é fixado aqui e
**não sobe depois** — não existe como mudar o teto de uma análise criada. Antes de ler a rede não dá para saber quanto os sites
vão custar: diga isso, e que a §4 mostra o número antes de gastar (e, se não couber, a saída é uma análise nova com teto
maior). Numa rede que já foi analisada antes, os perfis e os sites lidos há menos de três meses são reaproveitados sem custo.

## §3 — Ler a rede (`ob-cx-list`)

1. **Simular** (lista de verdade, não grava): corpo `{"action":"list","round_id":"<ROUND_ID>"}`.
   Relate `itens` ("sua rede tem N conexões") e `paginas`.
2. Com o "sim": `{"action":"list","round_id":"<ROUND_ID>","dry_run":false}`. Volta `novos`, `relistagem`,
   `marcados_fora_da_rede`, `voltaram_a_rede` e **`queda_suspeita`**.

- **`queda_suspeita: true`** → a rede veio bem menor que a da listagem anterior e **ninguém foi marcado**. Vira
  pergunta (bloco `QUEDA-SUSPEITA`); "relistar" = repetir o passo 2.
- `rede_vazia` (`dado`) → a conta devolveu zero conexões: nunca "não tem ninguém". Conferir a conta.
- `fase_invalida` → a rodada já passou da listagem: releia a fase e siga dela.
- `tempo_esgotado` (`transitorio`) → chamar de novo; a retomada relista do zero e não duplica.

## §4 — Ler os perfis e os sites: tempo e custo ANTES (`ob-cx-enrich` + a leitura do site)

O mesmo "sim" lê os perfis (Apify, sem a sessão da conta) **e** o site de cada empresa (RF-07). O custo dos sites é somado ao
mesmo teto. A leitura deles anda depois do "sim", mas **para entre uma tentativa e outra** e só o relógio de hora em hora a
acorda: é a skill que a acorda a cada volta do usuário (passo 6).

1. **Plano** (só lê): `{"action":"plan","round_id":"<ROUND_ID>"}`. O que vem em `plano`:
   - perfis: `a_buscar`, `perfis.retentar` e `reuso` (quem já tem dado guardado de outra análise — custo zero);
   - **custo máximo dos perfis** (o pior caso da Apify) = `custo_projetado.perfis_usd` + `custo_projetado.empresas_pior_caso_usd`
     (uma empresa nova por perfil — na prática costuma ser menos);
   - **a linha do site**, em `plano.site`: `site.a_ler` (empresas com site a ler), `site.reuso` (com leitura válida — sem custo),
     `site.empresas.sem_site_no_cadastro`, `site.aprofundar_estimado` (as que devem ter o site lido mais a fundo),
     `site.tempo_estimado_s` e `site.mais_espera_do_cron_ate_min`. O custo dos sites é **estimativa**, não limite
     (`custo_projetado.site_usd`): o limite é o teto — cada empresa só entra na leitura com a reserva dela dentro do saldo;
   - `custo_projetado.site_margem_reserva_usd` — a folga que a leitura em andamento prende (até duas empresas ao mesmo tempo,
     cada uma com a reserva inteira);
   - `custo_projetado.total_pior_caso_usd` = perfis no máximo + sites estimados + a folga — **é o número que tem de caber no
     saldo** (`orcamento.cabe_no_teto`); `orcamento.teto_usd`, `orcamento.gasto_usd`, `orcamento.saldo_usd`;
   - `tempo_medido.segundos_estimados` + `tempo_medido.mais_espera_do_cron_ate_min` — o tempo **dos perfis**. Se `tempo_medido`
     vier nulo, não há medição ainda: diga que não sabe e que avisa no primeiro lote;
   - `completo`, `autorizado` e `site.pendencia` — **leia os três juntos**. Antes do "sim", `completo` já é falso quando há site a
     ler (`site.pendencia.nao_autorizada`); depois do "sim", `completo` só fica verdadeiro quando perfis, empresas **e** sites
     acabaram. `completo` sozinho não diz se a leitura começou: é o `autorizado`.
2. **Não cabe no teto** (`orcamento.cabe_no_teto = false`): bloco `TETO-NAO-CABE`, com as duas saídas e uma pergunta:
   - **começar de novo com teto maior** — uma análise nova (§2) com `p_budget_usd` de pelo menos `orcamento.gasto_usd` +
     `custo_projetado.total_pior_caso_usd`, arredondado para cima. Esta análise fica como está (sem gasto); não existe como
     apagá-la nem subir o teto dela;
   - **começar com este teto e parar quando ele acabar** — o `start` com `"limite"` (passo 4): com `limite`, o pior caso do
     `start` conta só os perfis (`limite × (perfil + empresa) + run`) e **não soma o site** — então ele passa, e a leitura dos
     sites anda até o teto e para com a pergunta do passo 7. Diga o custo dos sites à parte, como estimativa.

   **O padrão sugerido é a análise nova com teto maior** (`{teto_sugerido}` = `orcamento.gasto_usd` +
   `custo_projetado.total_pior_caso_usd`, arredondado para cima ao dólar): **sem o site lido, a empresa não é conferida como
   concorrente** — o corte de concorrente da §5 só existe com o site lido (na sessão real da 8.0 foi o maior corte: 9 de 38
   pessoas, todas com confiança alta); quem trabalha num concorrente só sai se o dono tirar na planilha. Seguir com este teto
   faz sentido numa rede pequena, que o dono revisa linha a linha. Diga isso no bloco — nunca só "fica com o LinkedIn". E
   nenhuma conta de "quanto sobra para a IA" (§2: a nota e as mensagens não param no teto).
3. **Simular a largada — SEMPRE, mesmo com os perfis já lidos:** `{"action":"start","round_id":"<ROUND_ID>"}` → `pior_caso_usd`,
   `cabe_no_teto` e `runs`. Com tudo lido, os `runs` voltam `nada_a_fazer` e `autoriza_site: true`: o "sim" só autoriza os sites e
   **não paga a Apify**.
4. Com o "sim" ao custo **e** ao tempo: `{"action":"start","round_id":"<ROUND_ID>","dry_run":false}`. Com `"limite": N`
   (de 1 a 1000), este início lê no máximo N perfis. Na saída "parar quando acabar" do passo 2, use N = `a_buscar` +
   `perfis.retentar` (no mínimo 1): **todos** os perfis entram — perfil faltando segura a triagem — e só a leitura dos sites para
   no teto. ⛔ **Nunca pule o `start`**: sem ele a triagem recusa (`leitura_do_site_nao_autorizada`).
5. **Logo depois do `start` com sucesso, acorde a leitura dos sites** — sem isso, a primeira leitura espera o relógio de hora em
   hora (`site.mais_espera_do_cron_ate_min`):

```sql
select public.ob_cx_site_kick();
```

   Volta `chamado: true` (começou) ou `chamado: false` com `motivo`: `sem_trabalho` (nada a ler — tudo reaproveitado) ou
   `worker_em_voo` (já há uma leitura andando, desta ou de outra análise — esta entra na fila e anda quando aquela terminar:
   diga que a leitura começa depois da outra, não "logo depois do sim"). Nenhum dos dois é erro. `secret_lookup_failed` = transitório (o relógio tenta de novo); `secret_ausente` = configuração.
6. **Acompanhar — relate e devolva a vez.** A colheita dos perfis e a leitura dos sites são do banco, não suas: **nunca
   espere dentro da conversa** (nada de pausar a conversa esperando, nem de conferir de minuto em minuto até acabar). Diga o andamento e que o
   usuário pode sair e voltar (RF-03). **A cada volta**, releia o `plan`: perfis (`perfis.em_andamento`, `perfis.a_buscar`,
   `empresas.a_buscar`), sites (`site.pendencia.pendentes`, `site.pendencia.parada`, `site.fila`) e `completo`; o gasto em
   `ob_cx_round_status` (`spent_usd`).
   **A fila dos sites para entre as tentativas:** uma empresa que precisa ser tentada de novo ganha a próxima tentativa
   minutos depois, e se nesse instante não houver outra para ler, a fila para — quem a acorda é o kick do fim de cada leitura
   ou o relógio de hora em hora (`site.mais_espera_do_cron_ate_min`). Então, **ao voltar, com `site.pendencia.pendentes > 0`,
   `site.pendencia.parada = false` e nada `em_voo` em `site.fila` (`home` e `deep`), acorde a leitura** — o mesmo
   `select public.ob_cx_site_kick();` do passo 5 (idempotente, não gasta). `chamado: true` = andou; `sem_trabalho` com
   pendentes = um site vai ser tentado de novo em alguns minutos (diga isso, e que você adianta quando ele voltar);
   `worker_em_voo` = outra análise está lendo. Na sessão real da 8.0, esses kicks fizeram a leitura acabar em 22 minutos —
   sem eles, o último site esperaria o relógio e ela acabaria em ~82. Explique o andamento só com o que o `plan` traz: não
   consulte tabelas fora destas receitas.
7. **A leitura dos sites parou** (`site.pendencia.parada = true`) — pelo `site.pendencia.parou_por`:
   - `site_credito_esgotado` / `site_configuracao` → **religar depois que quem cuida resolver**. Simule:

```sql
select ob_cx_site_retomar(p_round_id => '<ROUND_ID>', p_actor => '<quem disse sim>', p_dry_run => true);
```

     Volta `servico` (`leitura_do_site` = o serviço que lê os sites; `ia` = o serviço de IA), `causa` (`credito` = o crédito
     acabou; `conta` = a chave ou a conta foi recusada; `configuracao_da_ia` = o serviço de IA não atende o pedido), o `motivo`
     (o código para quem mantém a ferramenta), `parada_em` e `pendentes`. Mostre `SITE-PAROU` e pergunte se quem cuida já
     resolveu. Com o "sim": o mesmo com `p_dry_run => false` e, em seguida, `select public.ob_cx_site_kick();`. O banco não vê a
     conta do provedor: se a causa continuar, a primeira empresa para de novo (paga só a leitura dela) — mostre `SITE-PAROU` de
     novo; não religue sozinho.
   - `site_teto_insuficiente` (`site.pendencia.sem_saldo` > 0) → **o teto acabou no meio**: bloco `SITE-TETO`, com as duas
     saídas — (a) **seguir sem os sites que faltam** (as pessoas dessas empresas seguem só com o LinkedIn): simule e grave o
     cancelamento do resto da leitura

```sql
select ob_cx_site_cancel(p_round_id => '<ROUND_ID>', p_actor => '<quem disse sim>', p_dry_run => true);
```

     (volta `cancelados`, `pendentes`, `em_voo`, `presumido_usd`; gravar com `p_dry_run => false`); ou (b) **começar uma análise
     nova com teto maior** (§2) — **o padrão sugerido**, pelo mesmo motivo do passo 2 (sem o site, ninguém é conferido como
     concorrente). Na (b), o mesmo "sim" encerra a leitura que falta desta análise pelo mesmo `ob_cx_site_cancel` (simule e
     grave) antes de criar a nova — sem isso, esta fica com sites na fila e volta a aparecer como "análise aberta" para
     continuar; diga que ela fica na lista das abertas, sem gasto. `{teto_sugerido}` do `SITE-TETO` = releia o `plan` agora e
     use `custo_projetado.total_pior_caso_usd` (o que esta análise já leu entra sem custo na nova: sobra a estimativa dos sites
     que faltam + a folga), arredondado para cima ao dólar — a análise nova começa com gasto zero, então o gasto desta não
     entra na conta. Religar não resolve a parada pelo teto (`ob_cx_site_retomar` recusa: `parada_pelo_teto`).

| Recusa de `ob_cx_site_retomar` | Faça |
|---|---|
| `fase_invalida` | a análise não está lendo perfis e sites: releia a fase |
| `leitura_nao_autorizada` | não houve o "sim" (ou ele foi cancelado): é o `start` do passo 4, não o religar |
| `parada_pelo_teto` | o teto acabou: bloco `SITE-TETO` |
| `nada_a_retomar` | não é recusa: a leitura está andando |
| `autor_obrigatorio` | erro **seu**: falta o nome de quem disse "sim" |

8. **Parar** (só se o usuário pedir): `{"action":"cancel","round_id":"<ROUND_ID>"}` simula; com `"dry_run":false`, cancela a
   leitura dos perfis **e** a dos sites (a análise deixa de estar autorizada). O que já foi cobrado fica cobrado.

- `teto_insuficiente` (`dado`) → o pior caso não cabe no saldo: o passo 2 (o teto é fixado na criação).
- `relistar_antes` → a última listagem teve queda suspeita: §3 de novo.
- `inicio_incerto` (`transitorio`) → **pare e chame quem mantém o motor**: o teto e as pessoas ficam presos até
  alguém conferir no console da Apify. Não tente de novo.
- `apify_sem_saldo` / `token_recusado` (`configuracao`) → quem mantém o motor.

## §5 — Triagem: supressões e marcas

```sql
select ob_cx_screen(p_round_id => '<ROUND_ID>', p_actor => '<quem pediu>', p_dry_run => true);
```

Volta `total`, `aprovados`, `suprimidos`, `sem_dado`, `por_motivo`, `marcados.ja_respondeu`,
`marcados.em_campanha`, `site.concorrentes`, `site.nao_e_bom_alvo` e `limites.leads_opt_out_sem_linkedin`. Os motivos e o
que dizer (a ordem de corte é: empresa bloqueada, depois concorrente, depois o resto):

| `por_motivo` | Diga |
|---|---|
| `empresa_bloqueada` | "a empresa está na lista de quem a Luby não prospecta" (inclui a própria Luby) |
| `empresa_concorrente` | "o site da empresa mostra que ela vende o mesmo que a Luby (é concorrente)" — o único corte que sai do site |
| `opt_out` | "pediu para não ser contatada, ou está na lista de não contatar" |
| `ja_abordado_nesta_oferta` | "já entrou nesta mesma oferta por outra análise" |
| `sem_empresa` | "não achei a empresa atual no perfil" |
| `fora_da_rede` | "não é mais conexão" |
| `perfil_nao_encontrado` · `enriquecimento_falhou` · `tentativas_esgotadas` | "não consegui ler o perfil" |
| `enriquecimento_cancelado` | "a leitura do perfil foi cancelada" |

`site.nao_e_bom_alvo` **não tira ninguém**: são pessoas cuja empresa o site diz não ser bom alvo — ficam na planilha com o
motivo, e o dono decide linha a linha (RF-21). `site.concorrentes` é o mesmo número de `por_motivo.empresa_concorrente`.
**O corte de concorrente não volta pela planilha** (suprimido não volta — §7): diga isso no bloco `QUEM-NAO-ENTRA`. Se o dono
discordar de algum, anote a empresa e diga que reabrir é com quem mantém o motor (o piso de confiança do corte é decisão em
aberto da dona).
Empresa sem site, com o site fora do ar ou que não deu para ler **não é "não"**: a pessoa segue só com o LinkedIn.

Gravar com `p_dry_run => false` (a rodada vai a `triada`).

| Recusa | Diga / faça |
|---|---|
| `enriquecimento_incompleto` | a leitura ainda não acabou — a mensagem traz quantos perfis, empresas e **sites** faltam: volte ao §4 (passo 6). Com "(a leitura do site parou: …)" no texto, é o passo 7 do §4 |
| `leitura_do_site_nao_autorizada` | "falta autorizar a leitura dos sites": o `start` da §4 (com os perfis já lidos ele não paga a Apify) — nunca pule para a triagem |
| `relistar_antes` | a última listagem teve queda suspeita: §3 |
| `fase_invalida` | releia a fase |

## §6 — Nota e corte (`ob-cx-ai score` + `ob_cx_score_recut`)

1. **Projeção:** `{"action":"score","round_id":"<ROUND_ID>"}` → `restantes` e `custo.projetado_usd` (com
   `custo.base_da_projecao`; `sem_historico` = sem número para projetar — diga isso, não invente).
2. Com o "sim": `{"action":"score","round_id":"<ROUND_ID>","dry_run":false}`. **Enquanto vier
   `reinvocar: true`, chame de novo** com o mesmo corpo (diga "são muitas pessoas, vou em partes"). No fim, a
   rodada vai a `pontuada` e a resposta traz `corte`.
3. **O corte é sugestão** (RF-15). Simule outros valores, **sem pagar a nota de novo**:

```sql
select ob_cx_score_recut(p_round_id => '<ROUND_ID>', p_cut_score => <0-100>, p_actor => '<quem pediu>', p_dry_run => true);
```

Volta `corte_antes`, `corte_depois`, `entram`, `saem` e **`passam`** — é o número que o usuário decide. Gravar
o corte escolhido com `p_dry_run => false` (só com a rodada em `pontuada`).

- `ia_indisponivel` / `nota_sem_lastro` são motivos de quem saiu sem nota: "a IA não conseguiu dar uma nota
  com base no perfil".
- `parametros_nao_suportados`, `modelo_indisponivel`, `sem_credito`, `prompt_ausente` (`configuracao`) → quem
  mantém o motor. `saida_cortada` também. O `prompt_ausente` traz no `detalhe` qual uso faltou (nota, juiz, mensagem):
  é configuração, nunca do usuário.
- **A justificativa** diz se o cargo decide ou influencia a compra e se a empresa está no setor e no tamanho da oferta
  (pelo cadastro e pelo site da empresa); sinal só soma, e a falta de sinal nunca baixa a nota. Pessoa cuja empresa não tem
  o site lido: "o site não disse nada" — nunca "o site diz que não".
- As respostas de `score` (e de `copy`) trazem `prompts` (quais instruções valeram). ⛔ **A skill não troca as instruções
  da IA** nem oferece "voltar para a versão anterior" no meio de uma análise: mudar isso é com quem mantém o motor, e
  misturaria versões numa mesma análise.

## §7 — Revisão 1: a planilha de quem passou (`ob-cx-sheet`, fase `revisao1`)

⛔ **Você nunca abre, lê nem cola a planilha.** O arquivo vai do Storage para o disco e do disco para o
Storage por URL assinada; o servidor é quem lê.

1. **Exportar:** `{"action":"export","round_id":"<ROUND_ID>","fase":"revisao1","lista":"revisao"}` → `linhas`,
   `arquivo`, `url` (vale 1 h). Baixe para a pasta de trabalho, **sem ler o conteúdo**:

```bash
curl -s -o "<pasta-de-trabalho>/<arquivo>" "<url>"
```

   `ninguem_passou` (409) → ninguém acima do corte: o `detalhe` traz `corte`, `faixas` e `fora_por_motivo`
   — volte ao §6 e ofereça outro corte.
2. **A lista de quem ficou de fora, a pedido** (RF-15): o mesmo export com `"lista":"fora"`. Tem as mesmas
   colunas e o **Motivo** no fim — copiar a linha para a planilha da revisão traz a pessoa de volta (se ela foi
   cortada pela nota; suprimido e sem dado não voltam).
3. **A volta:** `{"action":"create-upload","round_id":"<ROUND_ID>","fase":"revisao1"}` → `upload_id` e
   `upload_url` (PUT, 2 h). Suba o arquivo que o usuário indicou, **sem ler**:

```bash
curl -s -w '\nHTTP %{http_code}\n' -X PUT "<upload_url>" -H 'Content-Type: text/csv' --data-binary @"<caminho do arquivo>"
```

4. **Simular:** `{"action":"import","round_id":"<ROUND_ID>","fase":"revisao1","upload_id":"<UPLOAD_ID>"}` →
   `aprovadas`, `iguais`, `editadas`, `removidas`, `reincluidas`, `pendentes`, `rejeitadas`, `nao_aplicadas`,
   `exige_confirmacao`, `nada_mudou`.
5. Com o "sim": o mesmo com `"dry_run":false`. Se o usuário confirmou que quer mesmo tirar mais da metade:
   acrescente `"confirmo_remocao_em_massa":true`. A rodada vai a `revisao1` e o arquivo é apagado do Storage.
   **Leia `avisos`:** com `purga_incompleta`, o servidor não conseguiu apagar agora — o arquivo sai na limpeza
   diária (até 24 h), e é isso que o bloco `APAGAR-COPIAS` diz; não diga "já apaguei".

| Recusa | Diga / faça |
|---|---|
| `planilha_errada` | "esse arquivo não é a planilha da revisão — parece a lista de quem saiu, ou é de outra rodada" |
| `remocao_em_massa` | bloco `REMOCAO-EM-MASSA` — só com o "sim" dele vai `confirmo_remocao_em_massa` |
| `coluna_faltando` | "a coluna #id sumiu — ela é a chave de cada linha; exporte de novo e ajuste sem apagá-la" |
| `arquivo_nao_enviado` | o PUT não chegou: suba de novo |
| `arquivo_purgado` | o arquivo já foi apagado (importado ou com mais de 24 h): `create-upload` novo |
| `pendentes` > 0 | linhas que não entraram (nota inválida, justificativa vazia, `#id` desconhecido): diga quais pelo número da linha e o motivo; a fase não anda até resolver |

**As colunas que são só para ler.** A planilha tem 19 colunas: depois de **Porte** vêm as seis do site da empresa —
Setor, Potencial cliente, Concorrente, Bom alvo, Países e Ofertas que encaixam, todas "(pelo site)" — que o bloco
`PLANILHA-1` explica. **Elas e o Porte são só de leitura:** a volta as reconhece e **não** as manda ao banco. A resposta do
`import` traz **`colunas_so_leitura`** (as que vieram no arquivo): não vazia, diga que mexer nelas não muda nada — **não é
erro**, nada foi recusado nem ficou pendente. Se, por algum caminho, `nao_aplicadas` trouxer `porte` ou uma coluna do site,
**não foi ajuste do dono**: não conte essas linhas como "editadas por você" nem repita a meta de aprovadas sem ajuste como
se fosse dele. Célula do site **vazia = "não dá para saber"** (o site não foi lido, não abriu ou não disse), nunca "não".
"Ofertas que encaixam" começa pela **oferta desta análise**, marcada ("… (oferta desta análise): aderência alta" ou "não
encaixa"), e depois lista só as outras ofertas do catálogo que encaixam. Na lista de quem saiu, o **Motivo** do concorrente
traz a confiança da leitura ("— confiança alta").

## §8 — Cartão de voz (`ob-cx-ai voice`)

1. **Simular:** `{"action":"voice","round_id":"<ROUND_ID>","exemplos":["<mensagem 1>","<mensagem 2>"]}` (os
   exemplos são opcionais; até 10, 2.000 caracteres cada). Se já existe cartão **aprovado** da conta, a resposta
   vem com `reuso: true` e o `cartao` — **nada é lido nem pago**. Com exemplos e cartão aprovado, vem
   `exemplos_ignorados` + `aviso`: pergunte se quer um cartão novo (`"refazer":true`).
2. Com o "sim": o mesmo com `"dry_run":false` → `voice_id`, `status: "rascunho"`, o `cartao` (8 campos) e
   `origem` (quantos posts usou e quantos descartou).
3. **Aprovar é gesto do dono**, depois de ler o cartão inteiro:

```sql
select ob_cx_voice_approve(p_voice_id => '<VOICE_ID>', p_round_id => '<ROUND_ID>', p_by => '<dono da rede>', p_dry_run => true);
```

   Gravar com `p_dry_run => false`. Depois, congelar o cartão na rodada:

```sql
select ob_cx_voice_freeze(p_round_id => '<ROUND_ID>', p_actor => '<quem pediu>', p_dry_run => true);
```

   Gravar com `p_dry_run => false` (a rodada vai a `voz`).

- `sem_material_de_voz` (`dado`) → a conta não tem post próprio e não veio exemplo: peça mensagens.
- `leitura_sem_cota` (`transitorio`) → a conta está lendo para as campanhas no ar: tente mais tarde.
- `cartao_reprovado` → o cartão saiu fora da regra (pago): tente de novo uma vez.

## §9 — Copy individual (`ob-cx-ai copy`)

1. **Simular com os parâmetros:** `{"action":"copy","round_id":"<ROUND_ID>","toques":<1-3>,"limite_caracteres":<100-1000>}`
   → `restantes` e `custo.projetado_usd`. `toques` e `limite_caracteres` andam **juntos**.
2. Com o "sim": o mesmo com `"dry_run":false`. A primeira chamada **fixa** os dois na rodada; as seguintes
   vão **sem** eles (`{"action":"copy","round_id":"<ROUND_ID>","dry_run":false}`). **Enquanto
   `reinvocar: true`, chame de novo.**
3. Quem saiu sem texto: `copy_sem_lastro` ("não achei como escrever sem afirmar o que o perfil e o site da empresa não
   dizem" — a mensagem só pode afirmar sobre a empresa o que está num trecho do site) ou `ia_indisponivel`. Essas pessoas
   **não entram na planilha das mensagens** (a volta recusa uma linha delas: `fora_da_rodada`) e ficam fora desta campanha:
   bloco `SEM-MENSAGEM` — o dono pode falar com elas direto pelo LinkedIn, fora da campanha, ou deixá-las de fora.

- `copy_congelado` / `copy_ja_comecou` (`dado`) → toques e limite já foram fixados: siga sem eles.
- `voz_nao_aprovada` → volte ao §8.
- `copy_em_voo` (`transitorio`) → outra chamada está escrevendo: espere e chame de novo.

## §10 — Revisão 2: a planilha com as mensagens (`ob-cx-sheet`, fase `revisao2`)

O mesmo ciclo do §7, com `"fase":"revisao2"` e **só** a lista `revisao`. Diferenças:

- O export tem uma coluna por mensagem (`Mensagem 1`…) e, **logo antes delas**, a coluna **"Trechos do site (para conferir a
  mensagem)"** (`trechos_site`): os trechos do site da empresa que a mensagem pode citar, cada um com o endereço da página, e a
  data em que o site foi lido. O dono confere cada afirmação da mensagem sobre a empresa contra o trecho **e contra a data** (um
  "lançamos em 2021" lido hoje não é novidade). Vazia = a mensagem não tinha nada do site para citar — se ela afirmar algo da
  empresa, desconfie. A coluna é só de leitura, como as do site (vem em `colunas_so_leitura`). `copy_incompleto` → ainda há
  gente sem texto: §9.
- **Só UTF-8 na volta.** `codificacao_nao_suportada` → "salve pelo Google Sheets (Arquivo → Fazer download →
  CSV) ou, no Excel, como **CSV UTF-8**"; o Excel comum troca o que você digitou fora do português por "?".
- O texto que o usuário reescreve passa pela **regra de formato** (sem emoji, sem hashtag, sem `{` `}`, sem
  começar com `= + - @`, dentro do limite): fora dela a linha fica `pendente` com o motivo e o toque.
- A simulação traz **`maior_texto`** e **`msg_char_limit_sugerido`** — guarde os dois para o §11.
- Gravando, a rodada vai a `revisao2` e cada texto aprovado fica com a sua impressão digital (md5).

## §11 — A campanha pausada (`ob_cx_build_campaign`)

```sql
select ob_cx_build_campaign(
  p_round_id => '<ROUND_ID>',
  p_cadencia => '{"toques": <N>, "intervalo_dias_uteis": <D>}'::jsonb,
  p_nome => '<nome da campanha>', p_actor => '<quem pediu>', p_dry_run => true);
```

- `toques` **tem de ser** o número fixado no §9. Intervalos diferentes entre toques: `"intervalos": [D1, D2]`.
- A simulação **monta tudo e desfaz**: volta `pessoas.matriculadas`, `pessoas.fora_na_carga`, `janela`,
  `cadencia`, `copia_fixa` (`passos_template`, `bloqueia`, `tokens`) e o `resumo` (o mesmo do §12).
- Gravar com `p_dry_run => false`: a campanha nasce **pausada**, com a conta da rodada como único remetente, e
  a rodada vai a `campanha_pausada`. Já construída → `ja_construida`, nada escrito.

| Recusa | Diga / faça |
|---|---|
| `nome_em_uso` | "já existe uma campanha com esse nome" — peça outro |
| `cadencia_invalida` | o número de mensagens não bate com o que foi escrito, ou o intervalo saiu de 1–30 |
| `limite_abaixo_do_texto` | o limite pedido é menor que o maior texto: não passe `msg_char_limit` |
| `ninguem_para_carregar` | todo mundo foi vetado na hora da carga: diga quantos e por quê (`ob_cx_status`) |
| `copia_fixa_nao_confere` | **pare e chame quem mantém o motor** — nada foi gravado |
| `conta_inativa` | a conta foi desligada: quem administra as contas |
| `janela_indefinida` | o mercado da conta não tem horário comercial cadastrado: quem mantém o motor |
| `fase_invalida` | a análise ainda não passou pela revisão 2 (ou já tem campanha): releia a fase |
| `autor_obrigatorio` | erro **seu**: falta o nome de quem disse "sim" em `p_actor` |
| `texto_fora_da_regra` · `texto_divergente` · `url_divergente` · `carga_divergente` | **pare e chame quem mantém o motor** — nada foi gravado |

## §12 — O resumo antes do "sim" (RF-30) e a conferência da copy fixa

```sql
select ob_cx_status('<ROUND_ID>');
select ob_copy_fixa_status('<CAMPAIGN_ID>');
```

Do `ob_cx_status`: `conta`, `oferta`, `pessoas`, `idioma`, `cadencia`, `janela`, `teto_diario`
(`mensagens_por_dia`, `restam_hoje`, `outras_campanhas_no_ar`), `esgota_em` (`dias_uteis_sozinha`,
`dias_uteis_dividindo`, `campanhas_dividindo`), `suprimidos`, `fora_da_lista`, `em_outra_campanha`,
`reconferencia` (`a_parar`, `sincronizaveis`, `pendentes_de_bloqueio`) e `campanha` (`status`, `matriculas`,
`li_outbox`, `copia_fixa`).

Do `ob_copy_fixa_status`, por passo (`passos[]`): `maior_texto` e `msg_char_limit` — os dois números que o
usuário vê.

⛔ **Os três números da copy fixa** (`campanha.copia_fixa` do status):

| Número | Tem de ser | Se não for |
|---|---|---|
| `passos_template` | igual ao número de mensagens (`cadencia.toques`) | a mensagem seria **escrita pela IA na hora**, não a aprovada |
| `bloqueia` | `0` | alguém receberia mensagem **vazia** ou **cortada no meio** |
| `tokens` | um por mensagem, nenhum vazio | a chave não aponta para o texto aprovado |

`bloqueia = 0` **sozinho não prova nada**: sem passo de template ele também dá zero. Os três, sempre.

**`reconferencia.a_parar` tem de ser `0`.** Maior que zero = alguém pediu para parar, ou a empresa foi
bloqueada, **depois** da construção. Opt-out se sincroniza assim (simular, depois gravar com o "sim"):

```sql
select ob_cx_sync_supressao(p_round_id => '<ROUND_ID>', p_actor => '<quem pediu>', p_dry_run => true);
```

Empresa bloqueada (`pendentes_de_bloqueio`) **não** é parada aqui: é o `/bloqueio`.

## §13 — Ativar, ou retomar depois de uma pausa (`ob_cx_activate`)

```sql
select ob_cx_activate(p_round_id => '<ROUND_ID>', p_actor => '<quem disse sim>', p_dry_run => true);
```

A simulação faz **todas** as conferências e devolve `retomada`, `pessoas_que_ainda_recebem`, `copia_fixa` e
`reconferencia`, sem escrever nem travar. Com o "sim" dado **depois** do resumo do §12, grave com
`p_dry_run => false`. A função confere de novo, no instante de ativar, os três números, **o texto de cada pessoa
contra o aprovado** (inclusive de quem estava parado por limite da conta) e a reconferência — e recusa se algo
mudou.

- Rodada em `campanha_pausada` → `acao: ativada`: a campanha vai ao ar, a data entra no registro e a rodada fica
  `ativada`.
- Rodada `ativada` com a campanha **pausada** (alguém pausou) → `acao: retomada`: a mesma conferência, e a
  campanha volta ao ar. **Voltar uma campanha de conexões é sempre por aqui, depois do resumo inteiro** — nunca
  pelo `UPDATE … 'active'` do `sql-receitas.md §7`, que volta sem conferir nada.

| Recusa | Diga / faça |
|---|---|
| `copia_fixa_nao_confere` | "a conferência das mensagens não bateu — a campanha continua pausada" e chame quem mantém o motor |
| `texto_divergente` | "o texto de alguém mudou desde que você aprovou — a campanha continua pausada" e chame quem mantém o motor |
| `reconferencia_pendente` | alguém pediu para parar ou foi bloqueado depois: §12 (sincronizar / `/bloqueio`) e de novo |
| `campanha_nao_pausada` | a campanha não está pausada nem no ar (arquivada ou concluída): releia a fase |
| `ja_tem_envio` | já existe rascunho de envio numa campanha que nunca foi ao ar: **pare** e chame quem mantém o motor |
| `ninguem_para_enviar` | ninguém que ainda possa receber: mostre o resumo |
| `conta_inativa` | a conta foi desligada: quem administra as contas |
| `fase_invalida` | a análise ainda não tem campanha montada: releia a fase |
| `ja_ativada` | não é recusa: a campanha **está** no ar (`status_campanha = active`) |

**Parar depois** — o gesto normal do motor, a qualquer momento:

```sql
UPDATE ob_campaigns SET status = 'paused' WHERE id = '<CAMPAIGN_ID>';
```

Pausar interrompe **só o que não saiu**. Mensagem enviada no LinkedIn **não volta**. Para voltar: §12 e §13.

## §14 — Pedido de não contatar (LGPD — vale nas análises seguintes)

Quando o usuário disser que alguém pediu para não ser contatado (ou que ele mesmo não quer contatar), em
**qualquer** fase. Peça o **link do perfil** da pessoa — nunca procure por nome na planilha. A rodada é a desta
conversa; sem nenhuma em andamento, a mais recente da conta (§1, "Rodadas abertas", ou `ob_cx_round_status`).

```sql
select ob_cx_nao_contatar(p_round_id => '<ROUND_ID>', p_linkedin_url => '<link do perfil>', p_actor => '<quem pediu>', p_dry_run => true);
```

Volta `acao` (`simulado` · `registrado` · `ja_registrado`), `aviso`, `na_rodada`, `conexao_da_conta`,
`status_item`, `matriculas_em_andamento`, `rodadas_a_sincronizar`, `outras_campanhas` e `proximo`.

- **`aviso: pessoa_nao_encontrada`** → a pessoa não é conexão desta conta nem está na análise. **Não diga
  "anotado"**: mostre `PESSOA-NAO-ENCONTRADA` e confirme o link antes de gravar.
- Gravar com `p_dry_run => false`: a pessoa entra na lista de não contatar do motor pelo LinkedIn, que a triagem
  das próximas análises e a montagem da campanha leem.
- `matriculas_em_andamento > 0` → a pessoa já está numa campanha desta rede: rode o `ob_cx_sync_supressao` do §12
  (simular, depois gravar) **em cada rodada de `rodadas_a_sincronizar`**. O que já saiu não volta.
- `outras_campanhas` não vazio → ela segue em campanha do motor **fora** desta análise (e-mail ou LinkedIn de
  lista): esta linha **não** a para lá. Diga em quais (`campanha`), e que parar lá é com quem mantém o motor.
- `status_item` em `pontuado`/`aprovado`/`copy_pronto` → peça para tirar a linha da planilha também; a montagem
  da campanha já a deixaria de fora.
- `url_invalida` → "mande o link do perfil, do jeito que aparece no navegador (linkedin.com/in/…)".
- `url_de_membro` → o link é o código interno do LinkedIn (`/in/ACoA…`, o que vem da caixa de mensagens) e não é
  de uma conexão desta conta: "abra o perfil dela e me mande o link que aparece no navegador".
