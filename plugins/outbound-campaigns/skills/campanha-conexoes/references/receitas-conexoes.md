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

**Toda RPC que escreve tem `p_dry_run` com padrão `true`.** Chamar sem ele **simula**. Gravar é sempre
`p_dry_run => false`, e **sempre** depois de simular, relatar e ouvir o "sim".

**`p_actor` / `p_by` / `p_created_by` é o nome de quem disse "sim"**, perguntado na conversa — nunca o seu, nem
o da skill, nem o e-mail da conta. Use o formato `'<Nome> (sim no chat, DD/MM/AAAA)'`. O banco recusa gravar
com o autor padrão (`autor_obrigatorio`).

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
| `listada` | §4 enriquecer (ou §5 direto, se o `plan` disser `a_buscar = 0`) |
| `enriquecendo` | §4 acompanhar; com `completo = true` no `plan`, §5 |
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
*(Formato 2 do catálogo, adiantado da 8.0 no review da 1.0 de `prd-site-empresa-e-ofertas`; a conversa — `OFERTA-CAMPOS`
e `OFERTA-CONFIRMA` — continua a da 0.7.0 até a 8.0.)*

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

## §4 — Enriquecer: tempo e custo ANTES (`ob-cx-enrich`)

1. **Plano** (só lê): `{"action":"plan","round_id":"<ROUND_ID>"}`. O que vem em `plano`:
   - `a_buscar` e `reuso` (quem já tem dado guardado de outra rodada — custo zero);
   - `custo_projetado.total_pior_caso_usd` (perfis + uma empresa nova por perfil — o pior caso);
   - `orcamento.teto_usd`, `orcamento.gasto_usd`, `orcamento.saldo_usd`, `orcamento.cabe_no_teto`;
   - `tempo_medido.segundos_estimados` + `tempo_medido.mais_espera_do_cron_ate_min` — **é a estimativa de
     tempo**. Se `tempo_medido` vier nulo, não há medição ainda: diga que não sabe e que avisa no primeiro lote;
   - `completo` (tudo enriquecido) e `pode_iniciar`.
2. **Simular a largada:** `{"action":"start","round_id":"<ROUND_ID>"}` → `pior_caso_usd` e `cabe_no_teto`.
3. Com o "sim" ao custo **e** ao tempo: `{"action":"start","round_id":"<ROUND_ID>","dry_run":false}`. Um
   piloto pequeno usa `"limite": N` (quantas pessoas este início pede).
4. **Acompanhar:** a colheita é do cron, não sua. Releia o `plan` (`perfis.em_andamento`, `perfis.a_buscar`,
   `empresas.a_buscar`, `completo`) e `ob_cx_round_status` (`spent_usd`). Pode levar a estimativa inteira: diga
   que o usuário pode sair e voltar (RF-03).
5. **Parar** (só se o usuário pedir): `{"action":"cancel","round_id":"<ROUND_ID>"}` simula; com
   `"dry_run":false`, cancela. O que a Apify já cobrou fica cobrado.

- `teto_insuficiente` (`dado`) → o pior caso não cabe no saldo: **subir o teto é decisão do usuário** e exige
  uma rodada nova (o teto é fixado na criação); ou enriquecer menos com `limite`.
- `relistar_antes` → a última listagem teve queda suspeita: §3 de novo.
- `inicio_incerto` (`transitorio`) → **pare e chame quem mantém o motor**: o teto e as pessoas ficam presos até
  alguém conferir no console da Apify. Não tente de novo.
- `apify_sem_saldo` / `token_recusado` (`configuracao`) → quem mantém o motor.

## §5 — Triagem: supressões e marcas

```sql
select ob_cx_screen(p_round_id => '<ROUND_ID>', p_actor => '<quem pediu>', p_dry_run => true);
```

Volta `total`, `aprovados`, `suprimidos`, `sem_dado`, `por_motivo`, `marcados.ja_respondeu`,
`marcados.em_campanha` e `limites.leads_opt_out_sem_linkedin`. Os motivos e o que dizer:

| `por_motivo` | Diga |
|---|---|
| `empresa_bloqueada` | "a empresa está na lista de quem a Luby não prospecta" (inclui a própria Luby) |
| `opt_out` | "pediu para não ser contatada, ou está na lista de não contatar" |
| `ja_abordado_nesta_oferta` | "já entrou nesta mesma oferta por outra rodada" |
| `sem_empresa` | "não achei a empresa atual no perfil" |
| `fora_da_rede` | "não é mais conexão" |
| `perfil_nao_encontrado` · `enriquecimento_falhou` · `tentativas_esgotadas` | "não consegui ler o perfil" |

Gravar com `p_dry_run => false` (a rodada vai a `triada`). `enriquecimento_incompleto` → ainda há perfil ou
empresa por ler: volte ao §4.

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
  mantém o motor. `saida_cortada` também.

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
3. Quem saiu sem texto: `copy_sem_lastro` ("a IA não conseguiu escrever sem afirmar algo que o perfil não
   mostra") ou `ia_indisponivel`.

- `copy_congelado` / `copy_ja_comecou` (`dado`) → toques e limite já foram fixados: siga sem eles.
- `voz_nao_aprovada` → volte ao §8.
- `copy_em_voo` (`transitorio`) → outra chamada está escrevendo: espere e chame de novo.

## §10 — Revisão 2: a planilha com as mensagens (`ob-cx-sheet`, fase `revisao2`)

O mesmo ciclo do §7, com `"fase":"revisao2"` e **só** a lista `revisao`. Diferenças:

- O export tem uma coluna por mensagem (`Mensagem 1`…). `copy_incompleto` → ainda há gente sem texto: §9.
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
