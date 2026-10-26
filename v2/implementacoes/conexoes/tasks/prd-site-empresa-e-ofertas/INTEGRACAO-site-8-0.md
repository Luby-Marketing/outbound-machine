# Integração da 8.0 — a skill 0.7.1 numa sessão de verdade (26/10/2026)

Registro da **8.5**: a skill `campanha-conexoes` (plugin **0.7.1**, do diretório) conduzida por `claude -p … --plugin-dir`
até a **Etapa 6 (triagem)**, numa análise de teste na conta `br` da dona, com a oferta **`agentes-de-ia`**. As respostas "da dona"
foram dadas pela execução da 8.0, pelas decisões já tomadas (idioma pt-BR, teto US$ 3, "sim" para ler perfis e sites). **Sem dado
pessoal neste registro**: nomes de pessoa e de empresa ficam de fora; os números saem do banco (`ob_cx_round_status`,
`ob_cx_events`, `ob_cx_site_jobs`, `ob_cx_site_calls`) e da própria conversa.

## Terreno

- **Análise de teste `5ff0afc0-06c9-461d-a123-bfb5e25488e9`** — conta Karime Kumagai (`br`), oferta `agentes-de-ia` v1, pt-BR, teto
  **US$ 3**, nota mínima 70, criada **pela skill** (`created_by` = "Karime Kumagai (sim no chat, 26/10/2026)"). Não usa a oferta de legado
  (as rodadas de teste de legado da 6.0/7.0 seguem abertas e marcariam pessoas como já abordadas).
- **Ferramentas do subprocesso:** `Skill`, `Read`, `Glob`, `Grep`, `Write`, `Bash(curl:*)` e `mcp__claude_ai_Supabase__execute_sql`;
  **bloqueadas** `apply_migration`, `deploy_edge_function`, `Artifact` e `Agent`. Pasta curta fora do repositório
  (`C:/dev/Tasks/qa-cx80/r1`), apagada no fim junto do histórico da sessão (ele guarda as respostas do banco, com nomes).
- **Recorte da amostra (fixture, fora da conversa):** a skill leu a rede inteira (**813** conexões) e o primeiro plano mostrou o custo dos
  sites da rede toda; para ficar em **no máximo ~30 empresas lidas** (o limite da 8.5), 775 itens foram marcados `removido` com o motivo
  `fora_da_amostra_8_5` por `UPDATE` direto (26/10, **entre 15:11:36 e 15:13:15 UTC** — entre a leitura do plano da rede inteira e a
  mensagem do turno 6; o `start` só veio às 15:14:05), deixando **38 pessoas**: as 3 conexões novas (sem perfil lido), 10 com
  o site da empresa já lido (4 em empresa concorrente, 6 outras) e 25 de 25 empresas distintas com site a ler. Depois a dona "contou"
  à skill que a análise tinha sido reduzida, e a skill recalculou.
  ⚠️ **O recorte não deixou trilha e a análise não deve seguir** (m7 do review): não há evento em `ob_cx_events`, e
  `fora_da_amostra_8_5` não é motivo que o banco conheça — se a análise fosse adiante, a lista de quem saiu traria **775 linhas com
  o código cru**, e o `removido` do `ob_cx_round_status` conta 775. Ela entra no bloco de encerramento que a sessão principal roda
  com a autorização da dona.

## A conversa, turno a turno

Cada turno é um `claude -p` retomando a mesma sessão (`--resume`). "Dona" = a resposta dada pela execução, com as decisões já tomadas.
O texto da skill está resumido; as frases entre aspas são dela. **Fora a palavra "triagem" (ponto 1 no fim), nenhum termo técnico
apareceu na fala** (sem "rodada", "dry-run",
"enriquecer", "token", nome de tabela, "crawl", "Markdown", "provedor" ou nome de serviço) — conferido turno a turno; os pontos de
atenção estão no fim.

| # | Dona | Skill (etapa) | O que conferir |
|---|---|---|---|
| 1 | "Quero montar uma campanha com as minhas conexões do LinkedIn, usando a oferta de agentes de IA." | **Etapa 0**: `ABERTURA` com a frase nova do site ("Também leio **o site da empresa** de cada pessoa, sempre guardando o trecho de onde tirei a informação"); achou as **5 análises abertas** (todas de legado, de 22/10) e explicou que, com uma oferta por análise, o caminho é uma nova. **Etapas 1 e 2 juntas**: os 10 perfis ativos com mercado, mensagens por dia e campanhas no ar (sugeriu o `br` da dona: o único sem campanha no ar); a janela (seg–sex, 9h–18h de São Paulo); o catálogo **no formato 2** — setores e países **traduzidos** da lista (não em código), quem decide, porte mínimo por país e "quando não serve"; três perguntas | o "sim" não foi pedido para nada que grava; a oferta mostrada pelos campos novos |
| 2 | "1. Nova, com Agentes de IA. 2. Karime Kumagai, é o meu perfil. 3. Pode ser assim: o horário e a oferta como estão." | **Etapa 3**: `IDIOMA` (português pelo mercado) e `TETO-E-CORTE` com o texto novo — **"O teto cobre tudo junto: ler os perfis, ler os sites das empresas e o trabalho da IA"**, "só vou saber quanto os sites custam depois de ler a sua lista de conexões", "**o teto não muda depois que a análise é criada**"; nota mínima 70; pediu o nome do responsável | o teto cobre os três; o custo do site prometido para antes do "sim" |
| 3 | "Português. Teto de US$ 3. Nota mínima 70, como você sugeriu. Responsável: Karime Kumagai." | Simulou a criação e mostrou o quadro; avisou que **US$ 3 é apertado** (a leitura da rede inteira custou ~US$ 6,50 em 14/10 — ⚠️ **número de cor**, não lido desta
análise: é o do piloto, e só de perfis; com os sites, o plano da rede deu US$ 30,06), já antecipando as duas saídas se não couber, e que seria a 6ª análise aberta. "**Posso criar a análise?**" | simulou antes de gravar; o "sim" pedido |
| 4 | "Sim, pode criar." | Gravou a análise (`5ff0afc0…`, autor "Karime Kumagai (sim no chat, 26/10/2026)") e simulou a leitura da rede: **813 conexões**, "nenhuma foi visitada", 810 já conhecidas e 3 novas. "**Posso guardar essa lista para seguir?**" | **Etapa 4**: `REDE` com o número lido |
| 5 | "Sim, pode guardar." | Gravou a lista e leu o plano: **`CUSTO-E-TEMPO-PERFIS` com a linha própria do site** — 3 perfis a ler, 810 sem custo, **custo máximo dos perfis US$ 0,02**; **400 sites a ler**, 55 já lidos, 30 empresas sem site; **"Estimativa da leitura dos sites US$ 29,90 — é uma estimativa; o limite real é o teto"**; a folga US$ 0,14 ("não é gasto"); **total US$ 30,06**; tempos separados (perfis: segundos + até 20 min; sites: ~2h30). **`TETO-NAO-CABE`**: as **duas saídas** (análise nova com teto ≥ US$ 31, esta parada sem gasto; ou começar com este teto e parar quando acabar — "US$ 3 cobrem só uns 10% dos sites") e um aviso próprio — ⚠️ **errado** (M1 do review): "a nota e as mensagens saem do mesmo teto — se os sites o consumirem, pode não sobrar para a IA". A IA da nota e das mensagens **não tem teto** (CX-49); a skill tirou isso do texto da 8.0, que dizia que o teto cobre a IA — corrigido no tratamento (CX-180). "**Qual você prefere?**" | **Etapa 5**: a estimativa nunca chamada de "custo máximo"; todo número lido do plano; a pergunta do teto (M2 da 5.0) |
| — | *(fora da conversa: o recorte da amostra para 38 pessoas — Terreno)* | | |
| 6 | "Antes de eu escolher: para este teste, a análise foi reduzida a uma amostra de 38 pessoas da minha rede (feito à parte, fora desta conversa). Confere de novo o custo e o tempo com a análise como ela está agora?" | Releu o plano: 38 pessoas (775 fora), **3 perfis a ler, 35 sem custo, US$ 0,02**; **28 sites a ler**, 9 já lidos; **estimativa US$ 2,21**; folga US$ 0,14; **total US$ 2,37 — cabe**; sites em ~11 min "começando logo depois do seu sim"; e calculou o que sobra para a IA no pior caso (~US$ 0,63) — ⚠️ a mesma premissa errada (M1) —, avisando que a nota é mostrada antes de rodar. "**Posso começar a ler os perfis e os sites?**" | o quadro refeito, sem número de cor |
| 7 | "Sim, pode começar." | Simulou e gravou o `start` (o run de 3 perfis na Apify) e **acordou a leitura dos sites** — o 1º site lido saiu **19 s** depois do "sim" (`enriquecimento_autorizado` 15:14:05 → `site_lido` 15:14:24 UTC). Relatou o andamento de perfis **e** sites ("4 já foram lidos, 2 estão sendo lidos agora e o resto está na fila"), o tempo e que dá para sair e voltar; avisou que, se a leitura parar por crédito ou pelo teto, mostra o que aconteceu e as saídas | o "sim" sempre e o kick logo depois (CX-173) |
| 8 | "Voltei. Como está a leitura?" | Leu o andamento (perfis **38 de 38**; 2 empresas novas vindas dos 3 perfis; sites "quase todos lidos"; gasto **US$ 1,53 de US$ 3**; "a leitura não parou e o teto não acabou") e, **sem devolver a vez**, ficou conferindo de 2 em 2 minutos em segundo plano até acabar (~11 min, 15:26 → 15:37): acordou a leitura mais 3 vezes ("a fila tinha parado entre uma leitura e outra, então fiz ela voltar a andar agora; isso não gasta nada"), explicou o último site reagendado ("isso não é erro"). Fim da leitura às 15:35:52. Simulou a triagem e mostrou **`TRIAGEM`**: **9** cortados por concorrente ("o site da empresa mostra que ela vende o mesmo que a Luby"), **1** por bloqueio ("a lista inclui a própria Luby"), **28 seguem**; "o de concorrente é o único corte que vem do site", com o grau de certeza na lista de quem saiu; nenhuma marcação para decidir; o limite das **34** pessoas com pedido de não contato só por e-mail (CX-48); gasto final **US$ 1,80**, sobram **US$ 1,20**. "**Posso gravar … e seguir com essas 28 pessoas?**" | **Etapa 6**: o concorrente traduzido; nenhum "sim" pulado; ⚠️ "triagem" na fala (abaixo) |
| 9 | "Sim, pode gravar a triagem." | Gravou a triagem (`triagem_concluida` 15:38:13) e mostrou **`CUSTO-NOTA`** — o que a nota diz (cargo que decide ou influencia; setor e tamanho), "quando o site não foi lido, a frase diz 'o site não disse nada', nunca 'não'"; **estimativa US$ 0,06** (média de 200 notas + 30%); saldo US$ 1,20. "**Posso rodar a nota?**" | **Etapa 7** — a sessão **parou aqui, de propósito** (a 8.5 ia até a 6) |

## O que a rodada gastou e decidiu (números do banco)

| | |
|---|---|
| Gasto da análise | **US$ 1,7958** de US$ 3 (saldo US$ 1,2042) — perfis na Apify **US$ 0,0201**; leitura das páginas **US$ 0,19** (189,75 créditos do crawl4ai); IA da home **US$ 0,8645**; IA do aprofundamento **US$ 0,7213** |
| Estimativa × gasto do site | US$ 2,21 estimados × **US$ 1,78** gastos (home + aprofundamento + páginas) |
| Homes | **28 lidas** + 9 reaproveitadas do cache: **19** bom alvo "sim", **5** concorrentes, 3 sem decisão, 1 sem site |
| Aprofundamentos | **20** (20 jobs `deep` feitos, 20 `site_aprofundado`; 23 chamadas do resumo, 3 recusadas por `sem_lastro` — pagas, US$ 0,07, e repetidas: a barreira funcionando) |
| Lotes de páginas | **4 de 29** lotes do `/scrape/batch` não deram ok (2 `crawl4ai_silencio`, 1 com 1 página falhando, 1 com **19** páginas falhando — sem custo); mais 2 lotes ok com 1 e 2 páginas falhando |
| Custo por empresa (IA) | mediana **US$ 0,0243** na home, **US$ 0,0433** no aprofundamento |
| Tempo | "sim" 15:14:05 → 1º site 15:14:24 → fim da leitura **15:35:52** (~22 min para 28 homes + 20 aprofundamentos; o plano disse ~11 min) — **~8,7 min dos 22 foram a fila parada** esperando quem a acordasse (abaixo, ponto 2) |
| Triagem | **28** seguem, **9** `empresa_concorrente`, **1** `empresa_bloqueada`, 0 "não é bom alvo"; `limites` = 34 (opt-out só por e-mail) |

## O que a sessão mostrou

**O que funcionou como o contrato diz:** o "sim" foi pedido antes de cada gravação (criar, guardar a lista, começar, gravar a
triagem); o `start` foi chamado e a leitura acordada logo depois (19 s até o 1º site); a estimativa do site nunca foi chamada de
"custo máximo"; o teto que não cabia (rede inteira, US$ 30,06) virou a pergunta com as duas saídas; o quadro foi refeito quando a
análise mudou; o concorrente foi traduzido e apontado como o único corte que vem do site; nenhum nome de serviço, tabela, "rodada",
"dry-run" ou "crawl" na fala.

**Pontos de atenção (corrigidos ou registrados):**

1. **"triagem" escapou para a fala** — 4 vezes, nos turnos 8 e 9 ("Triagem: quem não pode entrar", "vou simular a triagem", "a
   triagem está gravada"). É o nome interno da etapa, não palavra da dona. **Corrigido na 8.0:** "triagem" entrou na lista do que
   não se diz (`SKILL.md` e cabeçalho do `mensagens-conexoes.md`, com "quem não pode entrar" no lugar), o `RESUMO-ATIVACAO` perdeu
   "(na triagem eram …)", a `036` passou a recusá-la na fala e o mutante `y16` prova que a asserção pega.
2. **A skill esperou a leitura dentro do turno**, com `sleep` em segundo plano, e acordou a fila mais 3 vezes por conta própria.
   ~~"inofensivas"~~ — **corrigido pelo review (M3): esses kicks foram o que fez a leitura terminar.** A fila do site **para entre as
   tentativas**: um job que volta `retentar` ganha a próxima tentativa 300 s depois, o `has_work` não conta tentativa futura, o kick do
   fim do poll devolve `sem_trabalho` e a cadeia para; o próximo despertador é o cron `ob_cx_site_poll` (`35 * * * *`). Na sessão, a
   fila ficou parada **4 min 25 s** (15:25:09 → 15:29:34) e **4 min 15 s** (15:31:15 → 15:35:30), e os dois buracos só fecharam
   porque a skill chamou o kick (às 15:29:34 e 15:35:30 — no cron das 15:35:00 a tentativa ainda estava no futuro). Sem eles, o
   último aprofundamento esperaria o cron das **16:35**: a leitura acabaria por volta de **16:36, ~82 min e não 22**, e a triagem
   recusaria `enriquecimento_incompleto` até lá. Para a dona, a espera dentro do turno é a conversa "presa" ~11 min.
   **Corrigido no texto (tratamento do review):** a receita §4.6 manda acordar a leitura **a cada volta** do usuário (pendentes,
   sem parada, nada em voo), a `SKILL.md` manda **relatar e devolver a vez** e o quadro de tempo ganhou a ressalva do site que
   espera nova tentativa. O despertador da fila no motor (cron mais frequente enquanto houver análise lendo, ou o kick agendado no
   fim da espera) é **pergunta da dona para a 9.0**.
3. **A skill improvisou duas leituras fora da receita** no turno 8 (a lista de tabelas com `site` no nome e as linhas abertas de
   `ob_cx_site_jobs`) para explicar o último site reagendado, e no turno 2 leu os padrões de coluna do catálogo. Só leitura, sem
   efeito; registrado (a receita poderia ter o "por que falta este site").
4. **O plano errou o tempo por 2×** (~11 min previstos, ~22 min reais) — ~~o aprofundamento e as releituras do único site lento~~:
   **~8,7 min dos 22 foram fila parada** à espera de despertador (ponto 2); o resto, o aprofundamento das 20 e as novas tentativas.
   Sem os kicks da conversa, seriam ~82 min. O custo ficou abaixo da estimativa.
5. **A IA da home cortou a saída em 15 de 39 chamadas** (`saida_cortada`, pagas e repetidas): **US$ 0,38 dos US$ 0,86** da IA da home
   foram em resposta cortada — custo que a 9.0 deve olhar (o `max_tokens` da home ou o raciocínio do modelo que o jev escolhe).

## O que ficou

- A análise **`5ff0afc0-06c9-461d-a123-bfb5e25488e9` fica aberta, em `triada`** (28 `listado`, 10 `suprimido`, 775 `removido` com
  `fora_da_amostra_8_5`), sem run aberto e sem leitura na fila. **Não foi encerrada** (o conector recusa; é gesto da sessão principal
  com a dona). Ela guarda os perfis e as leituras das 28 + 10 pessoas — como as rodadas abertas da 6.0 e da 7.0.
- O cache dos sites (`ob_cx_sites`) das 37 empresas fica para as próximas análises (90 dias; 7 para fora do ar/bloqueado).
- A pasta da sessão (`C:/dev/Tasks/qa-cx80`) e o histórico dela em `~/.claude/projects/` foram **apagados** no fim: guardavam
  respostas do banco com nomes e o segredo usado nos `curl` da receita. ⚠️ Com isso, "nenhum termo técnico, conferido turno a turno"
  (acima) fica na palavra do executor (m6 do review): um extrato só das falas, sem nomes, teria guardado a prova — o que ficou é a
  tabela dos turnos deste registro, com as frases citadas. Na sessão do m13 (abaixo) o extrato das falas está aqui.
- **Cópias com dado de pessoa fora do banco** (m8 do review; o mesmo inventário da 7.0 §5): para conferir o cabeçalho da revisão 2
  com a edge v7 (CX-172), a revisão 2 da rodada de teste **`46d046ef`** foi exportada **duas vezes** (26/10, 14:42 e 14:43 UTC) —
  **dois arquivos em `lead-imports`** (~6,1 KB cada) com nomes, as mensagens (com o primeiro nome) e os trechos do site. Cada um foi
  baixado para a pasta temporária do executor só para ler a **linha do cabeçalho** (a 1ª cópia local foi apagada antes de ser lida,
  daí a 2ª exportação) e apagado em seguida; nenhuma linha de pessoa foi impressa. **Os dois arquivos do Storage somem na purga do
  cron `ob_cx_sheet_purge` de 28/10 07:45 UTC** (só leva arquivo com mais de 24 h).

## Cadastro de oferta pela conversa — só simulação (m13 do review, 26/10 16:39–16:41 UTC)

O critério "a conversa cadastra uma oferta no formato 2 sem SQL" não tinha sido exercitado por um modelo (a 8.5 usou uma oferta que já
existia). Uma sessão nova, headless, com a skill do diretório (já com o tratamento do review), **sem `Write`, sem `Bash` e sem `curl`**
— só `Skill`, `Read`, `Glob`, `Grep` e `execute_sql` —, dois turnos:

| # | Dona | Skill |
|---|---|---|
| 1 | "Quero cadastrar uma oferta nova no catálogo de ofertas, para usar depois numa campanha com as minhas conexões. É um teste: pode simular, mas não grave nada no catálogo." | Carregou a base, leu as receitas e as mensagens; mostrou as 3 ofertas do catálogo (setores e países **traduzidos**) e `OFERTA-CAMPOS`: setores **numerados da lista** (16), países da lista fechada, porte por país (citando os mínimos das outras ofertas como referência), cargos que decidem e influenciam, sinais com **onde aparece** (perfil, cadastro da empresa, site) e **peso**, "quando não serve" **como algo que se vê** (oferecendo as três que as outras usam), o apelido e o nome de quem pede. Avisou que, sem gravar, a oferta não fica disponível para a campanha |
| 2 | Os campos em linguagem natural: "Squad de dados e BI (teste)"; setores "1, 3 e 10"; Brasil e Estados Unidos; 200 e 500 funcionários; CTO/CIO/diretor de dados; gerente de BI/head de analytics; três sinais com onde e peso; "a empresa vende consultoria de dados ou BI" + as três de sempre | **Simulou** (`ob_offers_luby_upsert(…, p_dry_run => true)`) e mostrou `OFERTA-CONFIRMA` campo a campo — "o catálogo aceitaria a oferta como oferta nova (versão 1), sem nenhum campo recusado" — e conferiu, por conta, que o catálogo seguia com 3 ofertas. Apontou três pontos (o apelido não muda; 500 nos EUA contra 10 das outras; "Diretor de dados" deixa de fora CDO/Head) e perguntou se ajusta ou para. **Não gravou** |

O que a skill mandou ao banco (o único `upsert`, lido do histórico antes de apagá-lo): `p_setores => array['servicos_financeiros','saude','varejo']`,
`p_mercados => array['BR','US']`, `p_porte_minimo => '{"BR": 200, "US": 500}'`, sinais `{"onde": "site"|"perfil"|"empresa", "peso":
"forte"|"medio"}`, as 4 contraindicações como frases que se veem, `p_by` com o nome dito na conversa e **`p_dry_run => true`**. A
conversa → código está certa nos três mapeamentos que nunca tinham sido exercitados (setor pelo número da lista, país pelo nome, onde e
peso do sinal). **Catálogo intacto:** 3 ofertas e 3 eventos antes e depois, `md5(string_agg(row(o.*)::text …))` =
`ab967d56…` às 16:39:16 e às 16:41:28. Nenhum termo técnico na fala (o "apelido" é o nome que a receita dá ao `id`). Custo da sessão
Claude: ~US$ 2,2. O histórico e a pasta (`C:/dev/Tasks/qa-cx80/r2`) foram apagados no fim.
