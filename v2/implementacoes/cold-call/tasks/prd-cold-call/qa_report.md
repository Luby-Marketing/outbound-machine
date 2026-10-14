# Relatório de QA — Skill `/cold-call` (lista de ligação por engajamento)

## Resumo

- **Data:** 2026-10-14, das 18:56 às 19:30 UTC · **Projeto:** `pbvjsixlqnuzcnqahbxu` · **Branch:**
  `feat/passos-engajamento-plugin-0.5.0`, árvore de trabalho sem commit (plugin 0.6.0)
- **Status: REPROVADO para publicar a 0.6.0.** A feature funciona: os 10 requisitos funcionais da v1 passaram,
  a lista bate com o banco byte a byte e o painel não tem nenhuma violação WCAG 2.2 A/AA em oito configurações.
  O que reprova:
  - dois bugs **Média**: os textos da skill prometem uma regra que o banco não aplica (BUG-01), e a suíte que
    cobre notas, mercado e novo/antigo não roda do arquivo (BUG-02);
  - a tarefa 6.0 não está fechada. O `execute_qa.md` só aprova com todas as tarefas completas.
- **Total de requisitos verificados:** 15 (10 RF da v1 + D34, D35 e D36 da tarefa 6.0 + acessibilidade +
  privacidade) · **Atendidos:** 14 · **Parcial:** 1 (D35, ver BUG-01)
- **Bugs encontrados:** 5 — **2 Média**, 3 Baixa. Detalhe e reprodução em [`bugs.md`](bugs.md).

### Nota de método: o que foi usado no lugar de cada ferramenta do `execute_qa.md`

O prompt foi escrito para uma aplicação web em `localhost`. Esta feature tem três superfícies: a fila no banco,
a skill que conversa no terminal e o painel, um HTML que abre do disco. Mantive as etapas e troquei o
instrumento onde não havia aplicação web:

| Etapa do `execute_qa.md` | Instrumento usado aqui |
|---|---|
| Playwright MCP (`browser_*`) | **Playwright 1.63 (biblioteca)** no Edge, sem interface, com **axe-core 4.11** injetado. O MCP do Playwright não está neste ambiente. O script está em [`qa_evidencias/scripts/e2e_painel.mjs`](qa_evidencias/scripts/e2e_painel.mjs) |
| E2E de cada RF | **5 rodadas reais da skill**, com o plugin carregado da pasta (`claude -p --plugin-dir`, várias vezes, como a 5.0 fez), mais as **suítes do banco rodadas do arquivo**, com o md5 do texto executado calculado pelo próprio Postgres |
| `browser_snapshot` / estado | `execute_sql` sobre a view, a consulta `§1` da skill rodada **como está no arquivo**, e auditoria da planilha e do painel gerados, por script, devolvendo só contagens e impressões digitais |
| `browser_console_messages` / `network_requests` | Captura do console e das requisições no Playwright (zero erros e zero requisições para fora, nos painéis fictícios e no real) |
| Capturas de evidência | 13 PNGs do painel **fictício** em [`qa_evidencias/`](qa_evidencias/). O painel real tem telefone e e-mail: foi testado (contagens, axe, sem rolagem lateral), **sem captura** |

Nada foi implantado. O banco foi lido; as escritas de teste ficaram dentro de blocos desfeitos e foram conferidas
depois (zero resíduo). As rodadas da skill responderam **"não"** ao registro: `ob_cold_call_deliveries` seguiu
em **0** linhas. Não houve chamada ao Apollo nem às edges.

---

## 1. Análise de documentação

PRD (RF-01 a RF-11), TechSpec, `tasks.md`, `01_task.md`…`06_task.md`, os seis reviews, `contexto-e-decisoes.md`
(D1–D36), o `README.md` e o `CLAUDE.md` da feature, a skill inteira (`SKILL.md`, as três referências, o modelo
do painel, o comando) e `03_testes/`.

**RF da v1 (escopo revisto por D12):** RF-01, 02, 03, 04, 05, 06, 07 (só "gerar"), 08, 09 (sem botões) e 11.
Fase 2, fora do QA: RF-07 "importar", RF-10, os botões do RF-09 e o O3.

**Estado das tarefas:**

| Tarefa | Declarado | Confere? |
|---|---|---|
| 1.0 Fila e registro | `[x]` | ✅ a view no ar é a da `019` (`viewdef` `648eb4bc…`); funções com o corpo registrado. **A dívida do bloco 3 se confirmou: ele não roda** (BUG-02) |
| 2.0 Skill e CSV | `[x]` | ✅ |
| 3.0 Painel | `[x]` | ✅ comportamento; ⚠️ a `saida/` de `03_testes` não é a do modelo atual (BUG-03) |
| 4.0 Telefone | `[x]` | ✅ suíte `009` 41/41 e edges 49/49 do arquivo; cron 74 ativo, ainda sem execução (a primeira é 15/10, 13:17 UTC) |
| 5.0 Publicação | `[x]` | ✅ `plugin validate` passa no plugin e no catálogo; a 5.6 (conferência do dono) segue aberta |
| **6.0 Lista mais completa** | **`[ ]`** | ❌ **não fechada**: `06_task.md:3` diz "em execução"; o M1 do review está sem decisão, e os textos foram escritos como se ele estivesse resolvido (BUG-01) |

---

## 2. Preparação do ambiente

| Verificação | Resultado |
|---|---|
| Migrações | 14 `ob_cold_call_*`, a última é a `019` (`9459aabb…`, igual ao arquivo); nenhuma `020` |
| View `ob_cold_call_queue` | 35 colunas; `security_invoker=true`; `relacl` só `postgres` e `service_role` (leitura) |
| Fila agora | **290 pessoas**, 0 Brasil / 290 EUA; 0 entregas registradas; 72 linhas de controle de telefone |
| Edges | `ob-cold-call-phone-webhook` v1 e `ob-cold-call-enrich` v3, `verify_jwt=false`, as mesmas que a 5.0 conferiu byte a byte |
| Cron `ob_cold_call_enrich_daily` | jobid 74, `17 13 * * 1-5`, ativo, md5 do comando `f69c7271…` (o da `015`), 0 execuções |
| Alertas | `ob_cold_call_enrich_alerts()` vazio; nenhum alerta de cold call no detector do motor (`e3d4dba6…`) |
| Avisos de segurança | Só os informativos "RLS sem policy" nas três tabelas, que é o desenho. O `SECURITY DEFINER` é da view legada `cold_call_queue` |
| Plugin | 0.6.0; `claude plugin validate` passa no plugin e no `marketplace.json` |
| Painel de testes | servidor estático próprio do script, na `03_testes` regerada numa cópia fora do repositório (BUG-03) |

---

## 3. Requisitos verificados

| ID | Requisito | Status | Evidência |
|---|---|---|---|
| RF-01 | Fila por engajamento real, com o filtro de abertura automática | **PASSOU** | Bloco 1 da `005` do arquivo (md5 `da5edc8e…`): **0 diferenças** com a consulta da régua nas três janelas; 77 / 126 / 290 pessoas dos dois lados. Bloco 2, asserção 4 (robô): 0 |
| RF-02 | Faixas e as três janelas lado a lado, da mais quente para a mais fria | **PASSOU** | Bloco 2: faixa coerente, 7 ≤ 14 ≤ 30, janelas aninhadas (0 violações). Planilha real: 0 faixas incoerentes, 0 fora de ordem. Tabela das quatro faixas × três janelas no resumo de R3/R4 = banco (0/31/15/244 · 0/11/10/105 · 0/2/6/69) |
| RF-03 | Mercado BR/US calculado na fila; filtro por mercado | **PASSOU** | Bloco 2 (9, 10, 27): 0. Variante do bloco 3 (45-48): Brasil e mercado ambíguo exercitados, 4/4. R2 `/cold-call br`: régua no topo + "mercado vazio" com as 290 dos EUA. Painel: filtro de mercado nas duas abas (E07, S03) |
| RF-04 | Telefone limpo; sem telefone aparece com a situação | **PASSOU, com ressalva** | Bloco 2 (14, 15, 19, 20): 0. Variante (29-39): 11/11. Suíte `009` do arquivo depois da `018`: **41/41**. Edges: 49/49. Planilha: 107 com telefone, 0 com apóstrofo. **Ressalva:** 176 pessoas ainda não buscadas; a primeira execução agendada da busca é amanhã |
| RF-05 | Exclusões do motor (descadastro, bounce, não contatar, respondeu) | **PASSOU** | Bloco 2 (5, 6): 0 |
| RF-06 | Notas de bloqueio e de HubSpot, sem remover ninguém | **PASSOU** | Variante (40-44, 50-55, 100-101): **13/13**, inclusive bloqueio por nome só para lead sem e-mail e as três fontes de HubSpot. Fila real: 1 aviso de HubSpot, 0 de bloqueio |
| RF-07 | Modo "gerar" (importar é fase 2) | **PASSOU** | A skill só gera; os pedidos de registrar ligação têm resposta pronta em `mensagens` |
| RF-08 | Pergunta o formato (planilha ou painel) | **PASSOU** | R3: pergunta com duas opções, sem oferecer publicação. R4: o pedido já dizia "painel", e ela não perguntou |
| RF-09 | Painel só de consulta: Todos e Top 50, filtros, telefone copiável | **PASSOU** | 55 conferências Playwright (seção 4) + `testes.html` **240/240** com o modelo atual + painel real de R4: 290 pessoas, 601 links todos `https`, sem recusa, sem erro de console |
| RF-11 | Novo/antigo, subiu de faixa, registro só depois do "sim" | **PASSOU** | Variante (60-67, 70-87, 90-97): **33/33**, inclusive `dry_run` padrão, idempotência pelo rótulo, `pk` antigo resolvido e acesso negado a `anon`/`authenticated`. R3 e R4: pergunta sozinha depois da entrega, "não" → prévia, **0 linhas gravadas** |
| D34 | Cargo e LinkedIn da pessoa pelo cadastro quando o lead está vazio | **PASSOU** | Planilha real: cargo em 290 de 290, LinkedIn da pessoa em 169 |
| D35 | Site e LinkedIn da empresa (colunas 20 e 21) | **PARCIAL** | Os valores estão lá (site em 290, só domínio; LinkedIn da empresa em 142, todos `www.linkedin.com`), mas **a regra que a skill documenta não é a que o banco aplica**: 3 sites e 3 LinkedIns diferem dela hoje (**BUG-01**) |
| D36 | Régua à vista no topo da primeira resposta | **PASSOU, com ressalva** | R2, R3 e R4: o `COMO-PONTUA` abre a resposta, acima do resumo; R1 (mercado inválido) e R2 sem permissão saem sem ele, como manda `mensagens`. Saiu reescrito em R3/R4 (**BUG-05**) e o `SKILL.md` se contradiz sobre as exceções (**BUG-04**) |
| PRD — Acessibilidade | Contraste nos dois temas, teclado, rótulos, telefone copiável | **PASSOU** | Seção 5 |
| PRD — Privacidade | Sem link público; dado pessoal só na pasta da sessão | **PASSOU** | Nenhuma requisição para fora (painéis fictício e real). As rodadas não tentaram publicar e apagaram as próprias cópias de trabalho (as pastas temporárias das sessões ficaram vazias). Avisaram da cópia no histórico, com o caminho, sem apagar (`COPIA-NO-HISTORICO`) |

**Desempenho:** bloco 4 do arquivo, leitura completa na ordem da skill: 703, 516, 511, 518, 509, 515 ms
(meta: 3 s).

---

## 4. Testes E2E executados

### 4.1 Rodadas reais da skill (texto integral em [`qa_evidencias/rodadas/`](qa_evidencias/rodadas/))

Plugin carregado da pasta, cada rodada numa pasta própria fora do repositório, ferramenta de publicação e de
migração **desligadas** na sessão. A planilha e o painel foram auditados por script, sem trazer linha de pessoa
para a conversa.

| Rodada | Pedido → respostas | Resultado | Observações |
|---|---|---|---|
| R1 | `/cold-call xx` | **PASSOU** | Pergunta o mercado; **não leu a fila** (3 passos, US$ 0,35); sem a régua, como manda o texto |
| R2a | `/cold-call br`, sem permissão no banco | **PASSOU** | A ferramenta do banco tem outro nome nesta instalação (`mcp__claude_ai_Supabase__execute_sql`) e a primeira tentativa foi negada. A skill deu o erro de leitura, **não montou a lista por outro caminho** e não mostrou a régua. Caso de borda `FILA-INDISPONIVEL` exercitado sem querer |
| R2 | `/cold-call br` | **PASSOU** | Régua no topo, literal; "lista do Brasil vazia… EUA tem 290. Quer essa?"; nenhum arquivo |
| R3 | `/cold-call us` → `planilha` → `não` | **PASSOU** | Régua → resumo → avisos → pergunta de formato. Planilha `cold-call-us-2026-10-14.csv`: **md5 `7ee19ea3…` = `md5_do_arquivo` do banco** (consulta `§1` rodada como está no arquivo às 16:06), BOM, LF, 290 linhas, 21 campos, 0 violações. "Não" → prévia + aviso da cópia no histórico. US$ 1,19 no total |
| R4 | "quero o painel de ligação do comercial, dos dois mercados" → `não` | **PASSOU** | Não perguntou o formato. Painel: fora dos dois pontos de encaixe, **idêntico ao modelo**; planilha embutida com o mesmo md5 `7ee19ea3…`; recência com 290 números distintos; nada externo. US$ 1,17 |

### 4.2 Banco — suítes rodadas do arquivo

| Suíte | Resultado | Prova de que rodou o arquivo |
|---|---|---|
| `005` bloco 1 (régua) | **0 diferenças** | md5 do texto executado `da5edc8e…` = trecho 33-119 do arquivo |
| `005` bloco 2 (24 asserções de leitura) | **24/24**, zero violações | `d1fc4f2e…` = trecho 122-215 |
| `005` bloco 3 (66 asserções que gravam) | **FALHOU: aborta (23505) e o 110 acusa 72 "resíduos"** — BUG-02 | `92d46013…` = trecho 218-605 |
| `005` bloco 3, **variante** com 2 trocas declaradas | **66/66** | md5 do arquivo `92d46013…` + cada troca casou 1 vez; variante `5e04a881…` |
| `005` bloco 4 (tempo) | 509–703 ms | `4ea53503…` = trecho 608-626 |
| `009` (RPCs do telefone, 40 casos + rollback) | **41/41** | `239cac32…` = arquivo sem a quebra final |
| `008` (edges, Node) | **49/49** | rodado do disco |
| `016` (alertas) | **não rodada** | O arquivo tem `DELETE`, e o `execute_sql` do MCP recusa qualquer bloco com `DELETE`. Nada que ela cobre mudou desde a `017` (corpo do detector `e3d4dba6…` igual) |

### 4.3 Painel — Playwright + axe (resultado em [`qa_evidencias/resultado-e2e.json`](qa_evidencias/resultado-e2e.json))

| Fluxo | Resultado | Observações |
|---|---|---|
| Página de testes do projeto (`testes.html`) com o modelo atual | **PASSOU** — 240/240 | O `README` de `03_testes` diz 231 (BUG-03) |
| Carga: 120 pessoas na ordem da planilha, rótulos das abas, título | **PASSOU** | |
| 12 combinações de filtro (mercado × novos × telefone) **clicadas**, conferidas nas duas abas | **PASSOU** — 12/12 | Top 50 = os 50 sinais mais recentes entre quem passa no filtro (D28) |
| "Limpar filtros" (aparece, limpa, devolve o foco) | **PASSOU** | |
| Abas pelo teclado (setas, Home, End), `#top50` na URL, só a aba ativa no Tab | **PASSOU** | Padrão ARIA de abas |
| Copiar telefone: rótulo "Copiado", aviso ao leitor de tela, **número na área de transferência real** | **PASSOU** | Volta a "Copiar" em 2,5 s |
| Links: 265, todos `https`, nova aba com `noopener noreferrer` e aviso "(abre em nova aba)" | **PASSOU** | Contagem de links de pessoa, site e LinkedIn da empresa = esperado do gerador |
| Texto hostil (`<script>`, `"><img>`) aparece como texto | **PASSOU** | |
| "Voltar ao topo" | **PASSOU** | Sobe e devolve o foco à aba ativa |
| Estados: vazio, pequeno (Top 50 com 7), filtro sem ninguém, modelo sem dados | **PASSOU** | |
| Recusas: cabeçalho de 19 colunas, trocada, faltando, sobrando, renomeada, linha curta, total adulterado | **PASSOU** — 7/7 | Caixa `role="alert"`, sem lista |
| Painel **real** (R4, aberto do disco) — claro desktop e escuro 375 px | **PASSOU** | 290 pessoas, 0 erros, 0 requisições externas, sem rolagem lateral, 0 valores de link virando texto |

---

## 5. Acessibilidade (WCAG 2.2 A/AA)

**axe-core 4.11** (`wcag2a`, `wcag2aa`, `wcag21a`, `wcag21aa`, `wcag22a`, `wcag22aa`): **0 violações** e 0 itens
para revisão manual em todas as configurações — fictício claro e escuro (preferência do sistema) no desktop,
claro e escuro a 375 px, 320 px, painel vazio e o painel **real** claro e escuro. Boas práticas do axe (painel cheio, claro): 0.

- [x] **Navegação por teclado** — 60 paradas de Tab, todas com contorno de foco visível (2.4.7). Ordem: "Como ler esta
  lista" → mercado → filtros → abas → painel → por pessoa: site → LinkedIn da empresa → Copiar → LinkedIn.
  Abas por setas, Home e End. Não há diálogo, então Esc não se aplica. [Captura](qa_evidencias/02-foco-teclado-copiar.png)
- [x] **Elementos interativos com rótulo descritivo** — "Copiar telefone de {nome}"; "Site da empresa {empresa} (abre em
  nova aba)"; abas com contagem; `role="tablist"`/`tab`/`tabpanel` ligados por `aria-controls` e `aria-labelledby`.
- [x] **Imagens com texto alternativo** — a página não tem imagem.
- [x] **Contraste** — regra `color-contrast` do axe sem violação nos dois temas (a 5.0 mediu no mínimo 6,27 no claro e 6,66
  no escuro).
- [x] **Formulários com rótulo** — rádios e caixas dentro de `<label>`; o grupo de mercado em `fieldset`/`legend`.
- [x] **Mensagens de erro claras e acessíveis** — painel adulterado ou fora do contrato: `role="alert"`, em português,
  dizendo o que fazer ("peça uma nova geração da lista").
- [x] **Refluxo (1.4.10)** — sem rolagem horizontal a 320 px, a 375 px e com zoom de 200% (640 px CSS).
- [x] **Espaçamento de texto (1.4.12)** — com altura de linha 1,5, letra 0,12 em, palavra 0,16 em e parágrafo 2 em:
  nada cortado, nada transbordando da linha da pessoa (desktop e celular).
- [x] **Tamanho de alvo (2.5.8)** — a regra `target-size` do axe passa. Ver a observação O1.
- [x] **Sem depender de cor** — faixa sempre com o nome; traço do "sem sinal" tem texto para leitor de tela.

---

## 6. Verificações visuais

| Tela | Captura | Observação |
|---|---|---|
| Lista cheia, claro, desktop | [01](qa_evidencias/01-cheio-desktop-claro.png) | Resumo, avisos, filtros, abas e linhas em quatro zonas, alinhadas |
| Foco de teclado no "Copiar" | [02](qa_evidencias/02-foco-teclado-copiar.png) | Contorno de 2 px na cor de destaque |
| Top 50 | [03](qa_evidencias/03-cheio-top50.png) | |
| Filtro sem ninguém | [04](qa_evidencias/04-filtro-sem-ninguem.png) | Motivo e botão para limpar |
| Escuro, desktop | [05](qa_evidencias/05-cheio-desktop-escuro.png) | Tema pela preferência do sistema |
| Celular 375 px, claro e escuro | [06](qa_evidencias/06-cheio-celular-375.png), [07](qa_evidencias/07-cheio-celular-375-escuro.png) | Uma coluna, sem corte |
| 320 px | [08](qa_evidencias/08-cheio-320.png) | |
| Lista vazia | [09](qa_evidencias/09-estado-vazio.png) | |
| Painel adulterado / planilha de 19 colunas | [10](qa_evidencias/10-painel-quebrado-recusado.png), [11](qa_evidencias/11-planilha-de-19-colunas-recusada.png) | Ver O2 |
| Espaçamento de texto ampliado | [12 desktop](qa_evidencias/12-espacamento-de-texto-desktop.png), [12 celular](qa_evidencias/12-espacamento-de-texto-celular.png) | |

Nenhuma inconsistência visual que mereça bug.

---

## 7. Bugs encontrados

| ID | Descrição | Severidade | Evidência |
|---|---|---|---|
| BUG-01 | `csv-cold-call.md` e o README do plugin documentam a trava "mesma empresa" para site e LinkedIn da empresa, e a fila não a tem (3 + 3 linhas divergem hoje) | **Média** | consulta abaixo; `bugs.md` |
| BUG-02 | Bloco 3 da `005` não roda do arquivo: 23505 no primeiro `insert` e o 110 conta as 72 linhas reais como resíduo | **Média** | md5 `92d46013…`; variante 66/66 |
| BUG-03 | `03_testes/saida/` gerada com um modelo anterior; `README` com placar 231 (são 240) e o critério antigo do LinkedIn da pessoa | Baixa | `diff` das linhas 331 e 335 do `modelo.html` |
| BUG-04 | `SKILL.md:65-66` × `:181`: quais mensagens saem sem o `COMO-PONTUA` | Baixa | citação |
| BUG-05 | O `COMO-PONTUA` saiu reescrito em R3 e R4 (literal em R2) | Baixa | [`rodadas/r3.md`](qa_evidencias/rodadas/r3.md), [`r4.md`](qa_evidencias/rodadas/r4.md) |

### BUG-01 — consulta (só contagens)

```sql
with b as (
  select q.company_domain, q.company_linkedin_url,
         ob_norm_domain(l.variables->>'domain') as d_lead,
         case when split_part(ob_norm_email(l.email), '@', 2) <> all (array['gmail.com','googlemail.com','hotmail.com',
              'outlook.com','live.com','yahoo.com','yahoo.com.br','icloud.com','me.com','aol.com','proton.me','protonmail.com',
              'uol.com.br','bol.com.br','terra.com.br','msn.com'])
              then nullif(split_part(ob_norm_email(l.email), '@', 2), '') end as d_email,
         coalesce(ob_norm_domain(t.domain), ob_norm_domain(t.url)) as d_cad,
         nullif(btrim(l.variables->>'company linkedin url'), '') as li_lead,
         nullif(btrim(t.linkedin_page), '') as li_cad,
         (t.id is not null and (norm_name(t.name) = norm_name(l.company)
            or coalesce(ob_norm_domain(t.domain), ob_norm_domain(t.url))
               in (ob_norm_domain(l.variables->>'domain'), nullif(split_part(ob_norm_email(l.email), '@', 2), '')))) as mesma_empresa
    from ob_cold_call_queue q
    join ob_leads l on l.id = q.lead_id
    left join people pe on pe.id = l.people_id
    left join targets t on t.id = pe.company_id
)
select count(*) filter (where company_domain is distinct from coalesce(d_lead, d_email, case when mesma_empresa then d_cad end)) as site_diverge,
       count(*) filter (where company_linkedin_url is distinct from coalesce(li_lead, case when mesma_empresa then li_cad end)) as linkedin_diverge
  from b;
-- 14/10/2026 ~19:07 UTC: site_diverge 3, linkedin_diverge 3 (290 pessoas)
```

### Observações (não são bugs)

- **O1 — alvos abaixo de 24 px que passam pela exceção de espaçamento.** "Como ler esta lista" tem 22 px de altura e o link
  "LinkedIn" da pessoa, 20 px. A 2.5.8 aceita, porque não há outro alvo a menos de 12 px do centro deles, e o axe
  concorda. Se o modelo mudar de novo, vale dar `min-height: 1.5rem` aos dois, como já têm os links da empresa.
- **O2 — erro com a mesma cara do vazio.** O painel recusado usa a caixa tracejada neutra do estado vazio. O texto e o
  `role="alert"` estão certos; visualmente, "não use esta página" fica com o mesmo peso de "ninguém nesta lista".
- **O3 — casos sem exemplo na fila real.** Brasil, mercado ambíguo, bloqueio, não-ligar e "subiu de faixa" têm zero
  casos hoje. Só a variante do bloco 3 (desfeita) os exercita, o que torna o BUG-02 mais importante do que parece.
- **O4 — custo.** As cinco rodadas custaram cerca de US$ 4,4; uma geração completa com resposta "não" ficou em ~US$ 1,2 (a 5.0 mediu ~US$ 2,3 com registro).
- **O5 — limpeza.** Removidos, ao fim: as pastas das rodadas (planilha e painel reais), o histórico das cinco
  sessões de teste (duas cópias da resposta do banco) e as pastas temporárias delas, que já estavam vazias. O
  dado pessoal não ficou neste repositório: as evidências têm só o conjunto fictício e contagens.

---

## 8. O que não foi verificado

- **Registro aceito numa rodada real** ("sim" + nome): gravaria 290 entregas de verdade em produção. A RPC foi
  coberta pela variante do bloco 3 (desfeita) e pelas rodadas reais da 5.0.
- **A primeira execução agendada da busca de telefone** (15/10, 13:17 UTC) e a consulta `webhook_result`.
- **Instalação pelo GitHub** — só existe depois do commit e do merge da 0.5.0 + 0.6.0.
- **A conferência de negócio do dono (5.6)** — o topo da lista serve ao comercial?
- **Suíte `016`**, pelo motivo da seção 4.2.
- **Leitor de tela de verdade** (NVDA, VoiceOver): a semântica foi conferida pelo axe e pela árvore da página, não
  ouvida.

---

## Conclusão

A lista de ligação faz o que o PRD pede. Ela entrega quem teve sinal real, na ordem certa, com o mesmo conteúdo
no resumo, na planilha, no painel e no banco. Só grava depois de um "sim", nunca publica, e o painel é acessível
nos dois temas, no celular e pelo teclado. Nenhum dos bugs muda quem entra na lista nem a ordem dela.

O QA não aprova a publicação da 0.6.0 enquanto três coisas não se resolverem:

1. **BUG-01** — o dono escolhe entre a `020` com a trava "mesma empresa" e voltar os dois textos ao que o banco
   faz. Os dois caminhos fecham o bug; o que não pode é texto e banco dizerem coisas diferentes.
2. **BUG-02** — corrigir o bloco 3 e rodá-lo do arquivo. É a única cobertura automática de notas, Brasil,
   mercado ambíguo e novo/antigo, porque a fila real não tem nenhum desses casos.
3. **Fechar a tarefa 6.0** — status, `tasks.md` e a decisão do M1.

Os três bugs Baixa (BUG-03 a 05) são de texto e de artefato de teste, e cabem no mesmo passe. Depois deles,
basta rodar de novo o bloco 3 do arquivo, `03_testes/` e uma rodada da skill para aprovar.
