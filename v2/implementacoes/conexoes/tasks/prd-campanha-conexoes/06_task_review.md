# Review: Task 6.0 - Revisão 2: cartão de voz e copy individual

**Revisor**: AI Code Reviewer
**Data**: 2026-10-15 (UTC)
**Arquivo da task**: 06_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 6.0 entrega quatro peças:

- o **cartão de voz**: ação `voice` da `ob-cx-ai` v6 e `ob_cx_voice_save`/`_approve`/`_freeze` (`025a`);
- o **copy individual**: ação `copy`, mais a fila `ob_cx_copy_start`/`_claim`/`_apply` (`025b`) e os 3 prompts (`026`);
- a **revisão 2**: `ob-cx-sheet` v3 com `ob_cx_copy_review_rows`/`ob_cx_apply_copy_review` (`025c`);
- a **regra de formato única**: `ob_cx_copy_formato` no banco e `formatoCopy` na edge.

O que dá para conferir por byte está certo:

- as quatro migrations são os arquivos;
- os corpos vivos são os do disco;
- as duas edges publicadas são as do repositório;
- as suítes rodam verdes;
- a integração no banco fecha centavo a centavo e md5 a md5.

O contrato que a 7.0 e a 9.0 vão consumir está sólido:

- o `copy_md5` não descola do texto (CHECK);
- a volta da planilha não toca no byte;
- o `gen-li-copy` em modo template substitui o texto sem reler nem cortar abaixo de `ceil(maior × 1,1)`;
- a regra de formato do banco e a da edge deram **0 divergências em 250 casos aleatórios**.

Os achados estão nas bordas que a tarefa diz controlar:

1. **O juiz do copy indisponível vira laço pago sem teto** (M1). Juiz ilegível, cortado ou com 403 de moderação dá
   `juiz_indisponivel`: pago (o Sonnet do redator já foi cobrado) e **não conta tentativa**. Em experimento sobre o
   `index.ts` publicado, foram **5 invocações e 20 chamadas pagas, sem nenhuma tentativa contada**. A pessoa continua
   `aprovado`, e a resposta diz `ok: true, reinvocar: true` em todas. Com 5 pessoas sai 502 `sem_saida_util_em_lote`,
   também com `reinvocar: true`.
2. **A volta da revisão 2 é O(N²) e passa do `statement_timeout`** (M2). `ob_cx_apply_copy_review` recalcula
   `ob_cx_review_row_values` da rodada inteira **para cada linha aceita**. Medi 28 ms por chamada na rodada de 811
   itens. O `authenticator` tem `statement_timeout=8s`, então acima de **~280 linhas** o `import` (até o `dry_run`)
   é cancelado com 57014. A edge classifica isso como `db_indisponivel` (transitório, "chamar de novo") e repete para
   sempre. A rede da dona tem 811 conexões.
3. **A regra de `link` reprova `.NET`** (M3). `ASP.NET` e `VB.NET` casam `\b…\.(net)\b`. A única reprovação
   `link` da integração caiu justamente na pessoa cujo perfil tem "X.NET". 3 dos 5 perfis da base têm texto que casa
   o padrão. Numa oferta de **modernização de legado**, isso tira o público-alvo depois de 3 tentativas pagas, com o
   motivo enganoso "a IA não conseguiu escrever". E `bit.ly/…` e `lnkd.in/…` passam pelas duas camadas.

Nada disso está em risco **hoje**:

- a única rodada com texto é a de teste `685ec17e` (2 pessoas, US$ 0,10);
- a campanha só nasce na 7.0;
- o disparo só vem na 9.0.

M1 e M2 mudam o comportamento que a 8.0 vai embrulhar na skill (`reinvocar`, a volta da planilha). Por isso devem
entrar antes de a 8.0 escrever a conversa e antes da 9.0 rodar a rede inteira.

### Reconferido no banco (só leitura, 15/10 ~17:30 UTC)

- **Migrations = arquivos.** `md5(statements)` de `schema_migrations` (um statement cada):
  - `ob_cx_voz_copy_v1a_voz` (`20261015141001`) `a9b96d44…` = `025a`;
  - `_v1b_fila` `4091c961…` = `025b`;
  - `_v1c_revisao2` `b18d7f01…` = `025c`;
  - `_v1d_prompts` `c2d2d58c…` = `026`.

  Nenhuma migration depois dessas.
- **Corpos = arquivo.** O `md5(prosrc)` de `ob_cx_copy_formato` (`7fddef7f`), `ob_cx_copy_claim` (`4050de1e`),
  `ob_cx_copy_apply` (`a5569f46`) e `ob_cx_apply_copy_review` (`36bdd1b7`) é igual ao corpo extraído dos arquivos.
- **Edges.** `ob-cx-ai` **v6** e `ob-cx-sheet` **v3**, `verify_jwt=false`.
  - O conteúdo publicado da `ob-cx-ai` (`get_edge_function`, 93.572 bytes) tem md5 `c547c391…`, **byte a byte igual**
    ao arquivo.
  - O da `ob-cx-sheet` é o mesmo texto do arquivo.
- **Suítes.**
  - `node 027` **31/31**, mutantes **43/43**; `node 028` **10/10**, mutantes **10/10**; `node 020` **36/36**;
    `node 021` **23/23**. Rodadas por mim, sem rede.
  - `025` **30/30** em `query_logs` (14:42:43 UTC), com `[ARQUIVO md5=4a84d9bc…]` = disco.
- **Paridade da regra de formato.** Gerei 250 textos aleatórios sobre um alfabeto de 39 pontos de código: controles,
  bordas das faixas de emoji, astral, `{}[]#`, símbolos de fórmula, ZWJ, BOM, NBSP. Calculei `formatoCopy` (edge
  publicada) e comparei com `ob_cx_copy_formato` no banco, em uma consulta só: **0 divergências**. A distribuição:
  emoji 111, controle 88, nulo 24, placeholder 10, longa 8, símbolo 6, vazia 3. Hashtag não foi sorteada, mas a
  expressão é a mesma, caractere a caractere.
- **Integração (`685ec17e`).**
  - Fase `revisao2`, 2 toques, teto 600.
  - `md5(voice_snapshot)` = `md5(card)` = `3d439b78…`, cartão `aprovado`.
  - Os 2 `copy_pronto` têm `copy_md5 = ob_cx_copy_md5(copy)` e `copy_aprovado_em`.
  - `spent_usd` 0,1039 = Σ`ob_cx_ai_calls`: nota 0,0117 + voz 0,0245 + copy 0,0677.
  - Trilha completa por fase (eventos 374–391), sem texto.
  - As respostas `net` 242502–242505 e 242716/242717 têm só chaves e contadores; a 242501 traz o cartão, como o README
    diz.
- **Nada vivo mudou.**
  - 0 funções fora de `ob_cx_*` citam as peças novas;
  - 0 `cron.job`;
  - as 3 linhas novas de `prompt_configs` (`linkedin/ai`) não são lidas pelo `gen-li-copy`, que busca por
    `prompt_id = version` exato.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `conexoes/edge-functions/ob-cx-ai/index.ts` (v6) — `voice`, `copy`, `formatoCopy`, `barreiraCopy` | ⚠️ Problemas | M1, M3, m1, m3, m4, m5 |
| `conexoes/025a_ob_cx_voz.sql` | ⚠️ Problemas | m1 (regra de emoji), m4 (aprovar sem trava) |
| `conexoes/025b_ob_cx_copy_fila.sql` | ⚠️ Problemas | M1 (`juiz_indisponivel` fora da conta), m3, m6 |
| `conexoes/025c_ob_cx_revisao2.sql` | ⚠️ Problemas | M2 (O(N²)), m2 (cp1252) |
| `conexoes/026_ob_cx_prompts_voz_copy.sql` | ✅ OK | 0 |
| `conexoes/edge-functions/ob-cx-sheet/index.ts` (v3) | ✅ OK | 0 (M2 aparece aqui como `db_indisponivel` eterno) |
| `conexoes/025_ob_cx_voz_copy.test.sql` | ⚠️ Problemas | sem caso de volume (M2) nem de `juiz_indisponivel` repetido (M1) |
| `conexoes/027_*.mjs` · `028_*.mjs` | ⚠️ Problemas | travam `juiz_indisponivel` sem teto (027/25); sem `.NET` nem encurtador (M3) |
| `conexoes/README.md` (CX-56…CX-60, integração, dívidas) · `CLAUDE.md` · `06_task.md` | ⚠️ Problemas | `[x]` de emoji (m1), "a perda nunca é aprovada" (m2), dívida do `link` (M3), m7 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. O texto que vai sair é exatamente o que voltou da planilha, com md5. Nenhuma
chamada paga ficou sem registro. Nenhuma peça viva foi tocada.

### 🟡 Problemas Major

**M1. `juiz_indisponivel` no copy é um laço pago sem teto, e por pessoa pode ser permanente**
— `025b:187-190` e `025b:382-386` (tentativas excluem `juiz_indisponivel`), `ob-cx-ai/index.ts:1014-1024` (`erro: null`
salvo `PARA_TUDO`), `:1129-1139` (`reinvocar: passageiro`).

A cadeia, em quatro passos:

1. A pessoa custa **duas** chamadas por tentativa: o redator no Sonnet 5.5 (~US$ 0,011, medido) e o juiz no Haiku.
2. Quando o juiz não dá um veredito legível, o resultado é `sem_saida_util`/`juiz_indisponivel`, com o custo do
   redator registrado. "Não legível" cobre três casos: JSON fora do esquema, **saída cortada** (a armadilha medida do
   Haiku 5.5: o raciocínio come `max_tokens`) e **403 de moderação** do juiz, que não está em `PARA_TUDO`.
3. O banco não conta isso como tentativa. A reserva é limpa, e a mesma invocação **pega a pessoa de novo** no lote
   seguinte, porque o claim é por `id`.
4. Com 1–2 pessoas, nada para o laço dentro da invocação. Com ≥3, para no `sem_saida_util_em_lote`, mas com
   `reinvocar: true`, porque `juiz_indisponivel` está na lista de "passageiro". Não há teto de custo de IA na rodada
   (decisão da 5.0).

Experimento: harness da `027` com o banco falso contando tentativas como o real, relógio falso de 8 s por chamada e o
`index.ts` publicado (md5 `c547c391`):

| Juiz | Pessoas | 5 invocações | Tentativas contadas | Resposta |
|---|---|---|---|---|
| texto não-JSON | 2 | 10 redator + 10 juiz pagos | **0** | `200 ok`, `reinvocar: true` nas 5 |
| texto não-JSON | 5 | 25 + 25 | **0** | `502 sem_saida_util_em_lote`, `reinvocar: true` nas 5 |
| vazio, `finish_reason: length` | 2 | 10 + 10 | **0** | `200 ok`, `reinvocar: true` |
| 403 "flagged by moderation" | 2 | 10 + 10 | **0** | `200 ok`, `reinvocar: true` |

O 403 de moderação é o pior caso: ele é **da pessoa**, porque é o texto dela que o provedor marca. Então essa pessoa
nunca sai da fila, e cada reinvocação que a skill (8.0) fizer, obedecendo `reinvocar`, paga o Sonnet de novo. A 5.0
aceitou o mesmo desenho para a nota, onde só existe o Haiku e o custo é uma fração. No copy, o custo por volta é ~15×
maior. E a fila do copy tem de terminar para a planilha sair (`copy_incompleto`).

**O que fazer:**

- contar `juiz_indisponivel` num contador próprio por item (como `copy_liberacoes`), com teto (3). Na 3ª, a pessoa
  sai `sem_dado`/`ia_indisponivel` com `etapa: copy_juiz`;
- tratar o 403 de moderação do juiz como resultado da pessoa (`reprovado`/`moderacao`, contado), como já é no
  redator;
- juiz **cortado** é configuração: `PARA_TUDO` (`saida_cortada`), sem pagar o lote seguinte;
- na mesma invocação, não re-reservar quem acabou de voltar por `juiz_indisponivel`, como o `liberado` já faz;
- casos na `027`: juiz ilegível 3× sai; juiz 403 é da pessoa; juiz cortado para tudo; mais mutantes. Hoje a `027/25`
  **trava** o comportamento sem teto.

**M2. `ob_cx_apply_copy_review` é O(N²) e passa do `statement_timeout` do PostgREST com algumas centenas de linhas**
— `025c:242`: `select v.valores into v_vals from public.ob_cx_review_row_values(p_round_id) v where v.item_id = v_id;`
**dentro do laço** por linha.

`ob_cx_review_row_values` monta as linhas da **rodada inteira** (todos os itens, com perfil, empresa e marcas). Ela é
SQL `stable`, mas cada iteração do plpgsql é um statement novo, sem cache. A revisão 1 faz isso **uma vez**, em join
(`023c:110`).

Medido (só leitura) na rodada `e57624d3`, de 811 itens:

| Medida | Resultado |
|---|---|
| Uma chamada da rodada inteira | 66 ms |
| 20 chamadas filtradas por item | 563 ms (**28 ms cada**) |
| `authenticator` (`pg_roles.rolconfig`) | `statement_timeout=8s` |

Isso dá ~285 linhas aceitas como limite. A partir daí, `import` (inclusive o `dry_run`, que roda o mesmo laço) recebe
`57014`. A `ob-cx-sheet` o mapeia para `db_indisponivel`, que é **transitório**: "o banco não respondeu, chamar de novo
em alguns minutos". Esse estado não sai com o tempo. A revisão 2 da rede da dona (811 conexões, ou o que passar do
corte) pode simplesmente não aplicar. Se um dia o `statement_timeout` subir, o próximo degrau é o `auto_explain`
(10 s, `log_parameter_max_length=-1`). Ele grava o parâmetro inteiro no `postgres_logs`, e esse parâmetro é a
planilha com **nomes e mensagens** (a dívida de LGPD do README, agora com um caminho concreto).

**O que fazer:**

- calcular `ob_cx_review_row_values(p_round_id)` uma vez, numa tabela temporária ou CTE indexada por `item_id`, antes
  do laço (padrão da `023c`);
- caso de volume na `025`: rodada sintética com ≥ 1.000 itens e o tempo do `dry_run` abaixo de 2 s;
- classificar `57014` vindo de RPC de planilha como `planilha_grande_demais_para_o_banco` (configuração), não como
  transitório.

**M3. A regra de `link` reprova tecnologia do perfil (`ASP.NET`, `VB.NET`) e deixa passar encurtador**
— `ob-cx-ai/index.ts:904`: `/https?:\/\/|www\.|\b[\p{L}\p{N}-]+\.(com|com\.br|net|org|io|dev|ai|app)\b/iu`.

O experimento rodou `barreiraCopy` da edge publicada com uma pessoa cujo perfil tem `ASP.NET`/`VB.NET` nas
competências. Os textos são honestos e citam a competência:

| Texto | Barreira |
|---|---|
| "Vi que você trabalha com ASP.NET na Zzt Sistemas…" | **reprova `link`** |
| "Com a sua estrada em VB.NET na Zzt Sistemas…" | **reprova `link`** |
| "…marca aqui: bit.ly/conversa-legado" | **passa** (o juiz não confere link) |
| "…deixei um resumo aqui: lnkd.in/legado" | **passa** |

Na base real:

- **3 dos 5** perfis em `ob_cx_profiles` têm em cargo, competências ou experiência um token que casa o padrão;
- **2 dos 5** têm "X.NET";
- na integração, o histórico do item `7baa07fb` é `link > ok`, e o perfil dele é **um dos dois com "X.NET"**.

A dívida do README ("falso positivo `palavra.com/.ai/.io`… se aparecer muito no piloto, a regra se estreita") já
aconteceu, e a causa é identificável sem o texto reprovado.

Por que é major numa oferta de **modernização de legado**: quem tem `.NET`/`VB.NET` no perfil é exatamente o público.
Cada reprovação é um Sonnet pago e conta tentativa. Três reprovações por esse motivo tiram a pessoa como
`copy_sem_lastro`, que vai à planilha como "A IA não conseguiu escrever uma mensagem que passasse nas regras". O
motivo verdadeiro, uma regra que confunde tecnologia com domínio, some.

**O que fazer:**

- não contar como link o token que está no corpus da própria pessoa (é lastro, não URL), ou exigir caminho/esquema
  (`https?://`, `www.`, `domínio/…`);
- acrescentar `.ly`, `.in`, `.me`, `.co`, `.to` com `/`;
- casos na `027` (ASP.NET passa, `bit.ly/x` reprova) e um mutante;
- tirar a linha das dívidas, ou reescrevê-la com o achado.

### 🟢 Problemas Minor

**m1. "Sem emoji" tem buracos no plano básico, nas duas regras (paridade mantida, regra incompleta)**
— `025a:93-94` e `ob-cx-ai/index.ts:803`.

Conferido no banco: `ob_cx_copy_formato('Oi, tudo bem? ' || x || ' bora conversar', 600)` devolve **nulo** para
⏰ U+23F0, ⌚ U+231A, ⌛ U+231B, ◽ U+25FD, ◾ U+25FE e ⏩ U+23E9. São todos de **apresentação emoji por padrão**. Também
passam caracteres invisíveis: ZWSP U+200B, inversão bidi U+202E e BOM no meio.

- No texto da IA, só o acaso pega (no experimento, a maiúscula depois do ⏰ deu `termo_sem_lastro`).
- No texto do dono, que só passa pela regra de formato, ⏰ é aprovado.

O `[x]` "Nenhum texto entregue ao usuário tem emoji…" da `06_task.md` é forte demais.

O que fazer: acrescentar `U+231A-231B`, `U+23E9-23F3`, `U+23F8-23FA`, `U+25AA-25AB`, `U+25B6`, `U+25C0`,
`U+25FB-25FE` à classe de emoji, e `U+200B-200F`, `U+202A-202E`, `U+2060-2064`, `U+FEFF` a `caractere_invalido`. A
mudança vai nos dois lados, com os casos na `025/01` e na `027/24`.

**m2. Na volta em windows-1252, o que o dono DIGITA fora do código de página vira "?" e é aprovado**
— `025c:222-225`. A guarda só olha a perda **do texto original**: `v_orig is distinct from ob_cx_cp1252_lossy(v_orig)`.

Conferido no banco:

- `ob_cx_cp1252_lossy('Abraço ' || chr(128578))` = `'Abraço ?'`;
- `ob_cx_copy_formato('Abraço ?', 600)` = nulo.

O caso concreto: o dono abre no Excel, troca o fechamento por "Abraço 🙂" e salva como "CSV". O texto aprovado e
enviado é "Abraço ?". O emoji, que deveria ser recusado, virou um "?" que passa. O CX-59 diz "a perda nunca é
aprovada"; vale só para o texto que a IA escreveu.

O que fazer (o caminho decidido é o Google Sheets, UTF-8): na fase `revisao2`, recusar arquivo em windows-1252
(`codificacao_nao_suportada`, "salvar como CSV UTF-8"). Alternativa: marcar pendente toda mensagem **alterada** que
contenha `?` ausente do original.

**m3. O reenvio do `ob_cx_copy_apply` não é idempotente** — `ob-cx-ai/index.ts:1106-1107`. Quando o primeiro `apply`
grava mas o cliente desiste (15 s) ou a rede cai na volta, o segundo `apply` com o mesmo `claim_id` tem os itens já
liberados (`claim_perdido`). Mesmo assim, ele insere **de novo** as linhas pagas em `ob_cx_ai_calls`.

- `spent_usd` sobe em dobro, o que é para cima e portanto conservador.
- As **tentativas também dobram**, porque a contagem é por linha de `ob_cx_ai_calls`. Uma pessoa pode sair
  `copy_sem_lastro` com 2 tentativas reais.

É raro, mas a 5.0 tem o mesmo desenho. O que fazer: índice único parcial `(item_id, claim_id)` em `ob_cx_ai_calls`
(coluna `claim_id`), com `on conflict do nothing` na escrita; ou `apply` que reconheça o lote já aplicado e devolva o
resultado anterior.

**m4. Voz: exemplos ignorados em silêncio, e a aprovação sem trava**
— `ob-cx-ai/index.ts:1300` e `025a:295-317`.

- (a) `voice` com cartão **aprovado** e `exemplos` novos, sem `refazer: true`, devolve o aprovado com `reuso: true`.
  Os exemplos que o dono acabou de colar são descartados sem aviso. Fazer: recusar
  (`exemplos_sem_refazer`), ou devolver `exemplos_ignorados: n` para a skill perguntar.
- (b) `ob_cx_voice_approve` lê o status **antes** do `pg_advisory_xact_lock` e sem `for update`. Um `voice_save`
  concorrente pode arquivar o rascunho entre a leitura e o `update`, e a aprovação ressuscita um cartão `arquivado`
  enquanto o rascunho novo fica vivo. A probabilidade é baixa (um humano, uma conta). Fazer: travar primeiro, reler
  com `for update`, e `update … where status = 'rascunho'` conferindo `row_count`.

**m5. "O nome nunca vai ao modelo" vale para o campo, não para o dado** — `018:187-207` (`ob_cx_pessoa`).

- O primeiro nome não vai, e a `027` prova isso nos pedidos.
- Mas a `headline` vai. Na rede da dona, **12 de 811** headlines contêm o sobrenome da própria pessoa (consultoria
  própria, assinatura), contra 0 com o primeiro nome.
- O cartão aprovado da conta foi destilado de textos de **outra pessoa** (o CTO, dívida registrada), e a resposta
  `voice` com esses trechos fica em `net._http_response` até a expiração do pg_net.

Nada disso é vazamento novo. Mas o contrato CX-58 deveria dizer "nenhum campo de nome vai ao modelo", e a skill (8.0)
deveria pedir ao dono **mensagens dele**.

**m6. Trocar toques/teto com lote em voo vira tentativa paga** — `025b:76-83`. Em `copy`, sem texto gravado,
`ob_cx_copy_start` aceita novos parâmetros mesmo com `em_voo > 0`. O lote que volta escrito para os toques antigos é
`formato_recusado_no_banco` (`toques`), pago e **contado** para cada pessoa. O que fazer: recusar com `copy_em_voo`
enquanto houver reserva viva.

**m7. Docs e números.**

- O `CLAUDE.md` diz "`020`/`021` intactas"; o README e a `06_task.md` dizem "uma asserção de cada ajustada". A segunda
  versão é a certa.
- O README da integração dá "350/191 e 392/221" para os textos da IA. No banco, hoje: 350/197 e 438/221, depois da
  reescrita. Dizer que são os tamanhos antes da revisão 2.
- A leitura do caminho template (literal, sem releitura, `slice` por UTF-16) foi feita no snapshot local do
  `gen-li-copy`, que é **v29**; o publicado é v38. A 7.0 já manda conferir na v38.
- `lead-imports/conexoes/` tem 2 objetos da rodada **abortada** `3bf0b0ef` (5.0, 12:32 UTC) ainda não purgados. Estão
  dentro das 24 h do cron. Não é da 6.0, mas a frase "Storage 2 → 0" fala só da rodada `685ec17e`.

## ✅ Destaques Positivos

- **O RF-21 está bem amarrado.** O md5 é gravado junto do texto, com CHECK (`copy_md5 = ob_cx_copy_md5(copy)`). Há a
  invariante "nenhum `copy_pronto` sem md5" ao entrar em `revisao2`, e o parser não apara nem normaliza. A prova
  passou pelo **Google Sheets de verdade**, com quebra de linha dentro da célula, e os 4 md5 bateram.
- **A regra de formato é de fato uma só.** Mesma ordem, mesmos motivos e 0 divergências em 250 casos aleatórios. A
  decisão de recusar todo astral faz `char_length` = `String.length`. É o que torna `msg_char_limit = ceil(maior ×
  1,1)` seguro contra o corte silencioso do `gen-li-copy`.
- **O nome fora do modelo** por token `{{nome}}`, trocado depois das duas camadas. A regra de formato roda no texto
  final, com o nome, e `limparNome` não deixa emoji nem título entrar.
- **Troca de marcadores em uma passada** (`preencher`): perfil, cartão e mensagens nunca são relidos como marcador.
- **Voz reusada sem ler nem pagar**: 124 ms, US$ 0, conferido pela trilha. Repost e post de outro autor ficam fora.
  `source` guarda só contagens, e sem material a ação falha com nome, sem inventar voz.
- **O banco reaplica forma e formato** no `apply` e conta à parte (`formato_recusado_no_banco`). A edge não é a única
  barreira.
- **Custo**: toda chamada paga é registrada, inclusive a voz que falha depois de paga e o lote cujo `apply` falha
  (registro fora do lote, com o que não foi registrado nomeado). `spent_usd` fecha com `ob_cx_ai_calls`.
- **Prova**: suíte de banco no envelope com md5, mutantes nas duas edges e auditoria do `net` por forma.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (nomes em pt-BR por decisão do techspec; regra em plpgsql, edge como adaptador) | ✅ |
| SQL / Postgres (`security definer` + `search_path` + `lock_timeout`, `skip locked`, CHECKs que amarram md5 e texto) | ⚠️ (M2: laço O(N²); m4: aprovar sem trava) |
| TypeScript/Deno (erros nomeados com natureza, `supabase-js` sem `throw` tratado) | ⚠️ (M1: juiz 403/cortado com natureza errada; M2 visto como transitório) |
| RF-21 byte a byte / CX-27 `copy_md5` / contrato com a 7.0 (`msg_char_limit`) | ✅ |
| RF-25 (estranho, lastro, folheto, emoji, hashtag, limite, placeholder, idioma) | ⚠️ (M3 `link`; m1 emoji BMP; lastro em minúscula segue com o juiz, `[~]` honesto) |
| RF-23 (voz da própria conta, aprovada uma vez, congelada na rodada) | ✅ (m4) |
| Dinheiro (toda chamada paga registrada, sem laço pagando) | ❌ (M1) |
| Logging / trilha (`ob_cx_events` e `net` sem texto) | ✅ |
| LGPD | ⚠️ (m5; M2 abre o caminho do `auto_explain` se o timeout subir) |
| Nada vivo muda | ✅ |
| Testes | ⚠️ (verdes e com mutantes; a `027/25` trava o M1; sem volume, M2; sem `.NET`/encurtador, M3) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério da `06_task.md` | Situação |
|---|---|
| Cartão aprovado uma vez; a rodada seguinte não reconstrói nem paga | ✅ (m4a: exemplos novos descartados em silêncio) |
| Aprovar cartão novo não altera rodada aprovada nem campanha | ✅ |
| Nenhum texto com emoji, hashtag, placeholder, idioma errado ou acima do limite | ⚠️ emoji de apresentação padrão no plano básico passa nas duas regras (m1); pelo Excel, "🙂" vira "?" aprovado (m2) |
| Nenhum texto afirma o que o enriquecimento não mostra; nenhum trata como estranho | `[~]` honesto (juiz probabilístico) |
| Texto reescrito volta idêntico byte a byte | ✅ (Google Sheets real + `028` + `025`) |
| Texto reprovado volta à fila com motivo, e a fase não anda | ✅ à letra; ❌ quando o motivo é `juiz_indisponivel`, volta à fila **para sempre**, pagando (M1) |
| (implícito) a revisão 2 aplica na rede real | ❌ acima de ~280 linhas aceitas, `57014` eterno (M2) |

## Recomendações

1. **M1, antes da 8.0** (a skill vai obedecer `reinvocar`): teto de `juiz_indisponivel` por pessoa, 403 do juiz como
   resultado da pessoa, juiz cortado em `PARA_TUDO`, sem re-reserva na mesma invocação. Casos e mutantes na `027`.
   Avaliar o mesmo teto para a nota (`023a`).
2. **M2, antes da 9.0**: `ob_cx_review_row_values` uma vez por chamada em `ob_cx_apply_copy_review`, caso de volume
   (≥ 1.000 itens) na `025`, e `57014` de planilha como configuração.
3. **M3**: regra de link que não confunde `.NET` com domínio e pega encurtador; casos na `027`; atualizar a dívida.
4. m1 e m2 juntos (a classe de emoji e a recusa do windows-1252 na revisão 2), nos dois lados, com os 20 casos
   comuns + os novos.
5. m3 (idempotência do `apply`), m4 (voz), m6 (`copy_em_voo`).
6. m5 e m7 (texto do CX-58, números do README, `CLAUDE.md`).
7. Depois de tratar: re-rodar `025` (envelope + md5), `027`/`028` com os mutantes novos, `020`/`021` e `006`;
   republicar a `ob-cx-ai` (93,6 KB: ainda cabe no MCP, mas perto do teto) e conferir publicado = disco por md5.

## Veredito

**MUDANÇAS SOLICITADAS.** O núcleo da tarefa está certo e provado:

- o texto aprovado é o texto que fica, com md5 amarrado por CHECK;
- a volta pelo Google Sheets preserva o byte;
- a regra de formato é a mesma nos dois lados;
- o nome não vai ao modelo;
- nada vivo foi tocado.

O contrato com a 7.0 (`copy_md5`, `msg_char_limit = ceil(maior × 1,1)`, template literal no `gen-li-copy`) se sustenta.

Mas há duas falhas de operação que só aparecem fora da rodada de 5 pessoas:

- **um juiz que não responde do jeito esperado faz a fila pagar o Sonnet sem fim** e diz à skill para continuar
  (M1);
- **a volta da revisão 2 não aplica numa rede de tamanho real**, e o erro se apresenta como passageiro (M2).

Há ainda uma regra da barreira que descarta exatamente o público da oferta (M3), e a integração já mostrou o primeiro
caso.

Nada está em risco hoje: a rodada `685ec17e` tem 2 pessoas e fica em `revisao2` como entrada da 7.0, sem efeito
sobre ela. M1 e M2 devem entrar antes de a 8.0 escrever a conversa em cima de `reinvocar` e do `import`, e antes de a
9.0 rodar a rede inteira.

## Tratamento (15/10/2026, mesmo dia)

Todos os achados, M e m, foram tratados. Duas migrations delta, duas edges novas e casos novos nas suítes:
`025d_ob_cx_voz_copy_review.sql` (`ob_cx_voz_copy_v2_review`, md5 `3d73102e…`), `025e_ob_cx_copy_formato_zwj.sql`
(`_v2b_formato_zwj`, `1c314b13…`), **`ob-cx-ai` v7** (`46b16ee8…`) e **`ob-cx-sheet` v4** (`63ed4da9…`). O md5 de
`schema_migrations` bate com o arquivo nas duas migrations, e as edges publicadas batem com o repositório (baixadas
pela CLI). Os 4 textos da rodada `685ec17e` passam na regra nova com o mesmo `copy_md5`.

| Achado | O que mudou | Prova |
|---|---|---|
| **M1** juiz sem veredito = laço pago | 403 de moderação do juiz → `reprovado`/`moderacao`, contado, com o custo do redator; juiz **cortado** → `saida_cortada` em `PARA_TUDO` (configuração, `reinvocar:false`); juiz ilegível segue `juiz_indisponivel` (pago, não conta tentativa), mas com **teto de 3** no banco → `sem_dado`/`ia_indisponivel` `{etapa: copy_juiz, vezes}`, e a reserva **recua 5 min** (mantém o claim, como o `liberado`), então a mesma invocação não paga o redator da pessoa de novo; `copy_concluido` conta as duas etapas | `027`/25 (3 formas) + 2 mutantes; `025`/32 (recua: o lote seguinte pega os outros 3; 3ª volta sai) |
| **M2** `apply_copy_review` O(N²) | `ob_cx_review_row_values` uma vez por chamada (`jsonb_object_agg` por `item_id`); `57014` numa RPC de planilha → `planilha_grande_demais_para_o_banco` (configuração) na `ob-cx-sheet` v4, na ida e na volta | `025`/34: 1.000 linhas no `dry_run` abaixo de 2 s; `028`/11 + 3 mutantes |
| **M3** `link` × `.NET` e encurtador | `temLink`: `https?://` e `www.` sempre; domínio solto (inclusive `.ly .in .me .co .to .gl`) reprova, **salvo** o token sem caminho que está no texto da própria pessoa; o site da empresa não conta como lastro | `027`/22b (ASP.NET e VB.NET do perfil passam; `bit.ly/…`, `lnkd.in/…`, o site, `https://` e o token com caminho reprovam) + 4 mutantes; a dívida do README foi reescrita |
| **m1** emoji do plano básico e invisíveis | as faixas pedidas nas duas regras. A `025d` pôs U+200B–200F inteira em `caractere_invalido`, o que engolia o ZWJ: emoji composto passaria a ser explicado como "caractere inválido". A `025e` deixa o U+200D em emoji | os **27** casos comuns (`025`/01 = `027`/24) + 2 mutantes |
| **m2** windows-1252 na revisão 2 | `codificacao_nao_suportada` (dado, 422, "salvar como CSV UTF-8 ou baixar do Google Sheets"); a lógica por célula do cp1252 saiu | `025`/20 ("Abraço ?" recusado em cp1252, aceito em UTF-8); `028`/06 + mutante |
| **m3** `apply` reenviado | coluna `ob_cx_ai_calls.claim_id` + índice único parcial `(item_id, claim_id)`; o mesmo lote devolve `ja_registrados`, sem chamada nem tentativa nova (também em `dry_run`). `liberado` reenviado ainda conta de novo: está nas dívidas, sem custo | `025`/33 |
| **m4a** exemplos ignorados em silêncio | a voz reusada devolve `exemplos_ignorados` + `aviso` (como refazer) | `027`/04 + mutante |
| **m4b** aprovação sem trava | `pg_advisory_xact_lock` da conta + `select … for update` **antes** de ler o status; `update … where status='rascunho'` conferindo `row_count` | `025`/35 (ordem no corpo + arquivado não ressuscita) |
| **m5** nome × dado | o CX-58 diz "nenhum **campo** de nome vai ao modelo"; a headline com sobrenome (12/811) está nas dívidas | README |
| **m6** troca de parâmetros com lote em voo | `copy_em_voo` (transitório na edge) | `025`/31 |
| **m7** docs | o `CLAUDE.md` diz "uma asserção de cada ajustada"; o README dá 350/191 e 392/221 **antes** e 350/197 e 438/221 **depois** da revisão 2; os 2 objetos da `3bf0b0ef` estão registrados na linha do Storage. A conferência do `gen-li-copy` v38 fica com a 7.0, como já estava | README, `CLAUDE.md` |

**Suítes depois do tratamento:**

| Suíte | Placar |
|---|---|
| `025` | **35/35**, no envelope com md5 (`5df4e165…`, igual ao arquivo); o caso 34 levou 1.309 ms |
| `027` | **32/32**, 52 de 52 mutantes |
| `028` | **11/11**, 14 de 14 mutantes |
| `020` | 36/36, 45 de 45 mutantes |
| `021` | 23/23, 28 de 28 mutantes |
| `006` | **12/12** (`35bbc9cf…`) |

A 1ª rodada da `025` nova parou no fixture do caso 34: a rodada estava em `criada`, e o gatilho `copy_congelado` só
deixa fixar toques e teto em `voz`/`copy`. Os casos 01–33 já tinham passado. O fixture passou a usar as RPCs.

Nada vivo mudou: só objetos `ob_cx_*`. Das duas edges republicadas, a `ob-cx-sheet` é chamada pelo cron
`ob_cx_sheet_purge`, mas pela ação `purge`, que não mudou.
