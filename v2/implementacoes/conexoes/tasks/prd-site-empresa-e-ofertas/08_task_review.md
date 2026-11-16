# Review: Task 8.0 - Skill e plugin 0.7.1, documentação e credenciais

**Revisor**: AI Code Reviewer
**Data**: 2026-10-26 (UTC)
**Arquivo da task**: 08_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 8.0 leva o site da empresa para a superfície que o time usa: a skill `campanha-conexoes` (`SKILL.md`, `receitas-conexoes.md`,
`mensagens-conexoes.md`), o plugin **0.7.1**, a RPC nova de religar a leitura parada (`054`, `ob_cx_site_retomar`), a coluna dos
trechos do site na revisão 2 (`055` + edge `ob-cx-sheet` **v7**), as suítes `035`/`036` e uma sessão real (`claude -p`) até a triagem.

**O banco, a edge e as suítes estão certos.** Tudo o que o executor registrou sobre eles confere:

- as duas migrations estão em `schema_migrations` com o md5 do disco;
- os quatro corpos são iguais aos arquivos;
- só essas quatro funções mudaram desde a `053e`, todas `ob_cx_`;
- a edge publicada é a v7 do arquivo;
- cada suíte rodou do arquivo, uma tentativa, com o md5 do disco;
- as suítes Node e os mutantes passam de novo comigo;
- o gasto da sessão bate centavo a centavo com `ob_cx_site_calls`.

Os herdados da 5.0, 6.0 e 7.0 estão quase todos cobertos: o "sim" sempre pedido, o `start` sempre chamado, o kick logo depois, religar
só com o "sim", estimativa separada de custo máximo, as colunas só de leitura (inclusive Porte e trechos) e a oferta desta análise
primeiro.

**Por que "mudanças solicitadas".** São três problemas Major, os três **de texto** (nada no banco nem na edge). Os três ficam no caminho
que a 9.0 e o time vão percorrer primeiro: a rede inteira da dona custa ~US$ 30 só de sites, e o teto padrão é US$ 15.

- **M1 — a skill diz que o teto cobre a IA da nota e das mensagens, e não cobre.** A dona decidiu "sem teto para a IA" (CX-49). Nenhuma
  RPC de nota ou de copy lê `budget_usd`. A `036/26` trava a frase falsa, e na sessão real a skill usou essa premissa para explicar as
  saídas do teto.
- **M2 — "seguir sem os sites" esconde a consequência principal.** Sem o site lido, ninguém é cortado como concorrente. É o único corte
  que vem do site, e na sessão foi o maior: 9 de 38.
- **M3 — a fila do site para entre retentativas, e só o cron de hora em hora a acorda.** Na sessão, a leitura só acabou em 22 min
  porque a skill improvisou kicks que a receita não tem. Sem eles, terminaria por volta de 16:36 (~82 min). O registro chama esses kicks
  de "a mais, inofensivos" e atribui o tempo dobrado a outra causa.

Ainda falta: o commit, o push e o PR da 0.7.1. Hoje está tudo só no checkout, e o `INDEX.md` mistura as linhas da 8.0 com as de outra
frente (m9).

### Reconferido no banco, na edge, nos logs e no disco (só leitura; 26/10, ~15:55–16:30 UTC; nenhuma chamada paga)

- **Migrations = arquivos.** Comparei `md5(array_to_string(statements, E'\n'))` com o `md5sum` do disco, sem CR:

  | Migration | Versão (UTC) | md5 | Bytes | Arquivo |
  |---|---|---|---|---|
  | `ob_cx_site_v8a_retomar` | 14:25:16 | `0012c107…` | 8.011 | `054` (igual ao commit `1a31645`) |
  | `ob_cx_planilha_site_v2a_trechos` | 14:32:10 | `a73156aa…` | 11.917 | `055` |

  Depois da `053e` entraram só duas migrations de outras frentes (`li_enriquecimento_drop` e `outbound_events_message_read`, 23/10).
- **Corpos = arquivos.** Comparei `md5(prosrc)` com o corpo `$$…$$` extraído dos arquivos:

  | Função | md5 | Arquivo |
  |---|---|---|
  | `ob_cx_site_retomar` | `1a188250…` | `054` |
  | `ob_cx_tem_pessoa` | `0e063802…` | `055` |
  | `ob_cx_site_trechos_celula` | `c92b2123…` | `055` |
  | `ob_cx_review_row_values` | `db181daa…` | `055` |

  Pelo `xmin`, em qualquer schema, só essas quatro mudaram. Seguem iguais:
  - os dois applies: `70e48a8b…` e `ad788418…`;
  - as duas `*_review_rows`: `d4337477…` e `cdd9e390…`;
  - `ob_cx_site_cancel`: `eefdfe42…`;
  - `ob_cx_site_kick`: `f6c63aa2…`;
  - `ob_tick`: `066a986c…` (a frente do motor o mudou em 21/10; não é desta tarefa).

  Assinaturas e propriedades:
  - `ob_cx_site_retomar`: `security definer`, `search_path` e `lock_timeout` fixos, `EXECUTE` só do `service_role`;
  - `ob_cx_site_cancel`: padrão `'ob-cx-site'`, até 60 caracteres;
  - `ob_cx_site_kick`: `p_secret_name DEFAULT 'LI_PUSH_SECRET'`.
- **Edge.** O `get_edge_function` devolve `ob-cx-sheet` na versão 11, ACTIVE, `verify_jwt=false`, `updated_at` 26/10 14:41:37 UTC. Li o
  conteúdo trecho a trecho e ele é o arquivo:
  - `COLUNA_TRECHOS` e `CHAVES_SO_LEITURA` com `porte` e `trechos_site`;
  - `colunasRevisao2` com os trechos antes das mensagens.

  O md5 do disco é `f2814117…` (34.795 B). As duas exportações reais saíram às 14:42 e 14:43, um minuto depois do deploy.
- **Suítes do arquivo** (`query_logs`, `%PLACAR%` e `%ARQUIVO md5%`, 26/10). Uma tentativa cada, e o md5 de cada uma é o `md5sum` de
  agora:

  | Suíte | Hora (UTC) | md5 | Placar |
  |---|---|---|---|
  | `054` | 14:26 | `ad693ac7…` (19.487 B) | **11/11** |
  | `055` | 14:36 | `168de9f0…` (18.648 B) | **7/7** |
  | `018` | 14:49 | `8636ff7c…` (90.399 B) | **35/35** |
  | `025` | 14:53 | `38162181…` (58.350 B) | **35/35** |
  | `006` | 15:18 | `a01cdab4…` (10.725 B) | **12/12** |
  | `035` | 15:43 | `d1a0f2f7…` (40.842 B) | **20/20** |

- **Node, rodado por mim** (Node 24.19):

  | Suíte | Placar | Mutantes |
  |---|---|---|
  | `036` | **30/30** | **43/43** |
  | `021` | 26/26 | 36/36 |
  | `028` | 15/15 | 23/23 |
  | `020` | 45/45 | 58/58 |
  | `027` | 43/43 | 70/70 |

  Os md5 dos seis arquivos `036`/`021`/`028` são os do README. Os mutantes da `036` gravam o texto mutado em arquivo temporário: nenhum
  arquivo do repositório é reescrito.
- **Worktree do HEAD só com os arquivos da 8.0** (sem `CLAUDE.md` da raiz, `contrato-motor.md` e `motor/*`):
  - a `036` dá **29/30**: o caso 22 cai sem o `INDEX.md` da árvore;
  - com o `INDEX.md` da árvore, dá 30/30;
  - a `021` e a `028` passam.

  Ver m9.
- **A sessão contra o banco** (análise `5ff0afc0`):
  - eventos: `rodada_criada` 15:10:29, `rede_listada` 15:11:30, `enriquecimento_autorizado` 15:14:05, `triagem_concluida` 15:38:13;
  - itens: 28 `listado`, 9 `empresa_concorrente` (todos com confiança **alta**), 1 `empresa_bloqueada` e 775 `removido`/`fora_da_amostra_8_5`;
  - gasto US$ 1,7958, que bate com as chamadas:

    | Parte | Custo | Observação |
    |---|---|---|
    | Páginas (`crawl4ai_batch` + `crawl4ai_scrape`) | US$ 0,1615 + 0,0284 | |
    | IA da home | US$ 0,8645 | 15 de 39 chamadas `saida_cortada`, US$ 0,3805 |
    | IA do aprofundamento | US$ 0,7213 | 23 chamadas, 3 `sem_lastro` |
    | Apify | US$ 0,0201 | |

  - 1º site 19 s depois do "sim" (job das 15:14:24).
- **A fila do site minuto a minuto.** Cruzei os polls de `net._http_response` (campos `kick`/`reinvocar`), os `function_logs` (`ob-cx-site:
  poll`), o `cron.job_run_details` e os `ob_cx_site_jobs`. É a base do M3.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `054_ob_cx_site_retomar.sql` + `.test.sql` (11/11) | ✅ OK | 0 (m2 é do bloco que traduz) |
| `055_ob_cx_revisao2_trechos.sql` + `.test.sql` (7/7) | ✅ OK | 0 |
| `edge-functions/ob-cx-sheet/index.ts` (v7 = versão 11) | ✅ OK | 1 (m10: republicada numa tarefa de plugin sem a exceção escrita) |
| `skills/campanha-conexoes/SKILL.md` | ⚠️ Problemas | 4 (M1, M3, m5, m13) |
| `references/receitas-conexoes.md` | ⚠️ Problemas | 5 (M1, M2, M3, m1, m3) |
| `references/mensagens-conexoes.md` | ⚠️ Problemas | 6 (M1, M2, M3, m1, m2, m3, m5) |
| `commands/gerar-campanha-conexoes.md` (não tocado) | ⚠️ Problemas | 1 (m5: sem o site, e "triagem" como etapa) |
| `036_ob_cx_skill.unit.test.mjs` + mutantes (30/30, 43/43) | ⚠️ Problemas | 1 (M1: o caso 26 trava a frase falsa) |
| `035_ob_cx_receitas.test.sql` (20/20) | ⚠️ Problemas | 1 (m12: toma a linha global do worker) |
| `018`/`025`/`021`/`028` (ajustadas) | ✅ OK | 0 |
| `INTEGRACAO-site-8-0.md` | ⚠️ Problemas | 4 (M3, m6, m7, m8) |
| `.claude-plugin/plugin.json`, `README.md` do plugin, `plugins/CLAUDE.md`, `v2/README.md` | ✅ OK | 0 (a ressalva está lá) |
| `CREDENCIAIS.md` | ✅ OK | 0 (sem segredo; o aviso de que a chave contrata plano) |
| `INDEX.md`, `conexoes/README.md`, `conexoes/CLAUDE.md`, `08_task.md` | ⚠️ Problemas | 3 (M3 na CX-179; m9; m11) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado:

- nada é enviado;
- nenhuma função fora do prefixo `ob_cx_` mudou;
- a única viva (`ob_cx_review_row_values`) tem guarda e prova reversa;
- nenhum segredo está em arquivo;
- todas as suítes passam do arquivo.

### 🟡 Problemas Major

**M1. "O teto cobre a IA (nota e mensagens)" é falso: a dona decidiu "sem teto para a IA" (CX-49), e a skill agora usa essa premissa
falsa na decisão do teto. A suíte trava a frase errada.**

Onde está:

- `receitas-conexoes.md:232`: "**O teto é um só para a análise inteira: os perfis, os sites das empresas e a IA** (nota e mensagens)";
- `mensagens-conexoes.md:120` (`TETO-E-CORTE`): "ler os perfis, ler o site das empresas e a IA, tudo junto";
- `SKILL.md:64` e `:100`: "O teto cobre perfis, sites e IA juntos".

O que o motor faz:

- a `ob-cx-ai` diz, na linha 26: "SEM TETO PROPRIO PARA A IA (decisao da dona, 5.1 / CX-49): o custo de cada chamada entra em spent_usd …
  mas nao barra";
- o README registra a decisão (b) na linha 154 ("sem teto para a IA");
- conferi no banco: nenhuma de `ob_cx_score_claim`, `ob_cx_score_apply`, `ob_cx_copy_start`, `ob_cx_copy_claim` e `ob_cx_copy_apply`
  lê `budget_usd`.

O teto barra a leitura dos perfis (o `start`) e a dos sites, com a IA da home e do aprofundamento dentro. Ele não barra a nota, o
juiz, o cartão de voz nem as mensagens.

Na sessão real (turnos 5 e 6), a skill avisou que "a nota e as mensagens saem do mesmo teto — se os sites o consumirem, pode não sobrar
para a IA". Também calculou "o que sobra para a IA no pior caso (~US$ 0,63)". É uma tela de consentimento explicando errado o que o
dinheiro garante, nos dois sentidos:

- a dona pode achar que o gasto total não passa do teto, e a IA pode passar;
- ou pode escolher um teto maior "para sobrar para a nota".

A `036/26` (linha 536) exige a frase falsa (`/teto é um só … a IA/`): corrigir o texto reprova a suíte. É a lição do review da 0.5.0
(número ou afirmação travados no literal). A 0.7.0 já dizia "(ler os perfis e a IA juntos)". O erro é herdado, mas a 8.0 o tornou
explícito ("nota e mensagens") e o pôs no centro da pergunta do teto.

O requisito da tarefa ("o teto cobre perfis, site e IA") se lê, pelo contrato, como a IA **do site**.

**Correção.** No `TETO-E-CORTE`, na receita §2 e nas duas linhas da `SKILL.md`, algo como:

> o teto limita a leitura dos perfis e dos sites (inclusive a IA que lê os sites); a nota e as mensagens não param no teto — o custo de
> cada uma aparece antes (`CUSTO-NOTA`, `COPY-PARAMETROS`) e entra no gasto da análise.

Depois:

- a `036/26` passa a exigir essa frase e a recusar "a IA (nota e mensagens)" no teto, com um mutante;
- tirar do `TETO-NAO-CABE` qualquer conta de "o que sobra para a IA".

Se a dona quiser a IA sob o teto, é mudança de motor (claims da nota e da copy), não de texto. Isso vai para a lista de perguntas dela.

**M2. "Seguir sem os sites" esconde a consequência que mais pesa: sem o site lido, a empresa não é conferida como concorrente. É o único
corte que vem do site, e na sessão foi o maior.**

O corte de concorrente da triagem (`ob_cx_screen`, CTE `cc`) exige `ob_cx_sites` com leitura válida e `concorrente = sim`. Empresa sem
leitura passa direto para a nota, com a coluna "Concorrente (pelo site)" vazia ("não dá para saber"). Os blocos que oferecem seguir sem
os sites dizem só:

- `TETO-NAO-CABE`, `mensagens-conexoes.md:168-170`: "as pessoas dessas empresas ficam só com o que o LinkedIn mostra";
- `SITE-TETO`, `:188-189`: "a nota e a mensagem sem o site delas";
- receita §4, passos 2 e 7, `:272-278` e `:312-321`.

Por que isso pesa:

- **Na sessão**, o concorrente cortou 9 de 38 pessoas (24%), todas com confiança alta.
- **Na saída "começar com este teto"** com US$ 3 para 400 sites (~10%, conta da própria skill), ~90% das empresas ficariam sem a checagem.
  Quem trabalha em concorrente só sairia se o dono notasse na planilha.
- **A 9.0 vai cair aqui**: rede inteira ~US$ 30 de sites contra o teto padrão de US$ 15.
- **Falta o padrão sugerido.** A decisão aparece sem default na tabela da `SKILL.md:65` ("análise nova com teto maior × seguir até o
  teto…"), e a regra da base (`como-falar-com-usuario.md:12-13`) pede valor concreto, padrão e pergunta.

**Correção:**

- Nos dois blocos e na receita, uma frase como "sem o site, eu não consigo ver se a empresa é concorrente da Luby: quem trabalha num
  concorrente só sai se você tirar na planilha (a coluna Concorrente fica vazia)".
- Um padrão sugerido. Por exemplo: análise nova com teto maior, quando o dono quer o corte; seguir sem os sites, quando a rede é pequena
  e ele revisa linha a linha.
- Uma asserção na `036`, com um mutante, para a frase do concorrente nos dois blocos.

**M3. A fila do site para entre retentativas, e só o cron de hora em hora a acorda. A sessão terminou em 22 min porque a skill improvisou
kicks que a receita não manda dar. O registro diz que eles eram "a mais, inofensivos" e põe o tempo dobrado em outra causa.**

O mecanismo:

- um job que volta `retentar` ganha `proxima_em = now() + 300 s` (`ob_cx_site_parametros.recuo_s`);
- o `ob_cx_site_has_work` não conta job com tentativa futura;
- o kick do fim do poll devolve `sem_trabalho` e a cadeia para;
- o próximo despertador é o cron `ob_cx_site_poll` (`35 * * * *`).

O que os logs mostram. O `created` do `net._http_response` é o início do poll, conferido pelo `ms` e pelo `function_logs`:

| Poll (início → fim) | `kick` no fim | O que havia pendente | Quem chamou o seguinte |
|---|---|---|---|
| 15:24:28 → 15:25:09 | **`sem_trabalho`** | 3 aprofundamentos com nova tentativa marcada | — **4 min 25 s parada** |
| 15:29:34 → 15:30:21 | `chamado` | (+2 homes das empresas novas, criadas pela claim às 15:29:34) | **a skill**: kick 8 s depois de ler o plano (15:29:25); não há cron nesse minuto |
| 15:30:21 → 15:31:15 | **`sem_trabalho`** | 1 aprofundamento | — **4 min 15 s parada** |
| (cron 15:35:00) | — | a tentativa ainda no futuro: o kick do cron não chamou a edge (nenhum poll começou 15:35:0x) | — |
| 15:35:30 → 15:35:52 | `sem_trabalho` | nada (fim da leitura) | **a skill** (o 3º kick) |

Sem os kicks improvisados:

- o primeiro buraco só fecharia no cron das 15:35;
- o último aprofundamento esperaria o cron das **16:35**;
- a leitura terminaria por volta de **16:36, ~82 min e não 22**;
- a triagem recusaria `enriquecimento_incompleto` até lá.

O registro diz outra coisa:

- `INTEGRACAO-site-8-0.md:70` (ponto 2): "mais 3 chamadas ao kick (inofensivas …)";
- `:76` (ponto 4): o 2× veio de "o aprofundamento das 19 e as releituras do único site lento". Na verdade ~8,7 min dos 22 foram fila
  parada à espera de despertador;
- a CX-179 repete o "inofensivo".

A receita não tem o gesto que fez a sessão andar:

- `receitas-conexoes.md:296-298` (§4.6 "Acompanhar") só manda reler o plano;
- `SKILL.md:117` diz "A leitura termina sozinha";
- `mensagens-conexoes.md:155` promete "{tempo_sites} — a leitura começa logo depois do seu 'sim'". Também não vale quando o kick devolve
  `worker_em_voo`: a leitura começa depois da de outra análise.

O que está em jogo: o dono sai, volta e encontra "falta 1 site", sem nada andando, por até uma hora a cada nova tentativa. É o tempo
mostrado na tela de consentimento e é a promessa "pode sair e voltar".

**Correção (texto, nesta tarefa):**

- Na §4.6: "ao reler o plano com `site.pendencia.pendentes > 0`, sem parada e sem nada `em_voo` em `site.fila`, acorde a leitura
  (`select public.ob_cx_site_kick()` — idempotente, não gasta); `sem_trabalho` com pendentes = uma empresa vai ser tentada de novo em
  alguns minutos".
- Na `SKILL.md`: "relate e devolva a vez — nunca espere dentro da conversa". É a dívida que o executor já registrou, e ela custa uma
  linha.
- No quadro, o tempo dos sites com a ressalva "uma empresa que precisa ser tentada de novo pode esperar até
  {site.mais_espera_do_cron_ate_min} min" e "começa logo depois do seu 'sim'" só quando o kick volta `chamado`.
- Corrigir os pontos 2 e 4 do `INTEGRACAO-site-8-0.md` e a CX-179.

**Para a 9.0 (decisão da dona, motor):** acordar a fila na hora da próxima tentativa. Por exemplo, o cron do site mais frequente
enquanto houver análise em leitura, ou o kick que agenda a si mesmo. Hoje isso depende da conversa.

### 🟢 Problemas Minor

**m1. `SITE-TETO` sugere "US$ {teto_sugerido}" sem fórmula, e a saída (b) deixa a análise velha aberta com a leitura pendente.**

A receita só dá a conta para o `TETO-NAO-CABE` (`:273-274`: gasto + `total_pior_caso_usd`, arredondado). Para o `SITE-TETO` (§4.7), o
número sairia de cor.

Na saída (b), a análise velha fica em `enriquecendo` com jobs `pendente` sem saldo. Isso não gasta nada: o `has_work` ignora job sem
saldo depois do aviso. Mas ela reaparece no `RETOMAR`.

**Correção:**

- a fórmula: gasto + estimativa dos sites que faltam + folga, arredondado para cima;
- na (b), o `ob_cx_site_cancel` da velha com o "sim", ou dizer que ela fica aberta.

**m2. `SITE-PAROU` não tem frase para o motivo genérico.**

Com o motivo genérico `configuracao`, o `ob_cx_site_retomar` devolve `servico` e `causa` nulos (`054:98-102`, CX-171). O bloco
(`mensagens-conexoes.md:176-177`) só sabe montar "{o serviço que lê os sites / o serviço de IA} {ficou sem crédito / …}".

**Correção:** um fallback, por exemplo "um serviço que a leitura usa parou de atender".

**m3. `TRIAGEM` não diz que o corte de concorrente não volta.**

O bloco diz que os nomes estão "na lista de quem ficou de fora, com a confiança da leitura" (`:203-205`). Mas suprimido não volta pela
planilha (`receitas-conexoes.md:418`). O piso de confiança do corte segue como decisão aberta da dona. Quem discordar de um "confiança
baixa" não tem caminho (na sessão, os 9 eram "alta").

**Correção:** uma frase ("esse corte não volta pela planilha; se discordar de algum, me diga") e a pergunta do piso na lista da dona.

**m4. `copy_sem_lastro`: o herdado do review da 6.0 ficou pela metade, e a pergunta não foi registrada.**

O herdado pedia: "pergunta se o dono escreve ou tira a pessoa". A skill só oferece "fora da campanha — fale direto pelo LinkedIn". O banco
recusa a linha (`fora_da_rodada`). O README registra a dívida como "decisão da dona", mas a pergunta não entrou na lista dela
(`tasks.md`, decisões) nem na `09_task.md` (hoje `13_task.md`).

**Correção:** registrar a pergunta. Aceitar o texto do dono para quem a IA não escreveu é mudar `ob_cx_apply_copy_review` (viva, CX-59).

**m5. "triagem" continua sendo o nome da etapa em tudo o que o modelo lê.**

Onde aparece:

- o fluxo da `SKILL.md:19`;
- o título "### Etapa 6 — Triagem" (`:122`);
- o bloco `` ## `TRIAGEM` `` (`mensagens-conexoes.md:195`);
- o comando `commands/gerar-campanha-conexoes.md:7`, que também ficou **sem o site** ("ler os perfis (custo e tempo antes) → triagem").

Na sessão, a skill escreveu "Triagem: quem não pode entrar", que é o título do bloco virando fala. A `036/17` só olha as linhas `>`.

**Correção:**

- renomear a etapa e o bloco (por exemplo `QUEM-NAO-ENTRA`, mantendo "triagem" só nas receitas);
- pôr o site no comando;
- uma asserção que leia o comando.

**m6. O registro da sessão tem imprecisões.**

- **Horário do recorte** (`INTEGRACAO-site-8-0.md:19`): diz "~15:17 UTC", o que é impossível. O `start` foi às 15:14:05, e as leituras do
  plano às 15:11:36 (rede inteira) e 15:13:24 (amostra) cercam o recorte.
- **Aprofundamentos** (`:51`): diz "19". O banco tem **20** jobs `deep` feitos e 20 `site_aprofundado` (23 chamadas do resumo, 3
  `sem_lastro`).
- **Lotes do crawl4ai**: 4 de 29 não deram ok (um com 19 páginas falhando, um `crawl4ai_silencio`), e o registro não diz.
- **Número que não veio da leitura**: no turno 3, a skill citou "~US$ 6,50 em 14/10". Não é leitura desta análise (e é só de perfis: com
  os sites, a rede deu US$ 30,06). Fere a regra "nenhum número de cor", e o registro não aponta.
- **Sem evidência guardada**: "nenhum termo técnico, conferido turno a turno" fica só na palavra do executor. Apagar o histórico foi
  certo, porque ele tinha nomes e o segredo dos `curl`. Mas um extrato só das falas, sem nomes, teria guardado a prova.

**m7. O recorte por `UPDATE` não deixou trilha e usa um motivo que o banco não conhece.**

- Não há evento em `ob_cx_events`.
- `fora_da_amostra_8_5` não é motivo do banco.
- Se a análise seguir, a lista de quem saiu (a `ob_cx_review_rows` com `lista = fora` inclui `removido`) traria **775 linhas com o código
  cru**.
- O `ob_cx_round_status.removido` também conta 775.

**Correção:** encerrar a análise, que é gesto da dona e já está registrado. No `INTEGRACAO`, dizer que o recorte não tem evento e que a
análise não deve seguir.

**m8. LGPD: duas planilhas com dado de pessoa ficam no Storage sem inventário.**

São duas exportações da revisão 2 da `46d046ef` em `lead-imports` (14:42 e 14:43 UTC; 6,1 KB cada), com nomes, mensagens (com o primeiro
nome) e trechos. O cron `ob_cx_sheet_purge` (07:45, só arquivos com mais de 24 h) as leva em **28/10 07:45**, ~41 h depois.

O `INTEGRACAO-site-8-0.md` não as inventaria (o m5 da 7.0 pediu esse inventário). Também não diz se o "cabeçalho conferido numa
exportação real" (CX-172) baixou o arquivo, o que criaria cópia local ou no transcrito.

**Correção:** uma linha no `INTEGRACAO` com as duas cópias e quando cada uma some.

**m9. Fechamento e rastreio.**

- **(a) `INDEX.md` misturado.** O arquivo mistura as linhas da 8.0 (192, 353, 366–367) com as da frente do motor (23, 155, 198–199). A
  `036/22` depende das linhas da 8.0, e a worktree acima provou isso. O commit da 8.0 precisa de `git add -p` no `INDEX.md`, ou de
  combinar com a outra frente.
- **(b) Decisão 16 sem registro.** O push, o PR da 0.7.1 e o merge autorizado pela dona (`tasks.md`, decisão 16) não aparecem como
  pendentes na `08_task.md`.
- **(c) Sem herança para a 9.0.** A `09_task.md` (hoje `13_task.md`) não ganhou "Herdado da 8.0".
- **(d) A 054 em commit alheio.** A `054` entrou no commit `1a31645` ("5.0–7.0") antes de aplicada. O arquivo é igual ao aplicado; o
  commit da 8.0 deve dizer isso.

**m10. A edge foi republicada sem a exceção escrita.**

A `ob-cx-sheet` v7 foi republicada numa tarefa de skill e plugin, e a regra literal de `plugins/CLAUDE.md` diz: "Nenhuma edge function é
republicada por trabalho de plugin". O motivo é bom: o herdado da 6.0 não tinha onde mostrar o trecho. Está provado (`055` 7/7, `028`
15/15, publicada = arquivo). Mas a `08_task.md` trata a v7 como parte normal do herdado, sem marcá-la como exceção.

**Correção:** uma linha de desvio na `08_task.md` (ou nas decisões da `tasks.md`).

**m11. O "sim" que autoriza os perfis e os sites não guarda o nome de quem disse.**

O evento `enriquecimento_autorizado` leva `ob-cx-enrich`: a edge passa um `ACTOR` fixo, e o corpo do `start` não tem autor. Religar, ao
contrário, exige o nome (`autor_obrigatorio`). Isso vem da 3.0, mas desde a CX-137 esse evento **é** a autorização da leitura dos sites.

**Correção:** registrar como dívida, ou um campo `autor` no `start` (edge viva; 9.0 ou dona).

**m12. A 035 trava a linha global do worker da leitura do site.**

A suíte faz `update ob_cx_site_worker … where id = 1` e segura a linha por ~20 s. Rodada com uma leitura real em andamento, ela trava a
claim e o release da edge viva.

**Correção:** abortar a suíte com uma mensagem se `lease_ate > now()` antes de tomar a linha.

**m13. Um critério de sucesso não foi exercitado numa conversa.**

O critério é: "A conversa cadastra uma oferta no formato 2 sem SQL". A sessão usou a oferta que já existia. A `035` executa o bloco do
upsert com os valores da suíte. O mapeamento da conversa para os códigos (setor, país, onde e peso do sinal) nunca foi exercitado por um
modelo.

**Correção:** um turno headless de cadastro, só em simulação (`p_dry_run => true`, nada gravado, sem custo). Ou passar o item para a 9.0
de forma explícita.

## ✅ Destaques Positivos

- **A RPC de religar é cuidadosa.**
  - Não religa a parada pelo teto: o `site_retomado` apagaria o aviso, e a claim avisaria de novo sem nada andar.
  - É idempotente (`nada_a_retomar`) e só religa uma leitura que teve o "sim" (`leitura_nao_autorizada`).
  - Exige o autor.
  - Trava a rodada com `FOR NO KEY UPDATE`, sem ciclo com a ordem job → rodada.
  - Grava só códigos e contadores no evento.
  - `EXECUTE` só do `service_role`.
  - A suíte cobre os 10 motivos de configuração e a parada que volta depois da retomada.
- **Os trechos do site ao lado da mensagem**, o portão humano do lastro que a 6.0 pediu:
  - calculados uma vez por empresa e só com a rodada em `copy`/`revisao2`;
  - sem nome de pessoa, com a mesma regra da `ob-cx-ai` provada nos 24 casos nas duas suítes;
  - só de leitura na volta;
  - custo medido, 1,72 ms por empresa.
- **Banco e edge iguais aos arquivos.**
  - Migrations, corpos e edge batem.
  - Só quatro funções `ob_cx_` mudaram.
  - A viva (`ob_cx_review_row_values`) tem guarda e prova reversa.
  - O `ob_tick` não foi tocado.
- **Suítes do arquivo, uma tentativa cada, com md5 do disco no log.** Nos mutantes da `036`, o texto mutado vai para um arquivo temporário
  e nenhum arquivo do repositório é reescrito: aprendeu com a outra frente no mesmo checkout.
- **Os herdados da 5.0, 6.0 e 7.0 viraram texto e teste.**
  - O "sim" sempre e o `start` sempre (a `036/24` e o mutante `y01` impedem a volta do "§5 direto").
  - O kick depois do `start`.
  - A estimativa nunca chamada de "custo máximo" (`y04`).
  - O limite que não soma o site.
  - `completo` lido junto de `autorizado` e da pendência.
  - Porte e trechos só de leitura.
  - A oferta desta análise primeiro.
  - Nenhuma troca de prompt.
  - "O site não disse nada".
- **A sessão real foi honesta no custo e nos cortes.**
  - US$ 1,7958 bate com as chamadas.
  - Os 19 s até o 1º site batem.
  - 28/9/1 batem.
  - O desperdício da IA da home foi medido (US$ 0,38 de US$ 0,86 em respostas cortadas).
  - O "triagem" que escapou foi registrado, corrigido e virou mutante (`y16`).
- **A ressalva da entrega está onde o time lê**: no README do plugin e no `v2/README.md`, dizendo o que é "chegar ao time" (merge **e**
  `/plugin marketplace update`).
- **`CREDENCIAIS.md` sem segredo.** Diz que a chave do crawl4ai contrata plano e compra crédito, que o teto mensal vem antes do plano pago,
  e o que para quando o crédito acaba.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ (RPC nova com `dry_run` padrão true, autor obrigatório, `search_path` e `lock_timeout` fixos, ACL só `service_role`; funções puras fechadas) |
| TypeScript/Node.js | ✅ (edge: mudança pequena, testada, publicada = arquivo) |
| REST/HTTP | ✅ (o `import` só ganhou a coluna em `colunas_so_leitura`) |
| Logging | ✅ (só contadores; o evento `site_retomado` só com códigos) |
| React | — (não se aplica) |
| Testes | ⚠️ (tudo verde do arquivo; a `036/26` trava uma afirmação falsa — M1; nenhuma asserção para o concorrente na saída sem sites — M2; a `035` toma o worker global — m12) |
| UX (`como-falar-com-usuario.md`) | ⚠️ (o teto explicado errado — M1; a consequência de seguir sem os sites escondida e sem padrão sugerido — M2; o tempo prometido sem o cron — M3; "triagem" ainda como nome da etapa — m5) |
| LGPD | ⚠️ (m8: os 2 arquivos da `46d046ef` até 28/10 07:45 sem inventário) |
| Regras do repo (CLAUDE.md) | ⚠️ (só `pbvjsixlqnuzcnqahbxu`; `dry_run` antes de gravar; snapshot espelhado — mas a edge republicada por trabalho de plugin sem a exceção escrita, m10; o recorte por `UPDATE` sem trilha, m7) |

## O que dos critérios de sucesso NÃO foi cumprido

- **"`035` e `036` verdes com os mutantes"**: cumprido. Mas a `036/26` exige a frase falsa do M1.
- **"Nenhum termo técnico na fala"**: corrigido no texto depois de escapar na sessão. A fonte (o nome da etapa e o título do bloco) ficou
  (m5).
- **"A conversa cadastra uma oferta no formato 2 sem SQL"**: **não exercitado numa conversa** (m13).
- **"Mostra a linha do site com os números lidos"**: cumprido (turnos 5 e 6).
- **Subtarefa 8.5 ("até a Etapa 6")**: cumprida. Mas nenhuma das duas saídas do teto, nem o `SITE-PAROU`/`SITE-TETO`/religar, rodou numa
  conversa. A pergunta apareceu e ninguém escolheu, porque o recorte foi feito por fora.

## O que a 9.0 herda (para o Tratamento registrar na `09_task.md`, hoje `13_task.md`)

- **O caminho do teto.** A rede inteira da dona tem ~US$ 30 de sites contra o teto padrão de US$ 15, então o `TETO-NAO-CABE` é o
  primeiro caminho real. Ele deve rodar já com o M1 e o M2 corrigidos, e é a primeira vez que uma das saídas (e talvez o `SITE-TETO` e o
  `ob_cx_site_cancel`) roda numa conversa.
- **O tempo.** Medir a leitura sem kicks da conversa. Se o M3 for tratado só no texto, a skill acorda a fila ao voltar; se a dona decidir
  pelo motor, medir de novo.
- **`saida_cortada` da IA da home.** Foram 15 de 39 (38%), com US$ 0,38 de US$ 0,86 jogados fora. Na 5.0 foram 42%. Calibrar
  `MAX_TOKENS_IA`/raciocínio do roteador. Os 4 de 29 lotes do crawl4ai que não deram ok também entram nessa conta.
- **O cadastro de oferta pela conversa** (m13), se não for feito no tratamento.
- **Perguntas para a dona:**
  - a IA sob o teto ou não (M1);
  - o piso de confiança do concorrente e o "não volta" (m3);
  - o dono escrever para quem ficou `copy_sem_lastro` (m4);
  - o autor no "sim" do `start` (m11).
- **Limpeza:**
  - a análise `5ff0afc0` aberta em `triada`, com 775 `removido`/`fora_da_amostra_8_5` sem evento (m7), a encerrar;
  - os 2 arquivos da `46d046ef` no Storage até 28/10 07:45 (m8).
- **A publicação:** commit da 8.0 (com o `INDEX.md` por pedaço, m9), push, PR da 0.7.1, merge (dona) e `/plugin marketplace update`.
  Até lá, a ressalva vale: o time está na 0.7.0.

## Efeito em produção agora

- No banco, só `ob_cx_`:
  - três funções novas (`ob_cx_site_retomar`, `ob_cx_tem_pessoa`, `ob_cx_site_trechos_celula`);
  - uma viva mudada (`ob_cx_review_row_values`, `56105422…` → `db181daa…`): a chave `trechos_site`, nula fora de `copy`/`revisao2`;
  - nada do motor.
- A `ob-cx-sheet` v7 está publicada. Só a skill de conexões a chama, e nenhuma rodada real está em revisão.
- A análise de teste `5ff0afc0` está em `triada`. O cache dos sites ganhou as empresas lidas (validade de 90 dias).
- Os 2 arquivos da `46d046ef` ficam em `lead-imports` até a purga de 28/10 07:45.
- O plugin 0.7.1 existe só no checkout, sem commit. O time tem a 0.7.0, que **não** deve rodar em rede real.

## Recomendações

1. **M1:** reescrever o teto em `TETO-E-CORTE`, receita §2 e `SKILL.md:64/100` ("a nota e as mensagens não param no teto"), corrigir a
   `036/26` com um mutante, e pôr a pergunta "IA sob o teto?" na lista da dona.
2. **M2:** dizer nos dois blocos do teto e na receita que, sem o site, não há corte de concorrente, e dar o padrão sugerido. Uma asserção
   e um mutante na `036`.
3. **M3:**
   - §4.6 com o kick ao voltar (pendentes > 0, sem parada, nada em voo);
   - "relate e devolva a vez" na `SKILL.md`;
   - a ressalva do tempo no quadro;
   - corrigir os pontos 2 e 4 do `INTEGRACAO` e a CX-179.
   - O despertador da fila no motor é decisão da dona para a 9.0.
4. **m9:** commit da 8.0 com o `INDEX.md` por pedaço; registrar na `08_task.md` o que falta da decisão 16; escrever o "Herdado da 8.0"
   na `09_task.md`, hoje `13_task.md` (a seção acima).
5. **m5:** renomear a etapa e o bloco da triagem; atualizar o comando (o site e a etapa); uma asserção no comando.
6. **m1, m2, m3:** a fórmula do `teto_sugerido` no `SITE-TETO`; o fallback do `SITE-PAROU`; o "não volta" do concorrente.
7. **m6, m7, m8:** corrigir o horário do recorte e os 20 aprofundamentos no `INTEGRACAO`; registrar os lotes que falharam, o "US$ 6,50"
   de cor, o recorte sem evento e os 2 arquivos no Storage.
8. **m10, m11, m4:** a exceção da edge escrita; as dívidas do autor do `start` e do `copy_sem_lastro` com a pergunta à dona.
9. **m12, m13:** a guarda do worker na `035`; o turno de cadastro de oferta em simulação, ou passá-lo à 9.0.

## Veredito

**MUDANÇAS SOLICITADAS.** A parte de engenharia está aprovada, e tudo está provado do arquivo e no banco:

- a RPC de religar;
- os trechos do site na revisão 2;
- a edge v7;
- as suítes e os mutantes;
- o custo da sessão.

O que impede o merge da 0.7.1 são três problemas **de texto** que o time e a 9.0 vão encontrar no primeiro uso real:

- a tela do teto promete que a IA da nota e das mensagens está sob o teto, e ela não está (M1);
- as saídas do teto escondem que, sem os sites, ninguém é cortado como concorrente (M2);
- a leitura dos sites depende de um despertador que a receita não manda dar, e o registro atribui o tempo a outra causa (M3).

Os três se corrigem nos três arquivos da skill, na `036` e no `INTEGRACAO`, sem tocar no banco nem nas edges. Os minors são registro,
higiene de LGPD e o fechamento do commit, que hoje mistura o `INDEX.md` com a frente do motor.

## Tratamento (26/10/2026, executor — decisões da sessão principal)

**Nada no banco nem nas edges.** O tratamento é texto da skill, do comando e do README do plugin, as suítes `035`/`036` e o registro. Os
contratos novos são **CX-180–CX-184** no `README.md` da pasta.

| Achado | Decisão | Feito | Prova |
|---|---|---|---|
| **M1** — "o teto cobre a IA (nota e mensagens)" é falso (CX-49) | CORRIGIR | `TETO-E-CORTE`: o teto é "para **ler os perfis e o site das empresas** (inclusive a IA que lê os sites)… **A nota e as mensagens não param no teto**: o custo de cada uma eu mostro antes de rodar, e ele entra no gasto da análise". Receita §2 (com "nunca diga que o teto garante o gasto total, nem faça conta de 'quanto sobra para a IA'"), `SKILL.md` (tabela de decisões e Etapa 3; Etapa 5 sem a conta do que sobra), README do plugin. A pergunta "a IA deve entrar no teto?" foi para a dona (README, Dívidas; `09_task.md`, hoje `13_task.md`) | `036/26` **invertido**: exige a frase certa na §2, na Etapa 3 e no bloco, e recusa nos quatro textos "teto é um só para a análise inteira", "sites e IA juntos", "e a IA, tudo", "e a IA** (nota e mensagens)", "saem do mesmo teto" e qualquer "sobra para a IA" fora de proibição. Mutantes **`y17`** (o bloco volta a cobrir a IA) e **`y18`** (a receita faz a conta do que sobra) |
| **M2** — "seguir sem os sites" esconde que ninguém é cortado como concorrente | CORRIGIR | `TETO-NAO-CABE` e `SITE-TETO`: "**O que muda sem o site:** sem o site lido, **eu não consigo ver se a empresa é concorrente da Luby** — quem trabalha num concorrente só sai se você tirar na planilha (a coluna "Concorrente (pelo site)" fica vazia)…"; a análise nova vem **primeiro e recomendada** ("e é o que eu recomendo"). Receita §4.2 com o padrão sugerido e o peso (na sessão real, 9 de 38 pessoas, o maior corte); §4.7 idem; tabela de decisões da `SKILL.md` com o padrão; README do plugin | **`036/30`** (as duas falas, o título da coluna igual ao da edge, o "recomendo", a §4 e a tabela) + mutantes **`y19`** (o `SITE-TETO` sem o concorrente) e **`y20`** (o `TETO-NAO-CABE` sem o padrão) |
| **M3** — a fila do site para entre retentativas; o registro chamava os kicks de "inofensivos" | CORRIGIR | Receita §4.6 reescrita: **relate e devolva a vez**; a cada volta, com `site.pendencia.pendentes > 0`, `parada = false` e nada `em_voo` em `site.fila`, `select public.ob_cx_site_kick()`; `sem_trabalho` com pendentes = "um site vai ser tentado de novo em minutos"; nada de consultar tabela fora da receita. §4 (intro) e §4.5 (`worker_em_voo` = começa depois da outra análise). `SKILL.md` Etapa 5: "Relate o andamento e devolva a vez — nunca espere dentro da conversa" e "acorde a leitura de novo" a cada volta (saiu "A leitura termina sozinha"). Quadro: "começa logo depois do seu 'sim' (se outra análise estiver lendo, depois dela); um site que precise ser tentado de novo pode esperar até `{site_mais_espera_ate_min}` minutos" (chave nova, de `site.mais_espera_do_cron_ate_min`). `INTEGRACAO-site-8-0.md` pontos 2 e 4 e a **CX-179** corrigidos (os kicks fizeram a leitura acabar em 22 min; sem eles, ~82; ~8,7 min de fila parada). A pergunta "o motor deve acordar a fila sozinho?" foi para a `09_task.md` (hoje `13_task.md`) | **`036/31`** (a Etapa 5, a ordem "ao voltar" → kick no passo 6, as três condições, o `sem_trabalho`, a proibição de improvisar, a ressalva do quadro e a chave lida do plano) + mutantes **`y21`** (volta a esperar) e **`y22`** (a volta sem o kick) |
| **m1** — `{teto_sugerido}` sem conta no `SITE-TETO`; a velha fica com a leitura na fila | CORRIGIR | §4.2: `{teto_sugerido}` = `orcamento.gasto_usd` + `total_pior_caso_usd`, arredondado para cima. §4.7: o `total_pior_caso_usd` do **plano relido agora** (o que esta análise já leu entra sem custo na nova; a nova começa com gasto zero, por isso o gasto desta **não** entra — diferente da sugestão literal do review, de propósito). Na saída "análise nova", o mesmo "sim" encerra a leitura que falta da velha pelo `ob_cx_site_cancel` (simula e grava) e a skill diz que ela fica na lista das abertas. As mensagens apontam a conta | **`036/32`** + mutante **`y24`** |
| **m2** — `SITE-PAROU` sem frase para o motivo genérico | CORRIGIR | `{o_que_parou}` com o mapa logo abaixo do bloco, inclusive "**um serviço que a leitura usa parou de atender**" quando `servico`/`causa` vêm nulos | **`036/32`** + mutante **`y23`** |
| **m3** — o corte de concorrente não volta e isso não era dito | CORRIGIR + REGISTRAR | `QUEM-NAO-ENTRA`: "**Esse corte não volta pela planilha** — se você discordar de algum, me diga qual"; §5 e Etapa 6: anotar a empresa e dizer que reabrir é com quem mantém o motor. O piso de confiança segue pergunta da dona (`09_task.md`, hoje `13_task.md`) | **`036/27`** + mutante **`y26`** |
| **m4** — a pergunta do `copy_sem_lastro` não estava registrada | REGISTRAR | A sessão principal levou a pergunta à dona (recomendação: aceitar o texto que ela escrever); registrada na Dívida do README e nas perguntas da `09_task.md` (hoje `13_task.md`) | o registro |
| **m5** — "triagem" como nome de etapa e de bloco; o comando sem o site | CORRIGIR | Etapa 6 "**Quem não pode entrar**"; bloco **`QUEM-NAO-ENTRA`**; o fluxo da `SKILL.md` e o do **comando** `gerar-campanha-conexoes` ("ler os perfis e o site das empresas (custo e tempo antes) → quem não pode entrar → nota"); "triagem" só nas receitas e na lista do que não se diz | **`036/33`** (bloco, título, a `SKILL.md` sem "triagem" fora das aspas, o comando sem ela e com o site); `04`/`07`/`09` seguindo o nome novo; mutante **`y25`** (o comando volta a dizer triagem) |
| **m6** — imprecisões do registro da sessão | CORRIGIR | `INTEGRACAO-site-8-0.md`: o recorte **entre 15:11:36 e 15:13:15 UTC**; **20** aprofundamentos (23 chamadas, 3 `sem_lastro`); **4 de 29** lotes do `/scrape/batch` sem ok (2 silêncio, 1 com 19 páginas falhando, 1 com 1); o "US$ 6,50" do turno 3 marcado como **número de cor** (é do piloto e só de perfis) — e a regra das mensagens ganhou "nem o número de outra análise ou da documentação"; a falta de extrato das falas registrada (o da sessão do m13 está no registro) | o registro |
| **m7** — o recorte por `UPDATE` sem trilha | REGISTRAR | `INTEGRACAO` (Terreno): sem evento, motivo que o banco não conhece, 775 linhas com código cru se a análise seguisse — **não deve seguir**; a `5ff0afc0` entra no bloco de encerramento da sessão principal com a dona (**não encerrada aqui**) | o registro; `09_task.md`, hoje `13_task.md` (Limpeza) |
| **m8** — duas planilhas da `46d046ef` no Storage sem inventário | REGISTRAR | `INTEGRACAO` (O que ficou): os 2 arquivos de 14:42 e 14:43 UTC em `lead-imports`, a purga de **28/10 07:45 UTC**, e o que o executor baixou (só a linha do cabeçalho, numa pasta temporária, apagada) | o registro |
| **m9** — fechamento e rastreio | REGISTRAR | (a) o `INDEX.md` por pedaço: escrito na `08_task.md` (quais linhas são desta feature) — o commit é da sessão principal; (b) a publicação pendente no `**Status:**` da `08_task.md` e na `tasks.md`; (c) "Herdado da 8.0" na `09_task.md` (hoje `13_task.md`); (d) a `054` no commit `1a31645` antes de aplicada — o arquivo = o aplicado (`0012c107…`) | `08_task.md`, `09_task.md` (hoje `13_task.md`), `tasks.md` |
| **m10** — a edge republicada numa tarefa de plugin sem a exceção escrita | REGISTRAR | Desvio na `08_task.md` e no README (cabeçalho da seção da 8.0) | o registro |
| **m11** — o "sim" do `start` sem o nome | REGISTRAR | Dívida no README e pergunta da dona na `09_task.md` (hoje `13_task.md`) | o registro |
| **m12** — a `035` toma a linha global do worker | CORRIGIR | Antes do `update … ob_cx_site_worker`, a suíte aborta ("ABORTADA SEM RODAR: há uma leitura do site em andamento…") se `lease_ate > now()` | `035` **20/20** do arquivo (`f5e18095…`, 16:28 UTC) |
| **m13** — o cadastro de oferta nunca foi exercitado por um modelo | CORRIGIR (só simulação) | Sessão headless nova (`claude -p --plugin-dir`, sem `Write`/`Bash`/`curl`), 2 turnos: a skill mostrou `OFERTA-CAMPOS` com setores numerados e países da lista, recebeu os campos em linguagem natural e chamou o `upsert` **com `p_dry_run => true`** — `servicos_financeiros`/`saude`/`varejo`, `BR`/`US`, porte por país, sinais com `onde` (`site`/`perfil`/`empresa`) e `peso`, as contraindicações como coisas que se veem; mostrou `OFERTA-CONFIRMA` e perguntou, sem gravar. Histórico e pasta apagados | catálogo **3 ofertas / 3 eventos e `md5` `ab967d56…` antes (16:39:16) e depois (16:41:28)**; `INTEGRACAO-site-8-0.md` § "Cadastro de oferta pela conversa" (com o extrato das falas) |

**Suítes depois do tratamento** (do arquivo; md5 e placar em `query_logs`, `%ARQUIVO md5%`/`%PLACAR%`, **uma tentativa cada, em sequência**):

| Suíte | Hora (UTC) | md5 | Placar |
|---|---|---|---|
| `006` | 16:23 | `a01cdab4…` (10.725 B) | **12/12** |
| `054` | 16:25 | `ad693ac7…` (19.487 B) | **11/11** |
| `055` | 16:26 | `168de9f0…` (18.648 B) | **7/7** |
| `035` | 16:28 | **`f5e18095…`** (41.377 B — a guarda do m12) | **20/20** |
| `018` | 16:34 | `8636ff7c…` (90.399 B) | **35/35** |
| `025` | 16:37 | `38162181…` (58.350 B) | **35/35** |
| `036` (Node) | — | `1dd17588…` (mutantes `ac73dcf0…`) | **34/34**; mutantes **53/53** (10 novos `y17`–`y26`; `y10` com âncora nova) |
| `021` (Node) | — | sem mudança | **26/26**; **36/36** |
| `028` (Node) | — | sem mudança | **15/15**; **23/23** |

**O que fica fora do tratamento:** a publicação (commit com o `INDEX.md` por pedaço, push, PR do 0.7.1, merge pela dona e
`/plugin marketplace update`) e o encerramento da `5ff0afc0` — os dois da sessão principal, com a dona. Nenhuma das saídas do teto rodou
numa conversa (o recorte foi por fora): é o primeiro caminho real da 9.0.
