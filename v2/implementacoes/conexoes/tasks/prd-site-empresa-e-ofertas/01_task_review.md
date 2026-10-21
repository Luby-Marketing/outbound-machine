# Review: Task 1.0 - Catálogo de ofertas estruturado e as 3 ofertas

**Revisor**: AI Code Reviewer
**Data**: 2026-10-21 (UTC)
**Arquivo da task**: 01_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A 1.0 entrega o que a tarefa pede:

- o catálogo `ob_offers_luby` no **formato 2**: `setores` da lista fechada `ob_cx_setores()`, `porte_minimo` por
  mercado, `cargos_decidem`/`cargos_influenciam`, `sinais_v2` `{texto, onde, peso}` e `mercados`. As seis colunas
  vêm juntas ou nenhuma, e `para_quem`/`sinais text[]` ficam como histórico;
- a trilha `ob_offers_luby_events`, gravada pelo upsert e pelo disable;
- o `ob_offers_luby_upsert` **v2**, com a assinatura do techspec e `p_dry_run DEFAULT true` por último. A v1 saiu por
  `rename` e ficou fechada para todos os papéis;
- o `ob_offers_luby_disable`, que agora exige o autor e grava o evento;
- o `ob_cx_round_create`, que congela o formato 2 e recusa oferta no formato 1 (`oferta_formato_antigo`), com o CHECK
  do `offer_snapshot` aceitando os dois formatos;
- as **3 ofertas** no catálogo, a suíte `039` (24/24), as suítes antigas ajustadas e verdes, e os docs.

**Nada de produção quebra.** Nenhuma campanha viva lê o catálogo, as 6 rodadas antigas seguem válidas e a única
rodada do formato 2 (`597cea6c`) foi abortada sem item. Os achados são de **robustez da regra** e de **efeito para
frente**:

1. **O RF-03 deixa passar sinônimos diretos das formas que ele mesmo lista** (M1). "não utiliza", "faltam",
   "ausente", "inexistência de", "nunca teve" e, em inglês, "no …", "has no", "missing", "lacking" e "not using" passam
   como algo "que se vê". É exatamente o modo de falha do piloto que o RF-03 existe para barrar.
2. **O formato 2 afrouxa a barreira de lastro da copy** (M2). A `ob-cx-ai` põe a oferta **inteira** no corpus
   permitido. Com o formato 2 entram números e siglas dos sinais ("12 meses", "desde 1995", "ERP"), e a barreira passa
   a aprovar frase inventada sobre a pessoa ou a empresa. O efeito foi provado com o código publicado. Isso não está
   registrado no README nem na `06_task`.

### Reconferido no banco (só leitura, 21/10 ~03:30–04:30 UTC)

- **Migrations = arquivos.** `md5(statements)` de `ob_offers_luby_v2a_relaxa` (`20261021015814`, `6bcd8a52…`),
  `_v2b_esquema` (`20261021022436`, `ea6c75ba…`) e `_v2c_rpcs` (`20261021022957`, `9e99bdcf…`) é igual ao `md5sum` do
  disco. Os arquivos estão em LF, com 2.477, 12.255 e 30.043 bytes.
- **7 corpos = arquivo.** Extraí os corpos `$$…$$` dos arquivos e comparei com `md5(prosrc)`:
  - `ob_cx_setores` `f17c8600…`;
  - `ob_offers_luby_porte_ok` `b6fc9bd3…`;
  - `ob_offers_luby_sinais_ok` `0219a4ed…`;
  - `ob_offers_luby_ausencia` `7f579707…`;
  - `ob_offers_luby_upsert` `25e8162b…`;
  - `ob_offers_luby_disable` `18f03e16…`;
  - `ob_cx_round_create` `dc2de372…`.

  A `ob_offers_luby_upsert_v1_obsoleta` tem `8652da13…`, o mesmo corpo do `005` e da última migration que o definiu
  (`ob_cx_review_1_0`). Ou seja: o rename preservou o corpo.
- **"Antes" do `round_create` confirmado por `schema_migrations`.** A última definição antes da `039c` é a
  `ob_cx_review_1_0`, com corpo `dcd456b3…`, como a `039c` declara. O `diff` dos dois corpos mostra só duas mudanças:
  o bloco `oferta_formato_antigo` e o `v_snap` do formato 2. **É a mudança mínima.**
- **Blindagem.**
  - As 3 RPCs são `SECURITY DEFINER`, com `search_path=public, pg_temp`, ACL `{postgres, service_role}`.
  - Os 4 validadores são `IMMUTABLE`, com `search_path=""` e a mesma ACL.
  - A obsoleta tem ACL `{postgres=X}` só.
  - `ob_offers_luby_events` tem RLS ligada e `team_read`. `authenticated` tem só `r`, `anon` nada.
  - O Security Advisor não cita nenhum objeto `ob_offers_luby*`/`ob_cx_setores`/`ob_cx_round_create`.
- **CHECKs sem furo de NULL.** `contraindicacoes` é `NOT NULL`. `formato2_completo` (`num_nulls in (0,6)`) e
  `algum_formato` nunca dão NULL. O CHECK do snapshot exige `formato = 2` como jsonb número, e `"2"` (texto) e `3` caem.
- **As 3 ofertas = proposta, 27/27 + "o que resolve".** Comparei md5 por campo (nome, setores, porte, decidem,
  influenciam, sinais `texto#onde#peso` na ordem, contraindicações, mercados) entre o banco e o apêndice JSON da
  proposta: 24/24 iguais. O "o que resolve" das três também bate. O de `modernizacao-de-legado` é igual ao da **v2**
  (`684d5f23…`, lido do snapshot de uma rodada v2), como a proposta manda ("mantido do catálogo atual").
- **Trilha.** São 3 eventos, todos de `actor = 'karime'` na mesma transação (`02:41:34.214324`):
  - `modernizacao-de-legado` v3 `editada`, com os 7 campos do formato 2;
  - `agentes-de-ia` e `staff-augmentation` v1 `criada`, com os 9 campos.
- **Rodada de teste `597cea6c`.** Conta da Karime, `pt-BR`, snapshot igual à linha do catálogo v3 (menos
  `congelada_em`), sem `para_quem`, 0 item. Eventos `rodada_criada` e `rodada_abortada`, fase `abortada` com motivo.
  As 6 rodadas antigas têm `formato` ausente e seguem válidas.
- **Placares do byte que rodou** (`query_logs`, `%PLACAR%`/`%ARQUIVO md5%`, com o md5 conferido com o disco):

  | Suíte | md5 | Placar | Hora |
  |---|---|---|---|
  | `039` | `e9a65bfa…` | 24/24 | 02:39 |
  | `005` | `0df3c1ec…` | 22/22 | 02:47 |
  | `013` | `6fa547bf…` | 15/15 | 02:48 |
  | `035` | `7b9e5ba8…` | 20/20 | 02:48 |
  | `004` | `4156f1b4…` | 38/38 | 02:49 |
  | `018` | `16130f24…` | 28/28 | 02:51 |
  | `006` | `a01cdab4…` | 12/12 | 02:53 |

  A primeira tentativa da `039` (`7d068ad0…`, 02:37) falhou no caso 17 por `ob_cx_rounds_batch_label_check`. Isso
  mostra que a asserção pelo **nome** da constraint não deixa passar o CHECK vizinho. A `013`/`018`/`035` rodaram
  **depois** da conversão das ofertas (02:41) e criaram rodadas reais do formato 2 pelo `round_create`.
- **`036` reproduzida localmente: 22/24.** Caem a 11 e a 12 (a assinatura e o bloco do upsert ainda são os da v1 na
  receita), como declarado.
- **Quem lê o `offer_snapshot`** (todo `pg_proc` + views):
  - `ob_cx_status`, `ob_cx_round_status`, `ob_cx_review_row_values` e `ob_cx_build_campaign_exec` leem só
    `name`/`version`;
  - `ob_cx_score_claim` e `ob_cx_copy_claim` repassam o objeto;
  - nenhuma função lê `para_quem`, fora a obsoleta.

  Nas edges, a `ob-cx-ai` repassa a oferta aos prompts como JSON. A barreira da **nota** usa só `name` (`:289`); a da
  **copy** usa a oferta inteira (`:917`), ver M2. O prompt `ob_cx_score_v1` cita `para_quem` ("veja \"para_quem\"").
  É a dívida declarada.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/conexoes/039a_ob_offers_luby_v2_relaxa.sql` | ✅ OK | 0 |
| `v2/implementacoes/conexoes/039b_ob_offers_luby_v2_esquema.sql` | ⚠️ Problemas | 4 (M1, m2, m4, m5) |
| `v2/implementacoes/conexoes/039c_ob_offers_luby_v2_rpcs.sql` | ⚠️ Problemas | 2 (m3, m4) |
| `v2/implementacoes/conexoes/039_ob_offers_luby_v2.test.sql` | ⚠️ Problemas | 2 (M1 — fixa as formas da lista; m1) |
| `005`/`006`/`013`/`018`/`035` `.test.sql` (ajustes de assinatura) | ✅ OK | 0 |
| `v2/implementacoes/conexoes/edge-functions/ob-cx-ai/index.ts` (não mudou; efeito do formato 2) | ⚠️ Problemas | 1 (M2) |
| `plugins/.../campanha-conexoes/references/receitas-conexoes.md` (não mudou) | ⚠️ Problemas | 2 (m6, m7 — declarados) |
| `v2/implementacoes/conexoes/README.md` (CX-81–CX-86, dívidas) | ⚠️ Problemas | 2 (CX-82 promete inglês que não cobre — M1; M2 ausente) |
| `tasks/prd-site-empresa-e-ofertas/proposta-catalogo-ofertas.md` | ⚠️ Problemas | 1 (m8) |
| `tasks/prd-site-empresa-e-ofertas/techspec.md` (`actor`/`created_at`) | ✅ OK | 0 |
| `v2/implementacoes/conexoes/CLAUDE.md`, `v2/implementacoes/INDEX.md` | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. O RF-03 deixa passar sinônimos diretos das formas que ele mesmo lista** —
`039b_ob_offers_luby_v2_esquema.sql:98-115` (`ob_offers_luby_ausencia`), contrato CX-82 no `README.md`.

O RF-03 existe por causa do piloto: a contraindicação "sem sinal de legado" fazia a IA descontar a falta de evidência
de todo mundo, e a nota não passou de 40. A regra é uma lista de formas. A dívida declarada ("RF-03 por lista";
"pouca TI", "não vende…") aceita que negação de sentido escape. Mas o que escapa hoje são **variantes de superfície das
próprias formas da lista**. Rodei a função no banco (só leitura) e todas estas passaram como "algo que se vê":

| Forma da lista | Variante que **passa** |
|---|---|
| `não usa/usam` | "A empresa **não utiliza** nuvem" |
| `falta de` | "**Faltam** sinais de legado" |
| `ausência de` | "Sinal de legado **ausente**", "**Ausência:** TI própria", "**Inexistência de** TI interna" |
| `não possui/tem` | "**Não dispõe de** área de TI", "Empresa **desprovida de** TI", "**Nunca teve** TI própria", "**Ainda não migrou** para a nuvem" |
| `lack of`, `lacks` | "**Lacking** an IT team", "**Missing** IT team" |
| `does not have` | "Company with **no** IT team", "**No** legacy systems", "**Has no** IT department", "**Not using** cloud", "**Does not use** mainframe" |

O CX-82 diz que o inglês está coberto, mas a forma mais comum de ausência em inglês ("no X") passa. Como as ofertas
têm `mercados = {BR, US}`, uma oferta escrita em inglês é um caso esperado. As 3 ofertas gravadas estão limpas, então
o risco mora **no próximo cadastro**, que a 8.0 abre para o time pela skill.

**Correção sugerida**, numa `039d`, com `create or replace` da mesma assinatura, o que o `apply_migration` aceita:

```sql
-- trocar `ausencia\s+de` por `ausencias?` (pega "Ausencia: TI propria") e acrescentar ao alternation
-- (texto ja minusculo e sem acento):
--   faltam? | ausentes? | inexist\w* | desprovid[oa]s?\s+de | nunca\s+(teve|tiveram|usou|usaram)
--   | ainda\s+nao | nao\s+(utiliza|utilizam|dispoe|dispoem|investe|investem|migrou|migraram|opera|operam|roda|rodam)
--   | (with|has|have)\s+no | there\s+(is|are)\s+no | missing | lacking | not\s+using
--   | (does|do)\s+not\s+use | (doesn|don).?t\s+use
```

⚠️ **O "no" do inglês não pode entrar solto.** Em português, "no" é a contração de "em + o" ("no Brasil", "no
site"), e uma regra `\bno\s` recusaria metade das contraindicações em pt-BR. Por isso as formas acima amarram o "no"
a um verbo ("with/has/have/there is no"). "No legacy systems" (no começo da frase) ainda fica de fora, e é melhor isso
ser escrito como limite conhecido no CX-82 do que coberto por uma regra que pega "No setor público…".

O teste é acrescentar cada linha da tabela acima a `c_ausentes` da `039`, mais um caso em `c_vistas` com a contração
("A empresa atua no varejo"). Rodei a regra sugerida no banco, num `select` só de leitura:

- pega 15 de 15 variantes da tabela, contando a troca por `ausencias?`;
- deixa passar as 7 formas de `c_vistas` da `039` que não vêm da proposta, e "A empresa atua no varejo";
- deixa passar as 13 contraindicações gravadas nas 3 ofertas, que incluem as 7 da proposta.

⚠️ **Antes de trocar o corpo, confira as linhas vivas.** O CHECK `ob_offers_luby_contra_ausencia_check` **não é
revalidado** por `create or replace`, mas **é** reavaliado em todo `UPDATE` da linha, inclusive o
`ob_offers_luby_disable`. Uma regra nova que case com uma contraindicação já gravada travaria o disable e a edição
daquela oferta com um `23514` cru. Rode isto e confira que dá zero **antes** de aplicar:

```sql
select id from ob_offers_luby where setores is not null and <nova_regra>(contraindicacoes) is not null;
```

Hoje dá zero para a lista acima.

Decisão para a dona: tratar **todo** "não + verbo" como ausência, menos "não é/são". A `039` já fixa "A empresa não é
cliente" como algo que se vê.

**M2. O formato 2 afrouxa a barreira de lastro da copy, e isso não está registrado** —
`edge-functions/ob-cx-ai/index.ts:917` (`textos(ctx.oferta)` no corpus) e `:152-158` (`textos()` junta todo valor
string **e número** do objeto).

A barreira da copy aprova sigla, número ou nome próprio que aparece no corpus "pessoa + **oferta** + meses". No
formato 1, a oferta trazia `resolve`, `para_quem` e uma lista curta de sinais técnicos. No formato 2, o corpus ganha
tudo o que os sinais, cargos e contraindicações citam:

- números: 12, 5, 1995, 1.000, 500 e o porte (200, 10, 50);
- siglas: ERP, KYC, SAC, ANS, SUSEP, TISS, CBS/IBS, Drex, PMO, CFO, COO etc.;
- nomes: Open Finance, Pix Automático, UiPath, Blue Prism, React.

Provei com o **código publicado** (o `index.ts` do snapshot, carregado pelo mesmo shim da `027`). Pessoa = diretor de
tecnologia da "Acme Seguros", sem nenhuma dessas palavras no perfil. Os textos dos sinais são os **reais** da v2
(formato 1) e da v3 (formato 2):

| Mensagem | oferta formato 1 (v2) | oferta formato 2 (v3) |
|---|---|---|
| "…a Acme Seguros passou de 200 pessoas e ainda roda um ERP desde 1995…" | reprovada (`termo_sem_lastro`: ERP, 1995) | **aprovada** |
| "…vi que você assumiu a diretoria há menos de 12 meses…" | reprovada (`termo_sem_lastro`: 12) | **aprovada** |

As duas frases inventam fato. Ninguém disse que a Acme tem ERP de 1995 nem que a pessoa assumiu há menos de um ano:
o texto saiu da **régua da oferta**, não da pessoa. Sobra só o juiz como barreira, e o RF-20 desta feature é
justamente "mensagem que cita algo **real**". A barreira da **nota** não é afetada, porque usa só `name`.

A janela de exposição é estreita: a copy só roda depois da nota, e "não pontuar antes da 6.0" é a mitigação
declarada. Mas a `06_task` (6.3) fala só em pôr `site` no corpus, não em **tirar** a oferta dele. Sem registro, a 6.0
herda o furo.

**Correção sugerida:**

- Registrar agora no `README.md` (Dívidas) e na `06_task.md` 6.3: "o corpus da oferta na barreira da copy passa a ser
  só `name` + `resolve`; `sinais`, `cargos_*`, `contraindicacoes`, `porte_minimo` e `mercados` são régua, não lastro".
- Na 6.0, trocar `textos(ctx.oferta)` por `textos([ctx.oferta?.name, ctx.oferta?.resolve])`.
- Acrescentar à `027` os dois casos da tabela acima e um mutante que devolve a oferta inteira ao corpus.

### 🟢 Problemas Minor

**m1. Cinco suítes chamam o `ob_cx_round_create` (corpo novo) e não rodaram de novo** — `007`, `009`, `010`, `025`,
`030`.

Os leitores que a `01_task` nomeia estão assim:

| Leitor | Prova nesta tarefa |
|---|---|
| view `ob_cx_round_status` | caso 20 da `039` |
| `ob_cx_score_claim`, `ob_cx_review_row_values` | `018` |
| `ob_cx_status` | `035` |
| `ob_cx_copy_claim` (`025`) | **não re-rodada** |
| `ob_cx_build_campaign_exec` (`030`) | **não re-rodada** |

Pela leitura estática (todo `pg_proc`), o exec lê só `name` e o claim repassa o objeto, então o risco é baixo. Mas o
estado da 9.0 ("as 14 SQL verdes") deixou de estar provado para essas cinco. Nenhuma delas tem `DELETE` (conferido),
e todas cabem no envelope com md5.

**Correção:** rodá-las do arquivo, fora de minuto par, e registrar placar e md5 no README.

De passagem: a `039` não tem caso para o `ob_offers_luby_cargos_check` (o título do 16 também não o promete).

**m2. A trilha só existe pela RPC, não é à prova de edição e não guarda o que mudou** — `039b:174-201`.

- O `service_role` tem `UPDATE`/`DELETE`/`TRUNCATE` em `ob_offers_luby_events`, e escrita direta em `ob_offers_luby`
  (SQL Editor, MCP) não gera evento.
- O evento guarda **quais** campos mudaram, não **de quê para quê**. O texto das versões 1 e 2 de
  `modernizacao-de-legado` só existe hoje porque havia rodadas com snapshot. Uma oferta editada sem rodada perde a
  versão anterior para sempre.
- O `actor` é texto livre: `'karime'` nos eventos e `'Karime Kumagai'` no `created_by` da mesma oferta.

**Correção:**

- `revoke update, delete, truncate on public.ob_offers_luby_events from service_role` (o `revoke` passa no
  `apply_migration`);
- `antes jsonb`/`depois jsonb` com os campos mudados (ou a oferta normalizada inteira) no evento;
- uma convenção de `actor` escrita no CX-84.

**m3. "Sem mudança" depende da ordem** — `039c_ob_offers_luby_v2_rpcs.sql:129-133` e `:251-257`.

Reenviar os mesmos setores, mercados ou cargos em outra ordem sobe a versão, grava evento `editada`, e a rodada
seguinte nasce com uma "versão nova" sem nada ter mudado. O caso 10 da `039` prova a insensibilidade à ordem só no
`porte_minimo` (jsonb). A skill da 8.0 vai remontar as listas pela conversa, e a ordem que o usuário fala muda.

**Correção:** ordenar `setores` pela posição em `ob_cx_setores()` e `mercados` alfabeticamente antes de comparar e
gravar. Manter a ordem dos `sinais` e dos cargos, se ela tiver sentido para a nota (decidir e escrever). Mais um caso
na `039`.

**m4. `mercados` aceita qualquer par de letras** — `039c:156-161` e CHECK `039b:144-146`.

"UK", "XX" e "EU" passam. A sede no cadastro vem como **nome de país em inglês**: em `ob_cx_companies.hq_location`,
"Brazil" 247, "United States" 106, "United Kingdom" 6 (conferido). A 6.0 vai ter de mapear nome → código para achar
o porte do mercado da empresa. Um "UK" gravado na oferta nunca casa com o "GB" do mapa, e o porte daquele mercado
some em silêncio.

**Correção:** uma lista fechada `ob_cx_mercados()` (ISO 3166-1 alfa-2, ou ao menos os países com empresa na rede),
no mesmo molde de `ob_cx_setores()`, lida pelo upsert, pelo CHECK e pelo mapa da 6.0.

**m5. Falsos positivos do RF-03** — `039b:98-115`.

São recusadas contraindicações legítimas e visíveis:

- "Organização **sem** fins lucrativos (ONG)" e "A empresa **não tem** fins lucrativos";
- "Agência de marketing digital (**SEM**, SEO e mídia paga)" — o `lower()` apaga a sigla;
- "A empresa é cliente da **Sem** Parar";
- "A empresa vende soluções **sem** código".

Há saída (reescrever "ONG ou entidade filantrópica"), e a mensagem de recusa orienta. Mesmo assim, a ONG é um "não
compra" clássico.

**Correção:** exceções explícitas (`sem fins lucrativos`, `SEM` em caixa alta antes do `lower`), testadas em
`c_vistas`. Ou registrar a armadilha na tradução da recusa que a 8.0 escreve na skill.

**m6. "Não pontuar rodada real antes da 6.0" é só texto** — README (Dívidas), `conexoes/CLAUDE.md`.

O `ob_cx_round_create` aceita as 3 ofertas novas. Então a skill 0.7.0 (local, ainda não publicada) cria uma rodada e
chega à Etapa da nota com o prompt que manda "veja `para_quem`", campo que o snapshot não tem mais. A §1 da receita
também lista `para_quem`/`sinais`, que agora vêm vazios. Os dois pontos estão declarados. O que falta é uma trava que
falhe fechado.

**Correção (proposta, não aplicar sem o "sim"):**

- a linha "⚠️ até a 6.0" na Etapa da nota da `SKILL.md` (doc, plugin não publicado); ou
- a `ob-cx-ai score` recusando snapshot com `formato` enquanto o prompt ativo for o `ob_cx_score_v1`.

Mexer no `ob_cx_score_claim` é mexer em função viva: propor, não aplicar.

**m7. A `036` fica vermelha na árvore até a 8.0** — `036_ob_cx_skill.unit.test.mjs` (asserções 11 e 12).

É uma decisão consciente e declarada, mas a regra do processo de review é "nenhum teste falhando". Na mesma janela,
cadastrar oferta pela skill dá `42883`.

**Correção:** uma de duas.

- Trazer agora só os blocos §0/§2 (e as colunas da §1) da `receitas-conexoes.md` para o formato 2, com o mesmo texto
  do `c_rec` da `035`. O plugin 0.7.0 nem foi publicado, e a `036` volta a 24/24.
- Ou marcar as asserções 11 e 12 como pendentes explícitas, com o motivo e a tarefa, para "22/24" não virar
  normal.

**m8. A proposta não registra que foi aprovada, nem o que se decidiu** —
`proposta-catalogo-ofertas.md:1`, `:6` e `:251-261`.

O arquivo ainda se apresenta como "proposta v2, para revisar com o comercial", diz "**Nada foi gravado**", e a tabela
"Para o comercial validar" não diz o que foi decidido nos 7 pontos (governo, Canadá, gerente de TI, CEO, software de
produto, fuso). O RF-04 pede "cada campo com o trecho do site de onde saiu" e "a preencher" no que o site não diz. A
v2 preencheu o resto com pesquisa de ICP e com o retrato da rede. A aprovação da dona resolve o "não inventar", mas a
**proveniência** deveria ficar escrita.

**Correção:**

- um cabeçalho "Aprovada pela dona em 20/10; gravada na 1.0 (CX-86)";
- uma coluna "decisão" nos 7 pontos;
- uma nota de que os campos sem trecho do site vieram da pesquisa ou do retrato e foram aprovados como tal.

### Dívidas declaradas — conferidas

| Dívida | Conferência |
|---|---|
| Prompt da nota cita `para_quem` até a 6.0 | ✅ verdadeira (`ob_cx_score_v1`: "veja \"para_quem\""); a mitigação é só texto (m6) |
| Receitas da skill chamam a v1 até a 8.0 | ✅ verdadeira (`receitas-conexoes.md:15`, `:124`, `:146-149`); `036` 22/24 reproduzida |
| Apagar a v1 obsoleta pelo SQL Editor | ✅ fechada (`{postgres=X}`), `search_path` fixo, ninguém a chama |
| Falta RPC de abortar | ✅ a `597cea6c` foi abortada por `UPDATE` + motivo + evento; a guarda aceitou; 0 item |
| RF-03 por lista de formas | ⚠️ declarada, mas a lista tem buracos dentro da própria família de formas (M1) |
| 3 arquivos `039a/b/c` em vez de um `039` | desvio decidido pela sessão principal — não é achado |

## ✅ Destaques Positivos

- **Uma regra só para RF-03, porte e sinais.** O mesmo validador imutável roda no upsert **e** no CHECK da tabela. A
  RPC não diverge do banco: o `dry_run` diz exatamente o que a gravação vai aceitar.
- **`ob_cx_round_create` com a mudança mínima**, provada por `diff` contra o corpo de `schema_migrations`. Ela recusa
  o formato 1 simulando **e** gravando, e diz o que falta.
- **O CHECK do snapshot avaliado sobre a tabela inteira** (caso 21, com `pg_get_constraintdef` reexecutado), e não
  só "a constraint está validada". Mais a contagem das 6 rodadas reais do formato 1.
- **Asserções estritas.** Mensagem exata com o código CX-23, CHECK pelo **nome** com cada INSERT isolando um CHECK
  (a 1ª rodada da `039` caiu no `batch_label_check` e não passou por engano), "dry_run não escreve" escopado à fixture
  e md5 dos 8 corpos fixado na suíte.
- **Trilha com semântica certa.** `sem_mudanca` não grava, `reativada` grava mesmo sem campo, e o disable de oferta
  já desativada não grava. O `porte` em outra ordem e `10.0` = `10` contam como "sem mudança".
- **Normalização sem conserto silencioso.** Item em branco e item repetido (sem diferença de caixa) são recusados com
  o nome do campo. `onde`/`peso` aceitam caixa e acento e saem canônicos.
- **As 3 ofertas exatamente como aprovadas**, gravadas pela RPC, numa transação, com um evento cada. O formato 1 da
  modernização ficou como histórico na linha.
- **Dívidas honestas e verificáveis**, cada uma com o lugar onde conferir.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ (nomes em pt-BR por decisão do techspec; `actor`/`created_at` justificados) |
| TypeScript/Node.js | — (nada de TS mudou; M2 é efeito no código existente) |
| SQL / Postgres (`supabase-postgres-best-practices`) | ⚠️ (m3, m4) |
| Blindagem (RLS, grants, `search_path`, `EXECUTE`) | ✅ (`006` 12/12 depois da `039c`) |
| Logging / trilha | ⚠️ (m2) |
| Regras do repo (MCP só no nearsmart, `dry_run` antes, sem `DROP` de função) | ✅ |
| REST/HTTP · React | — (não se aplica) |
| Testes | ⚠️ (m1; `036` 22/24 declarada — m7) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério da `01_task.md` | Situação |
|---|---|
| Upsert recusa setor fora da lista, contraindicação como ausência e campo obrigatório vazio, cada um com o motivo | ✅ setor e obrigatório; ⚠️ ausência com furos de superfície (M1) |
| Toda gravação gera um evento; reeditar sem mudança não sobe a versão nem grava | ✅ pelas RPCs; ⚠️ reordenar sobe (m3) e escrita direta não grava (m2) |
| Rodada nova nasce com `offer_snapshot.formato = 2`; nenhuma linha antiga fica inválida | ✅ (`597cea6c`; CHECK sobre a tabela; 6 rodadas do formato 1) |
| As 3 ofertas no catálogo, com o texto aprovado pela dona | ✅ 27/27 + "o que resolve" (proveniência a registrar — m8) |
| Testes: `039`; `005`/`006`/`035` verdes; rodada de teste abortada | ✅; ⚠️ 5 suítes que usam o `round_create` sem re-rodar (m1) |

## Recomendações

1. **M2, agora (só registro):** README (Dívidas) e `06_task.md` 6.3 com "corpus da oferta na copy = `name` +
   `resolve`". Corrigir e testar na 6.0 (`027` + mutante).
2. **M1, antes da 8.0 abrir o cadastro de oferta para o time:** `039d` com as formas da tabela, conferindo antes que
   nenhuma linha viva casa com a regra nova. Acrescentar os casos à `039` e corrigir a frase sobre inglês no CX-82.
3. **m1:** re-rodar `007`/`009`/`010`/`025`/`030` do arquivo e registrar placar + md5.
4. **m3, m4, antes da 6.0:** ordem canônica de `setores`/`mercados` e a lista fechada de mercados (o mapa da sede da
   6.0 sai dela).
5. **m2:** revogar `UPDATE`/`DELETE`/`TRUNCATE` da trilha para o `service_role`, guardar antes/depois e fixar a
   convenção de `actor`.
6. **m6, m7, m8:** trava que falha fechado (ou o aviso na `SKILL.md`), a `036` verde ou com pendência explícita, e a
   proposta marcada como aprovada, com as decisões e a proveniência.
7. **m5:** exceções do RF-03 para "sem fins lucrativos" e a sigla SEM.

## Veredito

**APROVADO COM OBSERVAÇÕES.** O catálogo está no formato 2, com a regra num lugar só (RPC e CHECK). O snapshot
congela o formato novo sem invalidar nenhuma rodada antiga, e o `round_create` mudou o mínimo. As 3 ofertas são,
campo a campo, as que a dona aprovou, e tudo o que foi aplicado é byte a byte o que está no repositório. Nada de
produção mudou de comportamento.

As duas observações major não bloqueiam a 2.0, porque nenhuma delas é exercida antes da 6.0/8.0:

- **M1** tem de estar corrigido **antes** de a 8.0 abrir o cadastro de oferta pela skill;
- **M2** tem de ser **registrado agora** (README e `06_task`) e corrigido na 6.0. Sem isso, a mensagem que "cita algo
  real da empresa" passa a aprovar fato tirado da própria régua da oferta.

A `036` em 22/24 é uma dívida aceita pela sessão principal, e por isso não impede a aprovação. Ela tem de voltar a
24/24 na 8.0 (m7).

## Tratamento (21/10/2026, executor — decisões da sessão principal)

Migration **`ob_offers_luby_v2d_review`** ([`039d_ob_offers_luby_v2_review.sql`](../../039d_ob_offers_luby_v2_review.sql), aplicada às
03:22:48 UTC): md5 de `schema_migrations` = arquivo (`798809dc…`, 29.309 bytes); os 5 corpos novos conferem por md5 de `prosrc` com o
arquivo (upsert `e35c7141…`, disable `9b106113…`, `ob_offers_luby_ausencia` `eba59273…`, `ob_cx_mercados` `b0ef0c65…`,
`ob_offers_luby_mercados_ok` `896f6dcb…`). Antes de aplicar, a migration inteira rodou num bloco desfeito com uma fumaça de cada achado.
Security Advisor: nenhum achado cita `ob_offers_luby*`/`ob_cx_setores`/`ob_cx_mercados`/`ob_cx_round_create`.

| Achado | O que foi feito | Prova |
|---|---|---|
| **M1** (RF-03 deixa passar sinônimos) | `ob_offers_luby_ausencia` ampliada na `039d`: `falta(m)`, `ausência(s)`/`ausente(s)`, `inexist…`, `carente(s) de`, `desprovido(a) de`, `nunca teve/usou/utilizou/investiu/contratou`, `ainda não`, `não utiliza/dispõe/investe/migrou/opera/roda…`; em inglês `lacking`, `missing`, `absence of`, `absent`, `with/has/have/had no`, `there is/are no`, `not using`, `does/do/did not use`, `doesn't/don't/didn't use`. **Sem o "no" solto** (colide com "no varejo"): "No legacy systems" fica como limite escrito no CX-82. **Antes de trocar**, a regra nova foi rodada por `select` só de leitura contra as 13 contraindicações gravadas (nenhuma casa — o CHECK roda em todo UPDATE, inclusive no disable) e contra 73 casos (49 de ausência, 24 que se veem): 0 divergência. ⚠️ O comentário da `039d` diz que essa prova foi às "~04:50 UTC"; ela rodou por volta das **03:15 UTC** (o arquivo fica igual ao aplicado). CX-82 reescrito (a frase sobre o inglês corrigida) | `039` caso **25** (as 21 variantes do review e da mesma família pegas; os 44 casos antigos com o mesmo veredito; o upsert recusa "A empresa não utiliza nuvem") e **26** (as gravadas: 0 casam, 13 lidas) |
| **M2** (formato 2 afrouxa a barreira de lastro da copy) | **Não corrigido na edge**, por decisão: registrado em `README.md` (Dívidas e CX-85) e na [`06_task.md`](06_task.md) — requisito novo (o corpus da oferta na copy passa a ser só `name` + `resolve`), a 6.3 e os testes (os dois casos na `027` + um mutante que devolve a oferta inteira) | doc |
| **m1** (5 suítes que usam o `round_create` não rerrodadas) | `007`, `009`, `010`, `025` e `030` rodadas do arquivo (delegadas; placar e md5 conferidos por mim em `query_logs`). Também o caso de `ob_offers_luby_cargos_check` que faltava na `039` | `007` **22/22** (`a55223fc…`), `009` **29/29** (`aa3b7304…`), `010` **7/7** (`7dbdcf9f…`), `025` **35/35** (`5df4e165…`), `030` **30/30** (`426f7312…`, 2×, a 2ª às 03:41 — minuto ímpar); `039` caso **30** |
| **m2** (trilha editável, sem antes/depois) | Colunas `antes`/`depois` jsonb em `ob_offers_luby_events` (criada: `antes` nulo e `depois` = a oferta inteira; editada: só os campos mudados; desativada/reativada: `{"active": …}`), gravadas pelo upsert e pelo disable; `revoke insert, update, delete, truncate, references, trigger, maintain … from service_role` (só lê). Convenção do `actor` escrita no CX-84 e no comentário da coluna: o nome de quem pediu, como a skill passa em `p_by` — `'<Nome> (sim no chat, DD/MM/AAAA)'`. **Os 3 eventos da 1.0 ficam sem antes/depois** (gravados antes da `039d`, com `actor = 'karime'`). Escrita direta pelo papel `postgres` (SQL Editor) continua sem evento — escrito no CX-84 | `039` caso **29** (antes/depois dos 5 eventos da fixture; o `service_role` só com SELECT pela ACL) |
| **m3** (reordenar sobe versão) | Setores gravados na ordem da lista `ob_cx_setores()` e mercados em ordem alfabética, comparados assim; cargos, sinais e contraindicações mantêm a ordem dada (o texto de quem cadastrou; a ordem pode dizer prioridade). As ofertas gravadas foram normalizadas pela própria `039d` (`UPDATE` guardado) **sem versão nova e sem evento**: só `agentes-de-ia` mudou (`educacao` passou para depois de `industria`); as 3 seguem v3/v1/v1 e com 3 eventos | `039` caso **27** (reenviar em outra ordem = `sem_mudanca`, sem evento; as ofertas reais na ordem fixa) e caso **09** (setores na ordem da lista) |
| **m4** (mercados aceita qualquer par de letras) | `ob_cx_mercados()` — `{código ISO 3166-1 alfa-2: [nomes do país]}`, com os nomes de `ob_cx_companies.hq_location` (inglês) e em português: os 29 países com sede na rede hoje + CH, CO, MX, PE, PY, UY. O upsert recusa código fora dela (`mercado_invalido`, com a lista) e um CHECK novo (`ob_offers_luby_mercados_lista_check`, via `ob_offers_luby_mercados_ok`) fecha a tabela, sem remover o CHECK de formato; as chaves do porte já são mercados da oferta. Blindagem da `006` (search_path fixo, fechadas para anon/authenticated) | `039` caso **28** (todo país das sedes lidas tem código; "UK" recusado com "GB" na lista; "GB" aceito) e **30** (CHECK isolado com `XX`); `006` **12/12** |
| **m5** (falsos positivos do RF-03) | Exceções na `039d`: "sem fins lucrativos" / "não tem fins lucrativos", "sem código" (no-code), a sigla **SEM** (caixa alta num texto que tem minúscula) e a marca **"Sem Parar"**. "EMPRESA SEM TI" (tudo em caixa alta) segue recusado | `039` caso **26** (as 5 do review + "no varejo", "No setor público…", "has notified", "absenteeism" passam) e caso **25** ("EMPRESA SEM TI" pega) |
| **m6** (não pontuar antes da 6.0 é só texto) | **Não aplicada**, por decisão: a trava proposta está escrita no README (Dívidas), marcada "proposta, não aplicada" — a ação `score` da `ob-cx-ai` recusar `oferta_formato_novo_sem_prompt` (configuração) enquanto o snapshot tiver `formato` e o prompt ativo for o `ob_cx_score_v1`, ou o aviso na etapa da nota da `SKILL.md`. O plugin 0.7.0 ainda não foi publicado | doc |
| **m7** (`036` vermelha até a 8.0) | `receitas-conexoes.md` §0 (assinatura v2), §1 (o catálogo com `setores`, `porte_minimo`, `cargos_*`, `sinais_v2 as sinais`, `mercados`) e §2 (o bloco do upsert, igual ao `c_rec` da `035`, e o texto dos obrigatórios e das recusas) adiantados — só o SQL da receita; a conversa fica para a 8.0. O bloco 3 da `035` acompanhou o §1. Registrado na [`08_task.md`](08_task.md) (8.1) | `036` **24/24**, mutantes **27/27**; `035` **20/20** (`0c88454f…`) |
| **m8** (proposta não diz que foi aprovada) | Cabeçalho da [`proposta-catalogo-ofertas.md`](proposta-catalogo-ofertas.md): aprovada pela dona em 20/10 com "EUA a partir de 10", gravada na 1.0 (versões, CX-86), a proveniência (o que veio do site × da pesquisa e da rede) e que esses campos serão validados com o comercial (ajuste = versão nova); coluna "Decisão" nos 7 pontos | doc |

**Placares depois do tratamento** (`query_logs`, `%[ARQUIVO md5=%`, 21/10 03:28–03:41 UTC; md5 = `md5sum` do disco em LF):
`039` **30/30** (`6bd2df8f…`), `004` **38/38**, `005` **22/22**, `006` **12/12**, `007` **22/22**, `009` **29/29**, `010` **7/7**,
`013` **15/15**, `018` **28/28**, `025` **35/35**, `030` **30/30**, `035` **20/20**; Node `036` **24/24** (27/27 mutantes). Todas na
1ª tentativa (a `030` rodou de novo só para cair em minuto ímpar). O banco ficou sem resto de teste: 3 ofertas, 3 eventos, 7 rodadas
(nenhuma aberta), zero conta ou oferta de fixture.
