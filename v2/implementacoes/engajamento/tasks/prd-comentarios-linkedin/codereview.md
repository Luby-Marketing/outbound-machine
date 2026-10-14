# Relatório de Code Review — Visitar, curtir e comentar como passos da cadência
## Rodada de 2026-09-25: o bugfix pós-piloto (QA de 25/09), dentro da tarefa 10.0

> Escopo: o **trabalho não commitado** da branch `feat/passos-engajamento-plugin-0.5.0` — o QA da piloto
> (`qa_report.md`, `bugs.md`), as migrations `036` e `037`, a edge **v8**, as cinco correções de plugin e os
> docs. Os commits anteriores da branch (tarefas 1.0–9.0 + 10.0 parcial) já foram revisados nos seus
> `N_task_review.md` e não são reabertos aqui.
> Conferido contra o projeto **`pbvjsixlqnuzcnqahbxu`** em 2026-09-25, entre 23:20 e 23:45 UTC. Onde o
> documento divergir do banco, **o banco vence**.

## Resumo

- **Data:** 2026-09-25
- **Branch:** `feat/passos-engajamento-plugin-0.5.0` (sem merge em `main`, decisão 1 de `tasks.md`)
- **Status: APROVADO COM RESSALVAS** — com **um bloqueante antes de fechar a 10.0** (C1). Nada do que está no
  ar hoje está errado: a piloto está `paused` e **nenhuma** das 20 linhas do registro cai no caso do C1. O
  bloqueio é para antes de ligar a chave numa campanha nova e antes de publicar o plugin.
- ✅ **Tratado em 2026-10-01** — ver a seção "Tratamento do review" no fim deste documento. C1, M1, M2 e os
  cinco menores estão resolvidos (migrations `038`/`039`, contrato #187, suítes Node 183/183, 62/62 e 81/81
  mutantes). **Falta só rodar as três suítes de banco repontadas** (`024`, `029`, `031`), cuja execução foi
  recusada no momento da tentativa.
- **Arquivos modificados:** 21 rastreados (**+442 / −63**) e 4 novos (`036`, `037`, `bugs.md`, `qa_report.md`
  — 2.055 linhas)
- **Migrations aplicadas no dia:** 2, as duas desta correção (`20260925143255
  ob_li_status_origem_pre_conferencia` e `20260925143602 ob_li_record_engagement_nao_acompanha_herdado`)
- **Edge:** `ob-li-engage` **v8**

## Conformidade com rules

Não existe `.claude/rules` (reconferido). As regras valendo estão no `CLAUDE.md` da raiz, no
`engajamento/CLAUDE.md` e no `plugins/CLAUDE.md`.

| Rule | Status | Observações |
|---|---|---|
| Tudo pelo MCP em `pbvjsixlqnuzcnqahbxu` | OK | 2 migrations; nenhum outro projeto tocado |
| Patch derivado do corpo vivo, conferido por md5 (#84/#111) | OK | as duas são âncora-aborta; as guardas listam os md5 conhecidos e abortam fora deles |
| **Espelho honesto** (arquivo = banco, byte a byte) | OK | extraí o corpo dos dois arquivos e o md5 bate com o `prosrc` vivo, inclusive no comprimento: `036` → `64c74a8d…` bruto / `f56a720b…` normalizado, 27.781 bytes; `037` → `ba5ef611…`, 31.245 bytes |
| Espelho da edge = publicado | OK | baixei a v8 por `get_edge_function`: 137.900 caracteres, md5 **`da22f879b44ec8189cf971d555a3fc69`** — igual ao `index.ts` do repo |
| Função nasce fechada (#117) | OK | as duas: `security definer`, `search_path=public, pg_temp`, EXECUTE só para `postgres` e `service_role` |
| Escritor único do ledger (#16) | OK | a linha da piloto foi encerrada por `ob_li_record_engagement(…,'watch_expired','{"motivo":"herdado"}')`; o estado vivo confirma (`next_watch_at` nulo, `watch_encerrado = herdado`) |
| Nada liga antes da piloto; produção inalterada | OK | 35 campanhas, **1** com a chave (a piloto, `paused`, 0 matrículas vivas); `ob_tick` segue `c2445bab…` e `ob_engine_alerts` segue `684c0890…` |
| Snapshot superado marcado e não reaplicável | OK | `031` e `029` ganharam cabeçalho de SUPERADO e suas guardas recusam o corpo vivo — a lição da `032`, aplicada no dia |
| `INDEX.md` e contratos do `README.md` atualizados | OK | #184, #185 e #186; a numeração segue em #187 |
| Sem segredo, cron ou edge novos | OK | `ob_li_comment_watch` segue o único cron da feature, ativo |
| pt-BR em docs e em tudo que o usuário lê | OK | inclusive as traduções novas de `motivo` e de `origem` |

## Aderência à TechSpec e ao PRD

| Decisão técnica / requisito | Implementado | Observações |
|---|---|---|
| RF-41 — lista de remoção completa, dizendo o que é de quem | SIM | cada item traz `origem` (`campanha` \| `ja_estava_no_ar`); os dois seguem na lista, como o requisito manda |
| Meta principal (≥ 8% dos comentados respondem) medida só sobre o que a campanha publicou | SIM | `taxa_de_resposta` exclui `payload.achado_por` **dos dois lados**; no vivo `leads_comentados` caiu de 3 para 2 |
| `aproveitamento_da_triagem` NÃO muda | SIM, de propósito | mede o funil da IA, que de fato analisou, aprovou e escreveu; está escrito nos três lugares. Vivo: 44,4%, dentro da faixa 40–80% |
| RF-39 / RF-40 — acompanhar 14 dias e avisar no Discord | SIM para a linha herdada (não acompanha) · **ver C1** | o custo aceito ("se responderem ao herdado, ninguém sabe") está escrito e foi decidido |
| RF-36 — rastreabilidade do texto aprovado | SIM | a edge v8 grava `payload.texto_que_sairia`, limitado a **400** caracteres com o motivo (BUG-12) escrito ao lado |
| RF-43 — status junto de convite e mensagem, com motivo | SIM (era PARCIAL) | o bloco de pulados virou duas tabelas, com a tradução dos **quatro** motivos. **Ver M1** |
| RF-42 — consentimento antes do ato público | SIM, ampliado | `adicionar-leads-campanha` ganhou o passo 3b: a segunda porta de entrada passou a pedir um "sim" próprio |
| RF-18 — campanha só de engajamento existe e é oferecida | SIM | quarta saída na pergunta da Fase 3b |
| RF-19 — 0 passos novos em campanha anterior à feature | SIM | a asserção 48 da `035` passou a medir o critério **literal** (`created_at < 2026-09-13`) e ficou mais forte: confere chave, passo, **linha no registro** e `linkedin_reply_comment` = 0 em qualquer campanha |
| Acessibilidade: estado rotulado, sem depender de cor ou glifo | SIM | `{janela_aberta_agora}` e `{ativa}` viraram texto; "Sim ✅" com a regra escrita na skill que não tinha |

## Testes

Todos rodados **do arquivo salvo**. O placar não é transcrição: os quatro de banco de 25/09 estão nos logs do
Postgres com o md5 do arquivo transmitido, e o `md5sum` do disco fecha com eles.

| Suíte | Placar | md5 do arquivo (disco = log) | Quando |
|---|---|---|---|
| `031` (banco) | **38/38** | `d2401a86…` | 15:20:47 UTC |
| `029` (banco) | **47/47** | `65126f4b…` | 15:11:24 UTC |
| `024` (banco) | **53/53** | `282d8290…` | 15:07:33 UTC |
| `035` (E2E, ~25 `ob_tick` reais) | **50/50** | `6a005768…` | 22:22:14 UTC (19:22 SP, as duas janelas fechadas) |
| `034` (banco) | **23/23** | `017bc36c…` | **23:36:32 UTC — rodada NESTE review** (ver m3) |
| `034` (Node) | **61/61** | — | rodada neste review |
| `ob-li-engage` (Node) | **183/183** | — | rodada neste review |
| mutantes da edge | **79/79 pegos** | — | rodada neste review |

- **Ordem certa:** as migrations entraram às 14:32 e 14:36 UTC; todas as suítes rodaram depois.
- **Zero resíduo:** depois da minha rodada da `034`, `_t34` não existe em `li_senders`, `ob_campaigns` nem
  `ob_leads`; o registro segue com 20 linhas e nenhum alerta `li_*` está aberto.
- **O registro é honesto:** os logs também guardam as tentativas anteriores (a `031` em 34/37, a `035` em
  49/50 e um `TRANSPORTE CORROMPIDO`). É isso que prova que o placar final saiu de uma rodada real.

## Problemas encontrados

| Sev. | Arquivo | Linha | Descrição | Sugestão |
|---|---|---|---|---|
| **Alta (bloqueia fechar a 10.0)** | `036_ob_li_status_origem_pre_conferencia.sql` · `037_ob_li_record_engagement_herdado.sql` · `edge-functions/ob-li-engage/index.ts` | `036:472`, `036:198-204`, `036:485-487`, `037:517`, `index.ts:1451` | **C1 — o discriminador é a PRESENÇA da chave, mas `achado_por` também é gravado pelo `reconcile`, onde a campanha PUBLICOU** | usar o valor: `payload->>'achado_por' = 'pre_conferencia'` nos três pontos (ou excluir `'reconcile'`), mais asserção na `031` e no teste 97 da Node |
| Média | `036_ob_li_status_origem_pre_conferencia.sql` | 139-140, 166-167 | **M1 — `volume.comentario.concluidos` e `leads_alcancados` continuam contando a linha herdada** | dar origem ao volume, ou escrever na skill que "concluídos" inclui o herdado e que a lista é quem separa |
| Média | `037_ob_li_record_engagement_herdado.sql` · `README.md` (#185) · `bugs.md` (BUG-03) | `037:27-29` contra `037:177-179` | **M2 — a justificativa escrita é falsa:** "a guarda do `watch_dispatched` já consulta essa lista" (`c_end_motives`) | corrigir o texto: quem impede o re-despacho é `next_watch_at = null` |
| Baixa | `036_ob_li_status_origem_pre_conferencia.sql` | 28-32 | **m1** — o cabeçalho diz que a correção da edge "sai na próxima republicação", e a **v8 saiu no mesmo dia** | atualizar o parágrafo do "o que este arquivo NÃO resolve" |
| Baixa | `036_ob_li_status_origem_pre_conferencia.sql` | 470-472 | **m2** — o comentário diz que `herdado` existe "para que `resp` e `posts` leiam a MESMA definição", e `posts` não o lê | reescrever: uma definição só, hoje lida pelo `resp` |
| Baixa | processo | — | **m3** — a `034` (banco) foi **editada hoje** (chave `comentarios_publicados[].origem`) e era a única suíte sem placar registrado, contra o #90/#110 | já fechado neste review: rodei do arquivo, **23/23**, md5 `017bc36c…` no log às 23:36:32 UTC |
| Baixa | `GO-LIVE-comentarios-linkedin.md` | §5.9 | **m4** — anuncia "os três já feitos" e lista **quatro** | trocar por "quatro" |
| Baixa | `ob-li-engage.mutantes.mjs` | — | **m5** — o caminho novo da v8 não ganhou mutante (79/79, o mesmo número de antes); a cobertura é só da asserção 82b | mutantes "não grava `texto_que_sairia`" e "grava com `clip(…, 1250)`" |

### C1, em detalhe

O `reconcile` chama o mesmo escritor que a pré-conferência:

```ts
// index.ts:1451
if (search.found) return recordFoundComment(exec, search.found, "reconcile");
// → payload = { achado_por: "reconcile", texto_divergente: … }
```

Só que o `reconcile` roda **depois de um `uncertain`**, isto é, depois de a pré-conferência ter sido *provada*
e não ter achado nada, e depois de o POST ter saído. Achar o comentário da conta ali significa exatamente o
contrário de "já estava no ar": **a campanha publicou**. Como os três leitores corrigidos hoje testam a
presença da chave, e não o valor, para essa linha:

1. `taxa_de_resposta` a exclui dos **dois** lados (`036:485-487`) — o denominador da métrica principal do PRD
   volta a ficar errado, agora para baixo;
2. a lista de remoção do RF-41 a rotula `origem = 'ja_estava_no_ar'` (`036:198-204`), e a skill de status
   traduz isso para *"a campanha não publicou nada"* na tela do operador — sobre um comentário que a campanha
   publicou;
3. `ob_li_record_engagement` **não agenda** o acompanhamento (`037:517`), então **RF-39 e RF-40 deixam de
   valer em silêncio** justamente para o comentário cujo envio foi incerto;
4. de tabela: o contrato #184 manda excluir as linhas com `achado_por` da auditoria do RF-36 — e essa sairia
   da auditoria da meta "100% dos publicados aderentes ao RF-36".

**Alcance hoje: nenhum.** Conferido no banco: das 20 linhas do registro, a única com `achado_por` é a da
piloto, com `pre_conferencia`. **Alcance amanhã:** um timeout, uma queda de rede ou um 5xx depois do envio —
o caminho que a spec desenhou o `uncertain` para cobrir.

**Por que nenhum teste pegou:** a asserção 97 da Node (`ob-li-engage.unit.test.mjs:1462`) exercita
`reconcile → done` e confere só `status` e `comment_id`, sem olhar o payload; e a asserção 38 da `031`
(`031_ob_li_engagement_status.test.sql:636-665`), escrita hoje exatamente para este assunto, usa a fixture
`comment_pre_conferencia_achou`. Nenhuma fixture, em banco ou em Node, tem `achado_por = 'reconcile'`.

**Por que a correção pelo valor é segura:** quando existe `uncertain`, a pré-conferência provada já havia dito
que não havia comentário daquela conta naquele post. Logo `reconcile` que acha ⇒ é nosso. `pre_conferencia`
continua sendo o único marcador de linha herdada, e a linha da piloto não muda de classificação.

## Pontos positivos

- **Os espelhos são honestos, e conferi os três** — as duas funções por md5 do corpo contra o `prosrc` vivo, e
  a edge baixando a v8 e comparando byte a byte. É o que separa este repo de um repositório de snapshots
  decorativos.
- **Escopo cirúrgico.** O `036` mexe em dois lugares e o `037` em dois; o resto do corpo fica idêntico **por
  construção**, com a prova reversa escrita. Nenhuma migration tocou `ob_tick` nem o detector.
- **Correção pelo escritor único, não por `UPDATE`.** Encerrar a linha da piloto com
  `watch_expired {"motivo":"herdado"}` custou uma entrada em `c_end_motives` e manteve a invariante #16
  intacta — era mais fácil, e muito pior, fazer um `update` na mão.
- **BUG-05 fechado sem código**, com o registro de que a migration planejada seria desnecessária. Conferir o
  dado vivo antes de escrever o patch é a lição, e ela ficou escrita.
- **BUG-10: o teste cobrava o defeito.** A asserção 14 da Node exigia a frase falsa ("única janela") e teria
  reprovado a correção. Foi invertida em vez de contornada, e a pergunta "o teste estava certo?" ficou
  registrada como método.
- **A asserção 38 da `031` foi desenhada para não poder passar por ausência:** ela publica um comentário de
  verdade para o agregado sair de 0 para 1, senão o `em_acompanhamento: 0` da asserção 20 seria uma asserção
  que nenhum bug faz falhar.
- **A 82b fecha o caminho mais consequente do #180** — o que reescreve o `comment_text` —, que atravessou
  quatro tarefas e um review sem teste nenhum.
- **A asserção 48 da `035` foi corrigida para o critério literal do RF-19 em vez de afrouxada**, e passou a
  medir quatro coisas em vez de duas.
- **Os avisos de plugin não viraram só texto:** cada um tem asserção (57 a 61) que reprova a volta do erro,
  inclusive a varredura contra `✅` sozinho numa célula e contra `{janela_aberta_agora}` numa linha de tabela.

## Recomendações

1. **Tratar o C1 antes de fechar a 10.0** — antes de publicar o plugin e antes de ligar a chave em qualquer
   campanha nova. São três predicados e duas asserções.
2. **Decidir o M1 explicitamente**, como o `aproveitamento_da_triagem` foi decidido: ou o volume ganha origem,
   ou a skill diz que "concluídos" conta o herdado. Hoje o status imprime **3 comentários** e **denominador
   2** na mesma tela, sem uma linha que explique a diferença.
3. **Corrigir o M2 no `037`, no `README.md` (#185) e no `bugs.md`.** O comportamento está certo; o que está
   errado é o registro — e é do registro que sai o próximo patch (#168).
4. **Quando o BUG-12 for tratado, note que ele e o C1 se cruzam:** quanto mais leitores dependem de
   `achado_por`, mais caro é ele sumir na truncagem **e** mais caro é ele ser ambíguo entre duas origens.
   Gravar a origem em duas chaves distintas, ou num valor preservado pela truncagem, resolve os dois.
5. **Antes do go-live**, as pendências que sobram de `tasks.md` continuam abertas e nenhuma é de código desta
   rodada: **P3** (a `015` pede a conta da Juliana, quando há conta `br` ativa desde 24/09), **P4**
   (`ob_li_budget` e `ob_li_in_window` vivas sem espelho) e **P5** (a sonda `ob-li-engage-probe`, conferida
   agora: ainda publicada, **v7** — gesto manual pelo painel).

## Tratamento do review — 2026-10-01

Feito no mesmo dia, pela ordem das severidades. **O que mudou no banco não mudou dado nenhum:** a única linha
viva com `achado_por` é a da piloto, com `pre_conferencia`, e ela segue exatamente como estava.

| Achado | O que foi feito | Prova |
|---|---|---|
| **C1** | O discriminador passou a ser o **valor**: `payload->>'achado_por' = 'pre_conferencia'` nos três pontos (`origem`, o booleano da taxa e a agenda do acompanhamento). Migrations `ob_li_status_herdado_so_pre_conferencia` e `ob_li_record_engagement_herdado_so_pre_conferencia` (escritor **v6**), as duas patch âncora-aborta derivado do corpo vivo, espelhos **`038`** e **`039`**; contrato **#187** | corpos vivos `5ef61363…` / `69b2823b…`, idênticos aos arquivos **byte a byte** (extraí o corpo e comparei o md5, inclusive comprimento); `036` e `037` marcados SUPERADO; na piloto, `origem`, denominador (2) e acompanhamento (2) inalterados |
| **C1, testes** | Asserção **97** da Node passou a fixar `achado_por`/`texto_divergente` **e** captura o cenário `comment_reconcile_achou_o_nosso` (#77), que entrou no recorte da `031`. Asserção **39** da `031`: `origem = campanha`, agenda presente, denominador 5 → 6, acompanhamento 1 → 2, e a herdada seguindo fora dos dois | Node **183/183**; `024` passou a 54 cenários e `029`/`031` repontadas para os md5 novos (**pendente de rodada**, ver abaixo) |
| **M1** | Decidido explicitamente, e escrito nos dois lugares: `volume.comentario.concluidos` **continua** contando a linha herdada (o passo terminou), e a **skill de status** passou a ser obrigada a escrever a diferença na mesma linha ("3 toques concluídos, dos quais 1 já estava no ar ⇒ 2 publicados") | asserção **62** da `034` (Node) — que na primeira rodada reprovou por um regex meu que assumia a quebra de linha, corrigido para `\s+` |
| **M2** | Corrigido o registro em quatro lugares (`039`, cabeçalho do `037`, README #185 e `bugs.md`): quem impede o re-despacho é **`next_watch_at = null`**, não a guarda do `watch_dispatched` — que nem lê `c_end_motives` | — |
| **m1, m2** | Reescritos no `038`: o cabeçalho não diz mais que a correção da edge está pendente (a v8 saiu em 25/09), e o comentário do `herdado` não afirma mais que o `posts` lê a mesma definição | — |
| **m3** | Fechado no próprio review: `034` (banco) rodada do arquivo, **23/23**, md5 `017bc36c…` no log às 23:36:32 UTC de 25/09 | — |
| **m4** | `GO-LIVE` §5.9: "os três já feitos" → "os quatro", e a seção nova **§5.9.1** com a tabela dos dois valores de `achado_por` | — |
| **m5** | Dois mutantes novos para o caminho da v8 (não gravar `texto_que_sairia`; gravá-lo a 1250 e inflar o payload) | **81/81** mutantes pegos (eram 79) |

**Fechamento em 2026-10-14.** A Karime rodou as três do arquivo pelo SQL Editor: **`024` 54/54** e
**`029` 47/47 PASS**. A **`031`** abortou — não numa asserção, mas na asserção **39**, que eu escrevi: ela
reusou `v_j` depois de a asserção 38 trocar aquela variável (de mapa de passos para retorno do status), então
o `step_id` saiu nulo e o escritor recusou com `22023`. Corrigido no mesmo dia (mapa montado na própria
chamada, como a asserção 32 faz) e provado por teste de fumaça no banco com os helpers e o cenário reais;
o arquivo passou a ter md5 `1e56f85b…`, e a **2ª rodada deu 39/39 PASS** no mesmo dia. O produto não tinha
defeito: o C1 já estava provado pelo md5 do corpo vivo, pela suíte Node e pela prova dirigida de 7/7, e agora
também pela suíte de banco — **a asserção 39 é a prova em Postgres de que a linha do `reconcile` conta na taxa,
é `origem = campanha` e ganha a agenda de 14 dias**.

✅ **Com isso o tratamento do review está completo:** `024` 54/54, `029` 47/47, `031` 39/39, Node 183/183 e
62/62, 81/81 mutantes, resíduo zero e produção inalterada. As três estão prontas; a
`029` é a mais pesada (chama `ob_li_comment_watch` em modo real, que reserva leitura nas contas reais dentro da
transação desfeita, e apaga o segredo do Vault numa subtransação), então vale rodá-la fora dos minutos `:x5`,
`:x9` e `:37`. As de Node estão verdes agora: **183/183**, **62/62** e **81/81** mutantes.

## Conclusão

A rodada de bugfix é boa: pega a raiz certa (#180 — uma linha `done` não é prova de que esta campanha
publicou), corrige três leitores com patches derivados do corpo vivo, mantém arquivo = banco = publicado nos
três artefatos, e registra com honestidade tanto o que não mudou de propósito quanto o que ficou aberto. Os
placares são verificáveis, e verifiquei todos: 38/38, 47/47, 53/53, 50/50, 23/23, 61/61, 183/183 e 79/79
mutantes.

O que impede o "aprovado" simples é que a correção escolheu como discriminador a **presença** de
`payload.achado_por`, e essa chave tem **dois autores** na edge. Para o autor que a piloto mostrou
(`pre_conferencia`) a correção está exata; para o outro (`reconcile`) ela inverte o sinal das três decisões,
inclusive desligando em silêncio o acompanhamento de 14 dias do comentário cujo envio foi incerto. Não há
nenhuma linha assim no banco hoje, então nada está errado em produção — e é por isso que dá para tratar isto
com calma, mas **antes** de a chave ser ligada numa campanha nova.
