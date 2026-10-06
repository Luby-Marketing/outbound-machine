# Bugs — Visitar, curtir e comentar como passos da cadência

> Abertos pelo QA de **2026-09-25** ([`qa_report.md`](./qa_report.md)), contra o projeto `pbvjsixlqnuzcnqahbxu`
> e os arquivos da branch `feat/passos-engajamento-plugin-0.5.0`. Os de banco foram **reproduzidos no vivo**,
> sobre as linhas reais da piloto do RF-45 (campanha `f0bc0147-442e-4b58-a307-d3ae7c09a7d6`, pausada). Os de
> plugin têm **citação literal com arquivo:linha**, conferida uma a uma.
>
> **BUG-01 a BUG-05 têm uma raiz só: o contrato #180**, que a piloto descobriu. A pré-conferência do RF-27
> caiu num post que a conta **já tinha comentado**, gravou `done` apontando para o comentário existente e
> **não publicou nada**. A feature está certa em gravar isso. O que está errado é que **cinco leitores
> diferentes tratam essa linha como se a campanha tivesse publicado**.
>
> BUG-01 e BUG-02 já estavam enfileirados como **P1 e P2** em [`tasks.md`](./tasks.md) § "Pendências abertas";
> ficam aqui com a evidência viva e a severidade. **BUG-03 a BUG-11 são novos.**

| ID | Descrição | Severidade | Origem | Status (2026-09-25) |
|---|---|---|---|---|
| BUG-01 | A taxa de resposta conta leads que **não receberam comentário desta campanha** | **Alta** | banco (P1) | ✅ corrigido |
| BUG-02 | A lista de remoção do RF-41 **não diz qual comentário a campanha escreveu**, e o item herdado sai com o idioma trocado | **Alta** | banco + skill (P2+) | ✅ corrigido (edge **v8** publicada 25/09) |
| BUG-03 | Acompanhamento (RF-39) e aviso no Discord (RF-40) **ativos sobre um comentário que a campanha não publicou** | **Média** | banco | ✅ corrigido |
| BUG-06 | O bloco de pulados e descartes **não tem onde mostrar o motivo do passo pulado**, e 2 dos 4 motivos não têm tradução | **Média** | skill | ✅ corrigido |
| BUG-07 | `adicionar-leads-campanha` **não sabe que a campanha comenta**: a segunda porta de entrada não avisa nada | **Média** | skill | ✅ corrigido |
| BUG-04 | A documentação promete um `payload.posted` que a linha **não tem** | Baixa | docs | ✅ corrigido (eram **4** docs, não 3) |
| BUG-05 | `ob_activities` registra **3 `li_post_commented`** para 2 comentários publicados | Baixa | banco | ✅ fechado **sem código** — o dado já estava lá |
| BUG-08 | Booleano cru (`false`) em célula de tabela, contra a regra de acessibilidade escrita duas linhas acima | Baixa | skill | ✅ corrigido |
| BUG-09 | `✅` como **único** portador de significado na coluna "Lê respostas?" | Baixa | skill (herdado) | ✅ corrigido |
| BUG-10 | "Esta é a **única** janela em que o banco aceita" — resíduo da frase que já foi corrigida no reference | Baixa | skill | ✅ corrigido (**a suíte cobrava o erro**) |
| BUG-11 | A pergunta da Fase 3b **nunca oferece** a campanha só de engajamento que o RF-18 permite | Baixa | skill | ✅ corrigido |
| BUG-12 | `achado_por` virou carga estrutural mas **não sobrevive à truncagem de 2 KB** do payload | Baixa | banco | 🟡 aberto, **com guarda** — achado durante a correção |

⚠️ **BUG-01, BUG-02 e BUG-03 ganharam um conserto do conserto em 2026-10-01** (C1 do review,
[`codereview.md`](./codereview.md)): as três correções discriminavam a linha herdada pela **presença** de
`payload.achado_por`, e a edge grava essa chave em **dois casos opostos** — `pre_conferencia` (a conta já
tinha o comentário; a campanha não publicou) e **`reconcile`** (o POST **saiu**, deu timeout/5xx, e o que o
reconcile acha é o NOSSO comentário). Pela presença, a linha do `reconcile` saía da taxa dos dois lados, era
rotulada `ja_estava_no_ar` e **nascia sem a agenda de 14 dias**, isto é, RF-39 e RF-40 deixavam de valer em
silêncio no comentário de envio incerto. Agora o teste é pelo **valor**, nos três leitores: migrations
`ob_li_status_herdado_so_pre_conferencia` (espelho `../../038_…sql`) e
`ob_li_record_engagement_herdado_so_pre_conferencia` (escritor **v6**, espelho `../../039_…sql`), contrato
**#187**. Nenhuma linha viva mudou de classificação. Testes: asserção **97** da Node passou a fixar o valor e
captura o cenário `comment_reconcile_achou_o_nosso`, que a `031` reexecuta na asserção **39**.

---

## Fechamento (2026-09-25) — o que rodou, e de onde saiu o placar

Todas as suítes rodaram **do arquivo salvo**, num envelope que recusa executar se o md5 do texto transmitido
não bater com o do disco (#90/#110). Os placares abaixo estão nos logs do Postgres e o `md5sum` do disco
fecha com eles — não são transcrição.

| Suíte | Placar | md5 do arquivo | Observação |
|---|---|---|---|
| `031` (banco) | **38/38** | `d2401a86…` | era 37; ganhou a asserção **38** |
| `024` (banco) | **53/53** | `282d8290…` | pin do escritor repontado para a v5 |
| `029` (banco) | **47/47** | `65126f4b…` | pin do escritor repontado para a v5 |
| `034` (Node) | **61/61** | — | era 56; **5 regressões novas** (57–61) |
| `ob-li-engage` (Node) | **183/183** | — | era 182; asserção **82b**, que não existia |
| `035` (E2E) | **50/50** | `6a005768…` | rodada 25/09 às 19:10 SP; a asserção **48** foi reescrita |

**A `035` rodou**, autorizada pela Karime, às **19:10 de São Paulo** — as duas janelas de envio fechadas
(`br` 19:10, `us` 18:10) e **zero matrículas despacháveis**, então os ~25 `ob_tick` reais dela não disputaram
linha com ninguém. Uma passada só, sem lock, sem timeout, rollback completo, zero resíduo `_t35`.

⚠️ **Na primeira rodada deu 49/50, e a falha não era regressão: era a asserção 48 medindo a premissa errada.**
Ela exigia *"nenhuma campanha real tem a chave nem passo novo"* — e a campanha com a chave e os três passos
**é a piloto**, criada em 24/09. O critério do PRD nunca foi "zero em qualquer lugar": o RF-19 diz **"0 passos
novos em campanha criada ANTES desta feature"**, e `ob_campaigns` tem `created_at`. Pelo corte literal
(`< 2026-09-13`) o requisito está cumprido — 0 campanhas com chave, 0 com passo novo, 0 linhas no registro.
É o mesmo achado **M-15** do review da 10.0, que já tinha corrigido o §5.6 do `GO-LIVE` e não chegou à suíte.

A 48 foi reescrita para o critério literal e ficou **mais forte**, não só verde: confere quatro coisas em vez
de duas, acrescentando (a) **nenhuma linha no registro** em campanha anterior à feature — que pega uma campanha
antiga que alguém tivesse ligado e desligado, já que desligar a chave **pula** os passos mas não apaga o que
ficou — e (b) `linkedin_reply_comment` = **0 em qualquer campanha**, porque esse tipo não está implementado e
ali o "zero em qualquer lugar" continua certo.

**Produção depois de tudo:** ledger com 20 linhas, 35 campanhas, **zero** resíduo sintético, zero alerta da
feature aberto. `ob_tick` (`c2445bab…`) e `ob_engine_alerts` (`684c0890…`) com o **mesmo md5 de antes** — não
foram tocados. Duas migrations no dia, as duas desta correção.

### Duas coisas que a correção ensinou, e que valem mais que os consertos

1. **Dois testes cobravam o defeito.** A asserção 14 da `034` (Node) exigia literalmente a frase *"única
   janela"* — a afirmação falsa do BUG-10 — e teria **reprovado a correção**. E a `031` só tinha um comentário
   "em acompanhamento": a linha da **pré-conferência**, num lugar cujo próprio comentário dizia "comentário
   publicado". A fixture estava mal rotulada desde a 7.0; o BUG-03 só a expôs. Quando um teste falha depois de
   uma correção, a primeira pergunta é se ele estava certo.
2. **O caminho mais consequente do #180 não tinha teste nenhum.** O ramo que **reescreve o `comment_text`**
   (texto divergente) nunca foi exercitado — nem na suíte Node, nem no banco. É por isso que o descasamento de
   idioma atravessou a 4.0, a 7.0, a 10.0 e o review, e só apareceu quando a piloto caiu nele. A asserção
   **82b** fecha esse buraco.

---

## BUG-01 — A taxa de resposta, que é a métrica principal do PRD, conta linhas que não publicaram

**Severidade:** Alta · **Onde:** `031_ob_li_engagement_status.sql`, bloco `metricas` · **= P1**

```sql
select public.ob_li_engagement_status('f0bc0147-442e-4b58-a307-d3ae7c09a7d6')
       #> '{metricas,taxa_de_resposta}';
-- {"pct": 0.0, "leads_comentados": 3, "leads_com_resposta": 0}      (2026-09-25 12:03 UTC)
```

**O certo é `leads_comentados = 2`.** Só Wagner Lopes e Maise Mandel receberam um comentário **escrito e
publicado por esta campanha**. A terceira linha é o comentário que a conta da Karime já tinha no post da
Febraban, achado pela pré-conferência:

```sql
select (select first_name from ob_leads l where l.id = e.lead_id) as lead,
       e.payload->>'achado_por' as origem
  from ob_li_engagements e
 where e.campaign_id = 'f0bc0147-442e-4b58-a307-d3ae7c09a7d6'
   and e.action = 'comment' and e.status = 'done';
-- Wagner  | null
-- Maise   | null
-- Rodrigo | pre_conferencia      <<< não publicou nada
```

**Por que Alta.** `taxa_de_resposta` é a **métrica principal** do PRD ("≥ 8% dos leads comentados respondem").
O denominador inflado **subestima a taxa em 33%** já nesta piloto (2 → 3), e é exatamente essa medição que a
10.7 está esperando os 14 dias para fazer.

**Correção:** `and g.payload->>'achado_por' is null` no `where` do bloco `metricas`, mais a asserção na suíte
`031`. A consulta correta, para usar enquanto a função não muda, está em
`../../GO-LIVE-comentarios-linkedin.md` §5.9.

- **Status:** ✅ Corrigido em 2026-09-25.
- **Correção aplicada:** migration `ob_li_status_origem_pre_conferencia` (patch âncora-aborta derivado do corpo vivo, #84/#111; espelho `../../036_ob_li_status_origem_pre_conferencia.sql`). A CTE `c` passou a carregar `herdado` e `resp` exclui essa linha **dos dois lados**. ⚠️ **Em 01/10 o predicado virou `payload->>'achado_por' = 'pre_conferencia'`** (C1 do review, espelho `../../038_…sql`): pela presença, o `reconcile` — que é publicação desta campanha — também saía da conta — denominador e numerador, porque uma resposta àquele comentário também não é resposta a um comentário desta campanha. `aproveitamento_da_triagem` **não** mudou, de propósito: ele mede o funil da IA, e a IA de fato analisou, aprovou e escreveu.
- **Verificado no vivo:** `leads_comentados` foi de **3 para 2** na piloto; as 16 chaves do retorno seguem intactas.
- **Testes de regressão:** suíte `031` repontada para o md5 novo (`f56a720b…`); `034` (Node) passou a ler o `036` como fonte de verdade, e não o corpo morto do `031`.

---

## BUG-02 — A lista de remoção mistura origens sem dizer qual é qual, e o item herdado sai com o idioma trocado

**Severidade:** Alta · **Onde:** `031_…status.sql` bloco `comentarios_publicados` + `edge-functions/ob-li-engage/index.ts:1331-1336` + `status-campanha-outbound/SKILL.md:100-102` · **= P2, com dois achados novos**

A lista traz **três itens com exatamente as mesmas chaves**. Nada distingue o que a campanha publicou do que
já estava no ar. Para remoção manual os três contam — mas quem for remover **não sabe o que a máquina fez**, e
é essa a diferença que decide se remove.

**Achado novo 1 — o item é internamente contraditório.**

```json
{ "lead_nome": "Rodrigo Gardin",
  "idioma": "en-US",
  "texto": "Gostei do ponto de que o trabalho humano sai da parte braçal e vai para decisão de
            arquitetura e validação. Em legado financeiro, é essa validação que dá segurança
            para modernizar sem parar o negócio." }
```

Texto em **pt-BR**, campo dizendo **en-US**. A causa está na edge (`index.ts:1331-1336`): quando o texto
encontrado diverge, ela troca `comment_text` pelo que está no ar — **e não troca `comment_language`**, que
segue sendo o idioma do passo, isto é, o idioma do texto que *deixou de sair*. A linha passa a descrever duas
coisas ao mesmo tempo.

**Achado novo 2 — isso chega à tela do usuário com o rótulo errado.** A skill renderiza a lista sob a coluna
**"Comentário publicado"** (`status-campanha-outbound/SKILL.md:100-102`), com as colunas
`Pessoa | Empresa | Post | Comentário publicado | Quem comentou | Quando | Respondeu?` — **sem coluna de
origem**. O operador lê um texto em português, numa campanha que ele configurou em inglês, apresentado como
algo que a campanha publicou.

**Por que Alta.** Duas consequências concretas:

1. **Uma auditoria de idioma do RF-36 sobre as linhas `done` dá a resposta errada** — e "100% dos publicados
   aderentes ao RF-36" é meta do PRD. Conferindo `comment_language` contra o idioma do passo, a linha
   **passa**; lendo o texto, ela é de outra língua.
2. **O texto que a máquina escreveu para o Rodrigo foi sobrescrito e não existe mais em lugar nenhum** — nem
   em `payload`, nem em `ob_activities`. Ele ainda conta em
   `metricas.aproveitamento_da_triagem.com_texto_aprovado` (que lê 3), mas não pode mais ser lido. A meta de
   "100% de rastreabilidade: todo comentário com … texto" não se sustenta para essa linha.

**Correção:** campo de origem por item (`origem: 'campanha' | 'ja_estava_no_ar'`), coluna correspondente na
skill, asserção na `031`, e uma decisão sobre `comment_language` na troca — ou ele passa a descrever o texto
que está no ar, ou o par (texto, idioma) ganha um segundo campo para o que a campanha tinha escrito.

- **Status:** ✅ Corrigido por inteiro em 2026-09-25 (a metade da edge saiu na **v8**, publicada pela Karime pela CLI — #162).
- **Correção aplicada (banco + skill):** cada item de `comentarios_publicados` traz **`origem`**; a skill de status ganhou a coluna **Origem** e a tradução obrigatória dos dois valores, com a frase de que no item herdado a campanha **não publicou nada** e o texto pode estar em outro idioma.
- **Correção publicada (edge v8, 2026-09-25):** decisão da Karime — guardar o texto que sairia. O `index.ts` grava `payload.texto_que_sairia` quando o texto diverge, então o que o validador e o juiz aprovaram deixa de se perder. ⚠️ Limitado a **400** caracteres, não 1250, por causa do BUG-12. **Publicado = repositório, byte a byte**: `da22f879b44ec8189cf971d555a3fc69`, 138.010 bytes, `cmp` e `diff` sem diferença, a correção na linha 1355.
- ⚠️ **O que a v8 NÃO faz, de propósito:** `comment_language` continua descrevendo o idioma do **passo**. Numa linha herdada ele pode divergir do `comment_text` (que é o que está no ar) — agora com o texto original guardado ao lado, que é o que faltava para a rastreabilidade.
- **Testes de regressão:** `034` (Node) asserção **57**; `034` (banco) passou a exigir `comentarios_publicados[].origem` entre as chaves que a skill consome; `ob-li-engage` (Node) asserção **82b** — que **não existia**: o caminho de texto divergente não tinha teste nenhum, e é justamente o que reescreve o `comment_text`.

---

## BUG-03 — O acompanhamento e o aviso no Discord rodam sobre um comentário que a campanha não publicou

**Severidade:** Média · **Onde:** `029_ob_li_comment_watch.sql` (agenda na transição `done`) + edge, ação `watch` · **NOVO**

A transição `done` agenda o acompanhamento **sem olhar `achado_por`**, então a linha herdada entrou na agenda
de 14 dias como qualquer outra — e **já foi lida duas vezes**:

```sql
select (select first_name from ob_leads l where l.id = e.lead_id) as lead,
       e.payload->>'achado_por'      as origem,
       e.payload->>'watch_despachos' as leituras,
       e.watch_until
  from ob_li_engagements e where e.action = 'comment' and e.status = 'done';
-- Rodrigo | pre_conferencia | 2 | 2026-10-09 00:16 UTC
```

e o status confirma: `respostas.em_acompanhamento = 3`.

**Por que é real.** Se alguém responder àquele comentário — que é da Karime, feito à mão, meses antes, num
post da Febraban que nada tem a ver com esta campanha —, o motor vai gravar `li_comment_reply_received`,
contar a resposta na campanha, e postar no Discord com o template `discord_template_comment`, que diz
literalmente **"Campanha: {campaign}"** e **"📤 Comentário que publicamos:"**. As duas afirmações seriam
falsas.

E há o lado de LGPD que a **decisão 12** já reconheceu ao mandar o opt-out encerrar o acompanhamento: *ler a
thread não é contato, mas é tratamento de dado pessoal*. Aqui é tratamento de dado pessoal de terceiros por
causa de uma ação da campanha **que não aconteceu**.

Não é Alta porque o comentário é, de fato, da conta, e ninguém foi notificado ainda (0 respostas em ~13 h).

**Correção:** decidir explicitamente — não agendar quando `achado_por` está preenchido, ou agendar e **marcar
o aviso** como "comentário que já estava no ar". A decisão precisa sair antes de 08–09/10, quando a janela
dos 14 dias fecha.

- **Status:** ✅ Corrigido em 2026-09-25. Decisão da Karime: **não acompanhar o herdado**.
- **Correção aplicada:** migration `ob_li_record_engagement_nao_acompanha_herdado` (`ob_li_record_engagement` **v4 → v5**, espelho `../../037_ob_li_record_engagement_herdado.sql`), patch âncora-aborta com duas âncoras. (1) `herdado` entrou em `c_end_motives`, o que libera o `watch_expired` a encerrar uma linha já agendada — ⚠️ **a frase original dizia que isso "impede o re-despacho, porque a guarda do `watch_dispatched` já consulta essa lista", e é falso** (M2 do review de 01/10): aquela guarda olha `lead_replied_at`, `comment_gone_at` e `next_watch_at is null`; quem lê `c_end_motives` é o `watch_read`. Quem impede o re-despacho é **`next_watch_at = null`**; (2) a transição `done` de comentário só agenda quando a linha **não** é a da pré-conferência (até 01/10: quando não **tinha** `achado_por`; ver o C1 acima).
- **A linha da piloto foi encerrada pelo ESCRITOR ÚNICO** (#16), com `watch_expired {"motivo":"herdado"}` — nunca por `UPDATE` direto. Simulado antes em transação desfeita: não grava evento, não rebaixa o status.
- **Verificado no vivo:** `respostas.em_acompanhamento` caiu de **3 para 2**; a linha do Rodrigo está com `next_watch_at = null` e `watch_encerrado = herdado`; as duas linhas reais mantiveram a agenda.
- **Custo aceito e escrito:** se o lead responder ao comentário herdado, ninguém fica sabendo.

---

## BUG-06 — O bloco de pulados e descartes não tem onde mostrar o motivo do passo pulado

**Severidade:** Média · **Onde:** `status-campanha-outbound/SKILL.md:123-139` · **NOVO**

O bloco se anuncia como vindo "de `pulados_por_motivo` **e** `descartes_por_familia`" (`:123-124`), mas a
tabela (`:126-132`) tem **uma única coluna "Família", com 5 linhas fixas** — que são os cinco valores de
`family`, isto é, só os **descartes**. `pulados_por_motivo` devolve `[{acao, motivo, total}]` e **não tem
coluna nenhuma**.

Na piloto isso é visível: `descartes_por_familia` soma 8 e cai na tabela; `pulados_por_motivo` tem 2 itens
(`li_engage:sem_post_elegivel` para comentário e para curtida) e **não cai em lugar nenhum**. A contagem dos
pulados existe no bloco `ENGAJAMENTO-VOLUME` (coluna "Pulados", `:90-94`), então o número aparece — **o
motivo é que não aparece**, e o RF-43 pede "passos pulados e descartes **por motivo**".

Agravante: dos quatro motivos que a função devolve, só **um** tem tradução escrita
(`como-falar-com-usuario.md:34`, `li_engage:sem_post_elegivel`). `li_engage:sem_idioma` só aparece em
referências voltadas ao motor, e **`li_engage:perfil_nao_encontrado` não aparece em lugar nenhum do plugin**
(conferido por grep). Sem tradução e sem coluna, a saída convida o modelo a imprimir a chave técnica ou a
inventar a tradução — as duas furam a regra de "zero jargão".

**Correção:** uma coluna (ou um segundo bloco) para `pulados_por_motivo`, e as duas traduções faltantes na
tabela de `como-falar-com-usuario.md`.

- **Status:** ✅ Corrigido em 2026-09-25.
- **Correção aplicada:** o bloco `PULADOS-E-DESCARTES` virou **duas tabelas**, com a distinção escrita — descartes é *"olhei este post e não serve"*, passos pulados é *"não cheguei a ter post nenhum para olhar"*, e a instrução de **não somar as duas**. A tabela nova de pulados sai de `pulados_por_motivo` (`{acao, motivo, total}`), com a tradução obrigatória dos **quatro** motivos; `li_engage:sem_idioma` ganhou aviso próprio, porque é configuração, não acaso. As duas traduções que não existiam em lugar nenhum do plugin (`perfil_nao_encontrado` e `sem_idioma`) entraram na **base** (`como-falar-com-usuario.md`), que é onde conhecimento comum mora.
- **Testes de regressão:** `034` (Node) asserção **58** — exige o placeholder do motivo na seção e os quatro motivos tratados, mais as duas traduções na base.

---

## BUG-07 — A segunda porta de entrada de leads não sabe que a campanha comenta

**Severidade:** Média · **Onde:** `adicionar-leads-campanha/SKILL.md` · **NOVO**

```
grep -i "coment|engajamento|aquecimento|visitar o perfil" adicionar-leads-campanha/SKILL.md
→ 0 ocorrências
```

`plugins/CLAUDE.md` registra que existem **duas portas de entrada de leads** (`criar-campanha-outbound` Fase
5a e `adicionar-leads-campanha` passo 4a). A primeira ganhou, na 0.5.0, os três parágrafos do RF-42 — a
permanência do comentário, a visibilidade da visita, os exemplos reais. A segunda **não ganhou nada**.

Subir uma lista nova numa campanha de engajamento que já está no ar matricula pessoas numa cadência que vai
publicar comentário **público e permanente** assinado por uma pessoa real, sem nenhum dos avisos. **Não é
violação literal do RF-42**, que fala em "antes de ativar" — mas o consentimento foi dado uma vez, sobre uma
população, e a população muda por essa porta sem que ninguém seja avisado.

**Correção:** no passo que precede o `confirm`, se a campanha tem `li_engagement_steps` ligada, mostrar o
resumo curto (quais toques novos, teto do perfil, permanência do comentário) e pedir o "sim".

- **Status:** ✅ Corrigido em 2026-09-25.
- **Correção aplicada:** `adicionar-leads-campanha` ganhou o **passo 3b**, antes do CSV e bem antes do `confirm`: se a campanha tem toques de aquecimento, a skill mostra quais são, que a visita **aparece** para a pessoa, que o comentário é **permanente** e que só o dono da conta apaga, com os tetos **lidos do perfil** (`{visita.teto}` etc., nunca de cor) — e pede um "sim" **próprio**. O bloco "são DUAS confirmações" virou três, com a coluna de quando cada uma existe.
- **Por que um "sim" a mais, e não um aviso:** o consentimento da campanha foi dado **uma vez, sobre uma população**. Esta porta troca a população.
- **Testes de regressão:** `034` (Node) asserção **61** — exige as três frases, que o aviso venha **antes** do `confirm` e que os tetos saiam do perfil, não de cor.

---

## BUG-04 — A documentação promete um `payload.posted` que a linha não tem

**Severidade:** Baixa · **Onde:** `GO-LIVE-comentarios-linkedin.md:419`, `10_task.md:241`, `../../CLAUDE.md` · **NOVO**

Os três dizem que a linha da pré-conferência é gravada "com `payload.achado_por` e **`posted: false`**".
**`posted` não existe no ledger.** Na edge ele só aparece no **corpo da resposta HTTP** (`index.ts:1341` e
`:1359`); o patch gravado é `{ achado_por, texto_divergente }` (`index.ts:1334`). O banco confirma:

```
Rodrigo (herdada):  {"achado_por":"pre_conferencia","texto_divergente":true, …watch…}
Wagner e Maise:     {"http":201, …watch…}
```

**Por que importa, mesmo sendo Baixa.** Quem escrever a auditoria a partir da frase do documento —
`where (payload->>'posted')::boolean is false` — recebe **zero linhas** e conclui que não houve linha
herdada nenhuma. É o contrário do que a frase existe para evitar. (As consultas corrigidas do próprio §5.9
estão certas: usam `achado_por`.)

**Correção:** trocar "`posted: false`" por "sem `payload.http`", ou apagar a menção, nos três documentos.

- **Status:** ✅ Corrigido em 2026-09-25.
- **Eram QUATRO, não três:** `GO-LIVE-comentarios-linkedin.md`, `10_task.md`, `../../CLAUDE.md` **e `../../README.md`** — este último é o registro dos contratos, o pior lugar para a afirmação estar errada. O `1_task.md:175` estava **certo** e não foi tocado: ele descreve o corpo da resposta HTTP, que de fato traz `posted:false`.
- **Correção aplicada:** os quatro passaram a dizer que o discriminador é `payload.achado_por` **e só ele**, com o porquê de a confusão custar caro (a auditoria devolve zero linhas e conclui o contrário).

---

## BUG-05 — O log append-only conta 3 comentários para 2 publicados

**Severidade:** Baixa · **Onde:** escritor do ledger, evento `li_post_commented` · **NOVO**

```sql
select count(*) from ob_activities
 where event_type = 'li_post_commented' and created_at > '2026-09-24';   -- 3
```

Mesma raiz do BUG-01, num leitor diferente. Importa por dois motivos que o ledger não cobre: `ob_activities`
é **append-only** e é a fonte que os alertas do motor leem (a 8.0 foi construída sobre isso), e é onde a meta
de rastreabilidade é conferida. Um evento chamado "comentou", para uma ação que não comentou, envelhece mal.

**Correção:** decidir junto com BUG-01 — ou o evento não é gravado para a linha herdada, ou carrega a origem
no payload.

- **Status:** ✅ Fechado em 2026-09-25 — **sem mudança de código**, e o motivo importa.
- **O que a investigação mostrou:** a decisão foi "gravar com a origem no payload" — e o evento **já fazia isso**. O payload do evento é `v_payload || …`, isto é, ele **herda o payload da linha**; conferido no vivo, o `li_post_commented` do Rodrigo carrega `achado_por: "pre_conferencia"` e os dois publicados não. O defeito real não era o dado ausente: era **ninguém ter documentado que ele está lá** e **nada fixar isso**.
- **Correção aplicada:** documentado em `../../README.md` (contrato #184) e no `contrato-motor.md` do plugin.
- ⚠️ **Registro honesto:** eu tinha planejado uma migration para isto, e ela seria desnecessária. Conferir o dado vivo antes de escrever o patch é o que a evitou.

---

## BUG-08 — Booleano cru em célula de tabela, contra a regra escrita duas linhas acima

**Severidade:** Baixa · **Onde:** `status-campanha-outbound/SKILL.md:162` · **NOVO**

```
| {conta_nome} | … | {janela_aberta_agora} | {ativa} |
```

sob os cabeçalhos "Janela" e "Situação". Renderizado, dá uma célula escrita **`false`** — num relatório cujo
próprio `:84-86` exige que "os números e os estados são **rotulados por escrito**". As linhas `:164-166`
ensinam a interpretar em prosa ("fora do horário comercial dele ({fuso}), volta a rodar amanhã", "perfil
desconectado"), mas **o template, que é o que é copiado, não manda substituir**. É o caso literal de "estado
não rotulado" do critério de acessibilidade do PRD.

**Correção:** trocar os dois placeholders por texto ("Aberta agora" / "Fora do horário (America/Sao_Paulo)";
"Conectado" / "Desconectado").

- **Status:** ✅ Corrigido em 2026-09-25.
- **Correção aplicada:** a linha-modelo da tabela passou a trazer **"Aberta agora"** e **"Conectado"**, com a regra explícita de que as duas colunas são texto e nunca `true`/`false`, e as variantes ("Fora do horário ({fuso})", "Desconectado") logo abaixo.
- **Testes de regressão:** `034` (Node) asserção **59** — reprova se `{janela_aberta_agora}` ou `{ativa}` voltarem a aparecer numa linha de tabela.

---

## BUG-09 — `✅` como único portador de significado

**Severidade:** Baixa · **Onde:** `criar-campanha-outbound/SKILL.md:86-87` · **NOVO, herdado da Fase 2**

```
| Wagner Lopes | **@lubysoftware.com** | 5 | 125/dia | ✅ |
```

Coluna "Lê respostas?". O glifo é o conteúdo inteiro da célula, sem palavra ao lado. A regra que exige a
palavra existe só na skill de status (`:85`); a de criação não tem equivalente. É decisão de negócio — a
própria skill explica (`:98-104`) que sem isso "quem responder **continua recebendo os próximos toques**" —
decidida por um símbolo.

**Ressalva honesta:** é superfície herdada da Fase 2, não nasceu na 0.5.0.

**Correção:** "Sim ✅" / "Não" na célula, e a regra de apresentação replicada (ou movida para a base).

- **Status:** ✅ Corrigido em 2026-09-25.
- **Correção aplicada:** as células viraram **"Sim ✅"**, e a regra ("é palavra, não só símbolo") foi escrita na skill de criar, que não tinha equivalente à da skill de status.
- **Testes de regressão:** `034` (Node) asserção **60** — varre as linhas de tabela e reprova qualquer célula terminando em ✅ sozinho.

---

## BUG-10 — "Esta é a única janela em que o banco aceita"

**Severidade:** Baixa · **Onde:** `criar-campanha-outbound/SKILL.md:170` · **NOVO (resíduo)**

O banco aceita ligar a chave em **qualquer** momento com a campanha `paused` e zero matrícula — inclusive
antes de existir sequência. É precisamente o furo que o reference já documenta, depois de o review da 9.0 ter
corrigido a mesma frase lá: `sql-receitas.md:152-158` ("O banco não confere 'ordem': ele confere **três
coisas no instante em que a chave é ligada**… **Ligar a chave cedo demais não é barrado, e é aí que mora a
armadilha**") e `contrato-motor.md:158`.

Risco baixo porque a frase seguinte ("Ele recusa ligar depois que as pessoas entraram") é verdadeira e carrega
o peso prático. Mas é a mesma falsa precisão que já foi corrigida no reference e ficou de pé na skill.

**Correção:** alinhar a frase com `sql-receitas.md:152`.

- **Status:** ✅ Corrigido em 2026-09-25.
- **Correção aplicada:** a frase passou a dizer o que é verdade — o banco **não confere ordem**, confere três coisas no instante do `update`, então ligar cedo demais passa e não protege nada; a trava de verdade é que **depois que as pessoas entram a chave não volta**.
- ⚠️ **A suíte estava cobrando o erro.** A asserção 14 da `034` (Node) exigia literalmente a frase "única janela" — ou seja, o teste **fixava a afirmação falsa** e teria reprovado a correção. Foi invertida: agora reprova se "única janela" **voltar**, e exige as duas frases corretas. É o mesmo padrão que o review da 9.0 já tinha pegado no reference e deixado passar na skill.

---

## BUG-11 — A pergunta da Fase 3b nunca oferece a campanha só de engajamento

**Severidade:** Baixa · **Onde:** `criar-campanha-outbound/SKILL.md:130-132` · **NOVO**

> "Quer incluir aquecimento **antes do convite**? … Quer assim, outra ordem, ou seguimos **sem aquecimento**?"

As três saídas oferecidas pressupõem o convite. A campanha só de aquecimento existe como **afirmação** duas
linhas antes (`:126-127`, "dá para fazer uma campanha **só de aquecimento**, sem convite e sem mensagem"), mas
**nunca como opção falada**. O RF-18 diz "É permitida, **de propósito**, campanha só de engajamento" — e o
usuário não-técnico só chega lá se pedir por conta própria. A própria piloto foi uma campanha só de
engajamento.

**Correção:** uma quarta saída na pergunta ("…ou uma campanha só de aquecimento, sem convite e sem mensagem?").

- **Status:** ✅ Corrigido em 2026-09-25.
- **Correção aplicada:** a pergunta da Fase 3b passou a oferecer **quatro** saídas, incluindo "uma campanha **só de aquecimento**, sem convite e sem mensagem", com a nota de que um usuário não-técnico não adivinha que ela existe se a pergunta só falar em "antes do convite" — e que foi exatamente o formato que a piloto usou.

---

## BUG-12 — `achado_por` é carga estrutural mas não sobrevive à truncagem do payload

**Severidade:** Baixa (hoje inalcançável) · **Onde:** `ob_li_record_engagement`, bloco de truncagem ·
**NOVO — descoberto DURANTE a correção do BUG-02**

**Como apareceu.** Ao implementar `payload.texto_que_sairia` (a correção do BUG-02), o primeiro rascunho
guardava o texto com `clip(..., 1250)`, o mesmo limite do `comment_text`. Antes de publicar, fui conferir o
teto de 2 KB do payload — e o que a truncagem faz:

```sql
-- 029:660-666 (hoje 037)
if char_length(v_payload::text) > 2048 then
  v_payload := jsonb_build_object('truncated', true, 'transition', p_transition,
                                  'reason', left(coalesce(v_new.reason,''),200))
    || (select jsonb_object_agg(e.key,e.value) from jsonb_each(v_payload) e
         where e.key = any (c_stamps) ...);
end if;
```

Ela **reconstrói** o payload do zero, preservando apenas `c_stamps` — os carimbos que a própria função mantém.
**`achado_por` não é carimbo.** Então um payload que estourasse 2 KB perderia `achado_por` em silêncio — e com
ele voltariam **BUG-01** (a linha volta a contar na taxa), **BUG-02** (a `origem` passa a dizer `campanha`) e
**BUG-03** (a agenda do acompanhamento volta a nascer). Um campo que virou o discriminador de três leitores
está guardado num lugar que a função pode jogar fora.

**Por que fica Baixa, e não Média.** Hoje é **inalcançável**: o payload da linha herdada tem ~500 bytes com o
`texto_que_sairia` limitado a 400, e nenhuma transição posterior acrescenta nada nela (ela não é acompanhada
desde o BUG-03). Está guardado por duas coisas: o `clip(..., 400)` na edge, com o motivo escrito ao lado, e a
asserção **82b** da suíte Node, que reprova se o payload passar de 1 KB.

**A correção de raiz, para quando alguém precisar:** fazer `achado_por` e `texto_divergente` sobreviverem à
truncagem. ⚠️ **Não basta pô-los em `c_stamps`** — os carimbos são *tirados do patch* e *restaurados da linha*
(`v_payload - c_stamps || restore`), ou seja, o chamador deixaria de conseguir **gravá-los**, o que quebraria
justamente a escrita da pré-conferência. O caminho é acrescentá-los explicitamente ao conjunto preservado
**dentro do bloco de truncagem**, sem entrar em `c_stamps`.

**Status:** Aberto, com guarda. Documentado aqui e no comentário do `index.ts`.

---

## O que **não** é bug (conferido, para o próximo QA não regastar o tempo)

- **`ob_li_campaign_key_guard` com EXECUTE público** é **exceção rotulada e com canário**: o Postgres recusa
  chamar função de trigger fora de trigger, e a suíte `020` testa exatamente isso (asserções 05 e 10,
  `020_ob_li_funcoes_blindagem.test.sql:109-116,151-157`). As outras 9 funções novas estão fechadas
  (`search_path` fixo, EXECUTE só para `postgres` e `service_role`).
- **A agenda de leitura da piloto cai toda fora da janela da conta** (20:38, 20:54 e 21:16 de São Paulo,
  contra a janela `br` de 9h–18h). Não é defeito: `029:163-166` documenta que checagens vencidas juntas viram
  **uma** leitura, e a última só encerra com leitura provada (review M1 da 6.0). Fica como **observação
  operacional** no `qa_report.md` §6 — a cadência real não é a do techspec, e ninguém tinha escrito isso.
- **O teto de comentário da conta da Karime continua em 5** (o anterior era 8). É a direção segura e a piloto
  segue em acompanhamento; precisa de decisão explícita, não de conserto (`qa_report.md` §6).
- **Os tetos no resumo de ativação estão parametrizados** (`{visita.teto}` etc., `criar…/SKILL.md:338-340`),
  com a trava explícita de `:368` contra escrever 30/15/8 de cor. O C1 do review da 9.0 **não regrediu**.
