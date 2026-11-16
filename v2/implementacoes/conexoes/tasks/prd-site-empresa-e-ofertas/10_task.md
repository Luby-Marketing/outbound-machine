# Tarefa 10.0: O aprofundamento local e o texto que não fica

> **Revisão de 26/10** ([`revisao-leitura-local.md`](revisao-leitura-local.md)). Segunda tarefa da leitura do site no
> computador.

## Visão geral

O aprofundamento (RF-14 a RF-16) passa a ser feito pelo leitor local: até 20 páginas em até 4 níveis, **uma página por
vez em cada site**, com o `Crawl-delay`, e o resumo pelo **Sonnet** via `claude -p`, com a mesma conferência de hoje
(`montarResumo`). Desde a 9.0 o deep já roda pelo mesmo código, mas sem calibração; aqui ele é calibrado, medido e
provado.

A tarefa também fecha a **decisão F da dona**: o texto das páginas **não fica guardado**. Ele existe no computador só
enquanto a empresa é lida e é apagado assim que o resumo (ou a decisão, ou a falha) chega ao banco. Por fim, faz a purga
final e **esvazia o bucket `cx-sites`**, que guarda o Markdown das leituras da nuvem. Apagar o bucket é gesto da dona,
depois da 13.0.

<skills>
### Conformidade com skills

- `supabase`, `supabase-postgres-best-practices` — o `storage_prefix`, os CHECKs, a purga.
- `verification-before-completion`.
</skills>

<requirements>
- A escolha das páginas é a da v12 (RF-15: prioridade de serviços, soluções, produtos, sobre, cases, clientes e
  carreiras; mesma origem; `www.` × raiz; permitidas pelo robots; nunca equipe, login, blog ou arquivo; até 20 páginas e
  4 níveis) — **sem reescrever**.
- **Uma página por vez em cada site**, com intervalo (1,5 s na prova) e o `Crawl-delay` quando maior. Acima de 20 s de
  `Crawl-delay`, o `deep` não roda (`crawl_delay_alto`, CX-123) — reavaliar esse limite com o tempo local medido.
- O texto de cada página vem do `fit_markdown` (sem o menu) e os links da página inteira (9.0). A cota de texto por página
  (`PAGINA_DEEP_MAX`, `TEXTO_DEEP_MAX` — na prova, ~1.200 caracteres por página com 20 páginas) é recalibrada com o texto
  filtrado.
- **O orçamento de tempo do deep** (`LOTE_MS` = 40 s, `PRAZO_MS`, `DEEP_FIM_MS`) foi feito para a parede de 150 s da edge.
  A prova leu 19 páginas uma a uma em 46 s, mais do que o `LOTE_MS`: recalibrar pelo medido. Se precisar tornar as
  constantes configuráveis, a mudança no código é pequena e provada pela `043`.
- O resumo pelo `claude -p` com o **Sonnet**, `--json-schema` = o `resumoSchema` da edge, o prompt **`ob_cx_site_deep_v1`**
  do banco (md5 `4a3d1426…`) e a conferência `montarResumo` (gancho sem URL cai; o número do fato tem de estar no trecho;
  cargo + nome de pessoa cai).
- **Decisão F:** o texto existe só na memória do leitor e na pasta de trabalho do crawl4ai e do navegador enquanto a
  empresa é lida; é apagado quando o `apply` daquela empresa volta — com sucesso, com falha ou sem tempo — e na partida do
  leitor (a sobra de um leitor que morreu). `storage_prefix` nulo passa a significar "sem texto guardado".
- No banco: conferir que os CHECKs `ob_cx_sites_storage_prefix_check` e `ob_cx_sites_storage_prefix_leitura_check` e o
  `ob_cx_site_apply` aceitam o deep concluído **sem** `storage_prefix` (hoje é o caminho do `markdown_falhou`). O contador
  `markdown_falhou` da edge deixa de chamar de falha o "não guardado por regra".
- **A purga final:** zerar o `storage_prefix` das linhas que apontam para o bucket (as leituras da nuvem) e deixar a purga
  de hoje (`ob_cx_site_purga_lista` + `remove`, pela ação `purga` da edge fina) levar tudo. Se o conector do MCP recusar o
  `UPDATE` (como recusou o da `024b`), é gesto da dona no SQL Editor. O bucket fica **vazio**; apagá-lo é da dona, depois
  da 13.0.
- Toda função viva mudada com guarda de md5 e prova reversa; migration espelhada.
- O texto da página nunca em log, estado local, resposta, banco ou bucket.
</requirements>

### Herdado da prova de 26/10 ([`revisao-leitura-local.md`](revisao-leitura-local.md) §3)

- **O deep automático do crawl4ai travou:** a `BFSDeepCrawlStrategy` e o `arun_many` pararam com o `MemoryAdaptiveDispatcher`
  (RAM em 91,7%). O leitor usa a escolha de páginas da v12 e o próprio paralelismo, não o deep do crawl4ai.
- **O ritmo:** 4 páginas ao mesmo tempo na Pipefy → 429 em 11 de 19 e o IP segurado; uma por vez, com 1,5 s, Softplan 19 de
  19 em 46 s.
- **O texto e o resumo:** com o Markdown bruto, o Sonnet viu só os menus e respondeu "não dá para saber" nas 3 ofertas, com
  zero gancho. Com o `fit_markdown`, a Softplan (15 páginas filtradas) teve **resumo válido em ~20 s**, ~US$ 0,08
  equivalente, 5 ganchos propostos e **3 conferidos** (os outros 2 caíram na regra do número do fato). O resultado foi
  diferente do resumo da nuvem de 21/10 — a comparação é da 13.0.
- **A estimativa a medir:** ~70 s por aprofundamento.

### Herdado da 4.0 e do review dela ([`04_task_review.md`](04_task_review.md), seção "Tratamento"; contratos CX-116–CX-126)

- **A home é lida de novo no deep, com os links** (o job da home não os guarda). Localmente isso custa tempo e cota, não
  crédito.
- **`Crawl-delay` acima de 20 s → `crawl_delay_alto`**, sem ler (CX-123); nenhum sono passa do fim da leitura.
- **A purga** (CX-119, CX-125): o banco lista (`ob_cx_site_purga_lista`, por pasta de empresa, o que não é da leitura atual e
  válida) e quem apaga é a edge. A chave do Storage troca `%` por `!` (`ob_cx_site_chave`). Desde a 9.0, quem chama a purga
  é o leitor local, pela edge fina.
- **Apertar um validador que um CHECK chama prende as linhas antigas** (o caso da Sisprime, `044e`): qualquer mudança nos
  CHECKs de `ob_cx_sites` confere antes as linhas vivas.

### Herdado da 9.0

- O deep já roda pelo leitor desde a 9.0 (o servidor local lê uma página por vez por site e devolve o `fit_markdown`),
  **sem calibração**; o upload ao bucket é recusado (nada sai do computador) e o resumo vale sem `storage_prefix`, contado
  como `markdown_falhou` — provisório até esta tarefa.
- Os motivos novos de configuração, o lease por rodada e as fontes de custo novas (`claude_code_site_deep` ou o nome que a
  9.0 fechou).

## Subtarefas

- [ ] 10.1 **Terreno:** md5 das funções vivas que esta tarefa muda; **quantos** objetos há no bucket e quantas linhas com
  `storage_prefix` (contagem, nunca conteúdo); os deeps que a 9.0 já rodou.
- [ ] 10.2 **O lote local do deep:** o `/scrape/batch` do servidor local lendo uma página por vez por site, com intervalo e
  `Crawl-delay`; o orçamento de tempo recalibrado; a cota de texto por página recalibrada com o `fit_markdown`.
- [ ] 10.3 **O resumo pelo `claude -p`** (Sonnet, `resumoSchema`, `montarResumo`); o pior caso (2 chamadas: a nova
  tentativa com a nota) medido em tempo e cota.
- [ ] 10.4 **O texto que não fica:** apagado quando o `apply` volta (sucesso, falha, sem tempo) e na partida do leitor;
  `storage_prefix` nulo; o contador do "não guardado por regra" separado do `markdown_falhou`.
- [ ] 10.5 **O banco** (a migration seguinte): o que os CHECKs, o `apply` e a `ob_cx_site_purga_lista` precisarem para o
  "sem texto guardado" (se precisarem — conferir antes); os prefixos das leituras da nuvem zerados. Guarda de md5 e prova
  reversa.
- [ ] 10.6 **Esvaziar o bucket `cx-sites`** pela purga (ação `purga` da edge fina). Prova: a contagem de objetos do bucket
  em zero e nenhuma linha com prefixo. Depois disso, a ação `purga` sai da edge fina (ou fica inerte até a dona apagar o
  bucket — decidir na tarefa).
- [ ] 10.7 **Suítes:** a `043` (casos do deep) contra o leitor, com os mutantes, mais os casos novos — uma página por vez
  por site, `Crawl-delay`, o tempo recalibrado, o texto apagado em sucesso, falha e queda, nada no bucket; a `044` e as do
  banco que esta tarefa tocar, do arquivo.
- [ ] 10.8 **Integração:** o deep de algumas empresas da rede da dona, no computador dela — o tempo por aprofundamento, a
  cota (equivalente em API), os resumos aceitos pelo validador e os ganchos conferidos, a pasta temporária vazia. A
  comparação com o resumo da nuvem fica só como registro (a medida é da 13.0). **Encerrar a rodada no fim** (gesto da
  sessão principal com o "sim" da dona). Registro em `INTEGRACAO-site-10-0.md`.

## Detalhes de implementação

`techspec.md`, nas partes marcadas *(revisão 26/10)*: § "Modelos de dados" (`ob_cx_sites.storage_prefix`), § "Pontos de
integração" (o crawl4ai local e o `claude -p`), § "Abordagem de testes" e as decisões 6, 8 e 12. A escolha das páginas e a
conferência do resumo estão nos contratos CX-116–CX-126 do `../../README.md`.

## Critérios de sucesso

- Resumos aceitos pelo validador do banco, com ganchos conferidos, feitos no computador da dona — US$ 0 em dinheiro, com o
  tempo e a cota de cada aprofundamento medidos (a estimativa da revisão é ~70 s e ~US$ 0,08 equivalente).
- Uma página por vez em cada site, provado na suíte e visto na integração (nenhum 429 por rajada).
- O texto apagado depois de cada empresa — provado em sucesso, falha e queda do leitor.
- O bucket `cx-sites` vazio e nenhuma linha de `ob_cx_sites` com `storage_prefix`.

## Testes da tarefa

- [ ] Testes unitários — a `043` (deep) contra o leitor, com os mutantes e os casos novos; as suítes SQL tocadas, do
  arquivo, com o md5 em `query_logs`.
- [ ] Testes de integração — o deep na rodada de teste e o bucket esvaziado.
- [ ] Testes E2E — não se aplica (13.0).

## Arquivos relevantes

- [`revisao-leitura-local.md`](revisao-leitura-local.md), [`prova-leitura-local/`](prova-leitura-local/README.md)
  (`probe_lote.py`, `probe_deep_llm.mjs`), `techspec.md`
- `edge-functions/ob-cx-site/index.ts` (v12: `escolher`, `c4Lote`, `processarDeep`, `montarResumo`, `guardar`, `purgar`)
  — no arranjo que a 9.0 fechou
- `044_ob_cx_site_prompt_deep.sql`, `044b_ob_cx_site_resumo.sql` (CHECKs e a purga), `044d_ob_cx_site_review_4_0.sql`,
  `044e_ob_cx_site_resumo_equipe_retirado.sql`, `045d_ob_cx_site_review_5_0.sql` (o `apply` atual),
  `044_ob_cx_site_resumo.test.sql`
- **Criados:** a migration desta tarefa e a suíte dela, os casos novos da `043`, `INTEGRACAO-site-10-0.md`
- **Alterados:** o leitor local (o lote, o tempo, o texto que não fica), `../../README.md` (contratos `CX-NN` e as Dívidas
  do Markdown)
