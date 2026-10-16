# Tarefa 6.0: Revisão 2 — cartão de voz e copy individual

**Status:** ✅ entregue em 15/10/2026; **review (MUDANÇAS SOLICITADAS) tratado no mesmo dia** — ver a seção "Tratamento" de [`06_task_review.md`](06_task_review.md): migrations `ob_cx_voz_copy_v2_review` (`025d`, `3d73102e…`) e `_v2b_formato_zwj` (`025e`, `1c314b13…`), edges **`ob-cx-ai` v7** (`46b16ee8…`) e **`ob-cx-sheet` v4** (`63ed4da9…`), suítes `025` **35/35**, `027` **32/32** (52/52), `028` **11/11** (14/14), `020`/`021` e `006` de novo verdes. O que segue é a entrega original. Migrations `ob_cx_voz_copy_v1a_voz` (`025a`), `_v1b_fila` (`025b`), `_v1c_revisao2` (`025c`) e `_v1d_prompts` (`026`) — md5 de `schema_migrations` = arquivo nas quatro (`a9b96d44…`, `4091c961…`, `b18d7f01…`, `c2d2d58c…`). Edges **`ob-cx-ai` v6** (md5 `c547c391…`) e **`ob-cx-sheet` v3** (`8aae6225…`), publicadas = repositório (conferido pela CLI). Suítes `025` **30/30** (`4a84d9bc…`, na 1ª rodada), `027` **31/31** (43/43 mutantes), `028` **10/10** (10/10 mutantes), `020` 36/36 (45/45) e `021` 23/23 (28/28) de novo, `006` **12/12**. Contratos **CX-56…CX-60** e a integração real no `../../README.md`. Nada vivo mudou (389 corpos, prompts/configs antigos e 50 crons com o md5 de antes).
Decisões da dona (15/10): **Sonnet 5.5** escreve cartão e copy (juiz no Haiku); **2 mensagens**; teto de **600**; ela colou 3 textos como exemplo, **aprovou o cartão** e **reescreveu os textos no Google Sheets** — que voltaram com os mesmos md5.

## Visão geral

O que faz a mensagem parecer escrita pelo dono da rede: o **cartão de voz** (RF-23), construído dos posts da própria
conta dele mais exemplos que ele cola, aprovado **uma vez** e reusado nas rodadas seguintes; e o **copy individual**
por pessoa e por toque (RF-24), que vai para a segunda planilha e volta com o texto final.

Ao fim desta tarefa existe, por pessoa, **o texto exato que vai sair** — e o RF-21 diz que nada o reescreve,
reformata, traduz ou regenera no disparo. O md5 do texto aprovado é registrado aqui para ser comparado byte a byte
na 9.0.

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — `copy-guia.md` (variáveis por canal, idioma) e o limite de caracteres
  da mensagem de LinkedIn.
- **`supabase`** — edge, Storage, `apply_migration`.
- **`outbound-campaigns:criar-campanha-outbound`** — o roteiro de fases com parada obrigatória, a espelhar.
</skills>

<requirements>
- **Cartão de voz** (`ob-cx-ai voice`): posts da **própria conta** pela Unipile, com pacing por `ob_li_reserve_read`
  (confirmado no banco: `ob_li_reserve_read(p_account_id text)`). **Sem post ⇒ cartão só com os exemplos colados** —
  não é erro, e nunca se inventa voz.
- **Aprovado uma vez e reusado** (RF-23): fica em `ob_cx_voices` por conta, com no máximo um aprovado; a rodada
  congela o que usou em `voice_snapshot` (decisão 9), para que aprovar voz nova não mude rodada aprovada nem campanha
  no ar.
- **A aprovação do cartão é gesto humano** — a skill mostra o cartão e espera "sim".
- **Copy individual por toque** (RF-24): cargo, empresa e o encaixe com a oferta do `offer_snapshot`. **Não usa os
  posts da conexão** (RF-09) — nem como contexto.
- **Regras do texto, conferidas por regra determinística antes de o usuário ver** (RF-25): trata como **conexão
  existente**, nunca como estranho; **não afirma nada que o enriquecimento não mostre**; sem folheto de serviços, sem
  emoji, sem hashtag; dentro do limite de caracteres; nenhum placeholder (`{…}`) sobrando; idioma da rodada (RF-26).
  Texto reprovado **volta à fila** — nunca conserto silencioso, nunca texto inventado.
- **O limite confere com o que a 7.0 vai gravar:** a barreira usa o mesmo número que virará `msg_char_limit`
  (`ceil(maior_texto × 1,1)`), porque o `gen-li-copy` **corta em silêncio** no limite. Limite baixo não é um aviso: é
  uma mensagem truncada no LinkedIn.
- **Revisão 2** (RF-20): a mesma planilha com a coluna de copy, uma mensagem por pessoa e por toque; o usuário pode
  reescrever qualquer texto. `ob-cx-sheet` com `fase='revisao2'`, reusando a 5.0.
- **O texto volta byte a byte.** O `import` da revisão 2 **não** normaliza, não apara espaço, não troca aspa, não
  reencoda além de decodificar o arquivo. Registrar o md5 por texto no momento da aprovação.
- **Fases:** `revisao1 → voz → copy → revisao2`, com evento por fase.
- ⚠️ **Contrato CX-27:** o md5 de cada texto aprovado ganha coluna aqui. A voz congelada na rodada tem de ser um cartão
  **`aprovado` da própria conta, igual ao `card`** — o gatilho da rodada recusa o resto (`voz_invalida`, CX-22).
</requirements>

## Subtarefas

- [x] 6.1 Migration de `ob_cx_voices` (RPC de upsert/aprovação, se não coberta pela 1.0) e dos prompts de voz e copy. — *`025a` (`ob_cx_voice_save`/`_approve`/`_freeze`, colunas do copy, a regra de formato única, o gatilho novo dos parâmetros) e `026` (3 prompts). Os números da proposta (`017`–`019`) já eram da 5.0.*
- [x] 6.2 Ação `voice` na edge `ob-cx-ai`: posts da própria conta, exemplos colados, cartão destilado e cache. — *CX-56; "cache" = o aprovado (e o rascunho sem exemplo novo) é devolvido sem ler nem pagar.*
- [x] 6.3 Ação `copy` na edge `ob-cx-ai`: um texto por pessoa e por toque, com a barreira determinística do RF-25. — *CX-58: uma chamada por pessoa escreve os N toques; barreira determinística + juiz; a fila em `025b`.*
- [x] 6.4 `export`/`import` da revisão 2 (`fase='revisao2'`) com preservação byte a byte e md5 por texto. — *CX-59: `ob_cx_copy_review_rows` + `ob_cx_apply_copy_review` (`025c`), `ob-cx-sheet` v3; `copy_md5` gravado junto do texto.*
- [x] 6.5 Suíte Node (barreira, limite, idioma, placeholder, emoji/hashtag, preservação byte a byte) + suíte de banco
  (snapshot da voz, fases, idempotência). — *`027` (31/31, 43/43 mutantes), `028` (10/10, 10/10), `025` (30/30).*
- [x] 6.6 Integração real: cartão de voz da conta da dona, aprovação dela, copy dos 5 da rodada de teste, planilha de
  volta com um texto reescrito à mão. — *rodada `685ec17e`: das 5, a nota (5.0) deixou 3; o copy escreveu 2 (1 saiu `copy_sem_lastro` pelo juiz); cartão refeito com os exemplos dela e aprovado por ela; **3 textos reescritos por ela no Google Sheets** voltaram com os mesmos md5 (ver o README).*
- [x] 6.7 Snapshots, `INDEX.md` e contratos. — *edges em `../../edge-functions/` = publicado; `INDEX.md`, `CLAUDE.md` e `README.md` (CX-56…CX-60, dívidas, suítes) da `conexoes/`.*

## Detalhes de implementação

Ver `techspec.md` § "Pontos de integração" (posts da própria conta e OpenRouter), § "Modelos de dados" (`copy jsonb`
por toque) e § "Considerações técnicas → decisão 1" (por que o corte silencioso importa). Prior art de destilação com
cache: `../../fase2/edge-functions/ob-profile-insights/index.ts`. A lição de calibração de prompts (juiz que lista o
que o dado não sustenta; ler texto a texto, porque n-grama não pega fórmula de estrutura) vale aqui.

## Critérios de sucesso

- [x] O cartão de voz é aprovado **uma vez** e a rodada seguinte **não** o reconstrói nem paga por ele de novo. — *`net` 242501: 124 ms, US$ 0, nenhuma leitura; `027` (04).*
- [x] Aprovar um cartão novo **não** altera rodada já aprovada nem campanha no ar. — *`025` (07): a rodada guarda a cópia; o gatilho da 004 recusa voz não aprovada (08).*
- [x] Nenhum texto entregue ao usuário tem emoji, hashtag, placeholder sobrando, idioma errado ou passa do limite. — *a barreira na edge (`027` 21–24) e a mesma regra reaplicada no banco (`025` 01, 11); idioma: palavras funcionais + juiz. O review achou dois buracos que o `[x]` escondia: emoji de apresentação padrão do plano básico (⏰, ◽…) e invisíveis passavam nas duas regras (m1), e "🙂" salvo pelo Excel virava "?" aprovado (m2). Os dois foram fechados em `025d`/`025e` + v7, com os 7 casos novos nas duas suítes, e a revisão 2 passou a recusar windows-1252.*
- [~] Nenhum texto afirma empresa, cargo ou fato que não esteja no enriquecimento daquela pessoa, e nenhum trata a pessoa
  como estranho. — *duas camadas (termo próprio/sigla/número sem lastro, empresa de outro perfil, frases de estranho e de história inventada + o juiz). Na integração o juiz reprovou 3 tentativas (história, sem lastro, estranho) e os 2 textos aprovados, lidos um a um, só afirmam o que o perfil mostra. Fica `[~]` porque o juiz é probabilístico (afirmação em minúscula, sem termo próprio, só ele pega) — como na 5.0.*
- [x] O texto reescrito à mão volta **idêntico byte a byte** (md5 de ida e de volta), inclusive com acento, aspa e quebra
  de linha. — *pelo Google Sheets de verdade (`net` 242717: os 4 md5 do banco = os do arquivo, com a quebra de linha), na `028` (aspas, `;`, `,`, CRLF dentro da célula, espaço no fim) e na `025` (22).*
- [x] Texto reprovado pela barreira volta à fila com motivo, e a fase **não** avança. — *`025` (11–14) e a integração (`copy_lote` com os motivos; a planilha da revisão 2 só sai quando ninguém mais falta).*

## Testes da tarefa

- [x] **Testes unitários** — Node: cartão sem post (só exemplos), cartão com post; barreira reprovando emoji,
  hashtag, placeholder, idioma trocado, limite excedido e campo inventado; preservação byte a byte de texto com
  acento, aspas, `;`, vírgula e quebra de linha. Banco: um aprovado por conta, `voice_snapshot` congelado, fases,
  idempotência do `import`.
- [x] **Testes de integração** — a rodada real da 6.6, auditada por `net._http_response` em **forma**; bloqueios da
  edge sem chamada ao provedor.
- [x] **Testes E2E** — não se aplica nesta tarefa (o byte a byte até o `li_outbox_steps` é a 9.0).

## Arquivos relevantes

- `techspec.md` § "Pontos de integração" · § "Modelos de dados" · decisão 1.
- `../../fase2/edge-functions/ob-profile-insights/index.ts` — cache de digest.
- `../../../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/copy-guia.md`.
- **Criados** (os números da proposta já eram da 5.0): `../../025a_ob_cx_voz.sql` · `../../025b_ob_cx_copy_fila.sql` ·
  `../../025c_ob_cx_revisao2.sql` · `../../025_ob_cx_voz_copy.test.sql` · `../../026_ob_cx_prompts_voz_copy.sql` ·
  `../../027_ob_cx_ai_voz_copy.unit.test.mjs` + `.mutantes.mjs` · `../../028_ob_cx_sheet_revisao2.unit.test.mjs` + `.mutantes.mjs` ·
  `../../edge-functions/ob-cx-ai/index.ts` (v6) e `../../edge-functions/ob-cx-sheet/index.ts` (v3). Ajustadas: uma asserção da
  `020` e da `021` (`voice`/`revisao2` passaram a existir) e o alvo de um mutante da `021`.
- **Do review:** `../../025d_ob_cx_voz_copy_review.sql` · `../../025e_ob_cx_copy_formato_zwj.sql`; a `025`, a `027`/`.mutantes`
  e a `028`/`.mutantes` ganharam os casos do review; edges `ob-cx-ai` **v7** e `ob-cx-sheet` **v4**.
