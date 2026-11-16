# Review: Task 6.0 - A nota e a mensagem usando o site

**Revisor**: AI Code Reviewer
**Data**: 2026-10-22 (UTC)
**Arquivo da task**: 06_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 6.0 troca a régua da nota (RF-18) e põe o site na pessoa, na nota e na mensagem (RF-20). O que foi conferido bate com o
registro:

- **Migrations = arquivos.** As oito (`048`, `048b`–`048e`, `049`, `049b`, `050`) estão em `schema_migrations` com o mesmo md5
  do disco.
- **Corpos = arquivos.** As 12 funções novas ou mudadas e o ponteiro têm `md5(prosrc)` igual ao corpo extraído dos arquivos.
- **Prova reversa refeita por diff de corpo.** Cada diff traz só a troca anunciada. Desde a `049`, mudaram 13 funções (pelo
  `xmin`), todas `ob_cx_`. O `ob_tick` não mudou.
- **Prompts = arquivos.** Os sete textos novos estão no banco com o md5 do arquivo. A guarda da `048` também confere: o
  `ob_cx_score_v1` tem `ba3cb938…`, `updated_at` de 15/10 12:55 (antes da 1ª chamada do piloto, em 19/10 13:18) e 1.352
  chamadas.
- **Edge publicada = arquivo.** `ob-cx-ai` "v8" no código é a **versão 12 da plataforma**: 101.712 bytes, `e222557e…`,
  `verify_jwt=false`.
- **Suítes.** Todas rodaram do byte salvo. As Node eu rodei de novo, inclusive os mutantes. Instrumentei o runner e cada
  mutante novo cai pela asserção certa, sem nenhum crash.
- **Pré-registro honesto.** O `preregistro.json` foi gravado às 17:40:41 UTC, e a 1ª chamada de nota é das 17:56:25.
- **M-d (o motivo da nota).** Li as 36 justificativas da v3, e nenhuma usa a falta de sinal como motivo.

O núcleo é bom:

- o texto medido no piloto ficou, com prova;
- os prompts são versionados por inserção, com um ponteiro que falha fechado;
- o site entra no `ob_cx_pessoa` só com campos que têm evidência;
- "sem site" é "não dá para saber", nunca "não";
- a oferta da rodada casa por id **e** versão;
- o `deep` da oferta só é criado quando um `deep` novo a cobriria;
- o M2 da 1.0 está fechado, com caso e mutante;
- a lista fechada `paraLastro` protege a nota e os juízes.

**Por que MUDANÇAS SOLICITADAS.** Há três problemas Major. Dois deles mudam quem é aprovado e o que se escreve para gente real.

1. **O porte "alcançado" por uma faixa que só encosta no mínimo** (M1). A regra está no prompt ("a faixa que chega ao mínimo =
   alcança"), e a contagem exata de funcionários, que já está no banco, nunca chega ao modelo.
   - Na v3, **6 dos 10 aprovados** têm contagem no LinkedIn abaixo do mínimo do mercado (1, 3, 4 e 6 contra 10; 64 e 177
     contra 200).
   - Na rede do piloto, 97 de 598 pessoas estão numa faixa assim.
   - Na prática, o critério de porte da oferta está desligado nos EUA (o mínimo vira 2) e rebaixado no Brasil (o mínimo vira
     51).
2. **A barreira da copy deixa passar a paráfrase e o fato velho, e não é por azar** (M2). A mensagem da `3d97a40a` foi
   **reprovada duas vezes pelo juiz** e aprovada na 3ª e última tentativa. Várias coisas somaram:
   - o redator copiou quase literalmente o `fato`, que recebe como "sugestão";
   - o juiz aceita juntar trechos diferentes;
   - o caminho da URL do gancho conta como lastro nas duas barreiras (reproduzido);
   - ninguém olha a data.

   O critério da tarefa ("nenhuma afirmação sem lastro passa pelo juiz") não foi cumprido.
3. **A escolha v3 × v5 não se separa do ruído** (M3). O Haiku 5.5 roda sem `temperature`, e cada pessoa teve uma amostra por
   versão.
   - Entre versões com o **mesmo texto de regra** (v2 = v3 e v4 = v5, idênticos até a justificativa), duas pessoas cruzaram o
     corte e uma variou 30 pontos.
   - A M-a com n = 3 é decidida por uma pessoa.
   - Na redação literal da `038`, as três versões passariam.

   "A v3 fechou as metas e a v5 não" é, na prática, um empate.

Nenhum dos três é crítico. As quatro rodadas de teste não têm campanha, e o "sim" da etapa 5 e a revisão 2 continuam sendo
portões humanos. Mas o M1 e o M2 precisam de correção antes da 9.0 (rede inteira), e o M3 define como a 9.0 tem de medir.

### Reconferido no banco, na edge, nos logs e no disco (só leitura; 22/10, ~18:45–19:20 UTC)

- **Migrations = arquivos** (`md5(array_to_string(statements, E'\n'))` contra o `md5sum` do disco, sem CR):

  | Migration | Hora (UTC) | md5 | Bytes | Arquivo |
  |---|---|---|---|---|
  | `ob_cx_nota_site_v1a_prompt_score` | 16:55:21 | `cdc16465…` | 12.113 | `048` |
  | `ob_cx_nota_site_v1b_pessoa_site` | 16:56:32 | `59a57a1e…` | 20.764 | `049` |
  | `ob_cx_nota_site_v1c_deep_da_oferta` | 16:56:54 | `df79d60c…` | 6.376 | `049b` |
  | `ob_cx_nota_site_v1d_prompt_copy` | 16:57:24 | `fc961d5d…` | 8.493 | `050` |
  | `ob_cx_nota_site_v1e_ajuste1` | 18:04:58 | `54029226…` | 11.022 | `048b` |
  | `ob_cx_nota_site_v1f_ajuste2` | 18:11:34 | `b0e13f0f…` | 9.941 | `048c` |
  | `ob_cx_nota_site_v1g_ajuste3` | 18:16:44 | `68daabec…` | 10.144 | `048d` |
  | `ob_cx_nota_site_v1h_escolha` | 18:20:56 | `4868b4ea…` | 2.091 | `048e` |

- **Corpos = arquivos** (`md5(prosrc)` × corpo `$$…$$` extraído por regex, sem CR):

  | Função | md5 |
  |---|---|
  | `pais_da_sede` | `0fd9883e…` |
  | `mercado_da_empresa` | `ec81e0d7…` |
  | `site_bom_alvo_final` | `2ba7dd9e…` |
  | `site_da_pessoa` | `994a627d…` |
  | `ob_cx_pessoa` | `701a5e5f…` |
  | `score_claim` | `29d03d5e…` |
  | `copy_claim` | `78e0783b…` |
  | `resumo_cobre` | `61579803…` |
  | `deep_da_oferta` | `1ac37a31…` |
  | `destino` | `53f8165e…` |
  | `deeps_faltando` | `53e8cb1c…` |
  | `prompts_vigentes` | `21d841a4…` |

  A `ob_cx_pessoa_v1_obsoleta` tem `d16b08d9…`, que é o `ob_cx_pessoa` da `018`: o rename preservou o corpo. A ACL dela é só
  `postgres`. Os ajudantes novos não são `SECURITY DEFINER`, têm `search_path` fixo e ACL só `postgres`. O ponteiro e a
  `ob_cx_pessoa` têm execução para o `service_role`.
- **Prova reversa por diff** contra os arquivos de antes (os md5 de antes batem com o registro):

  | Função | Arquivo de antes | md5 de antes | O que mudou |
  |---|---|---|---|
  | `destino` | `041` | `7853a72a` | 1 linha → 2: o `and not ob_cx_site_deep_da_oferta(...)` |
  | `deeps_faltando` | `041d` | `46769865` | 1 linha → 2: o `or deep_da_oferta` |
  | `score_claim` | `018`/`023a` | `52d9232d` | só o 3º argumento `v_round.offer_snapshot` |
  | `copy_claim` | `025b` | `4050de1e` | só o 3º argumento `v_round.offer_snapshot` |
  | `ob_cx_pessoa` | `018` | `d16b08d9` | `site` (antes `c.website`), `mercado` e o `lateral` da decisão |

  Só funções `ob_cx_` mudaram desde a `049` (13, pelo `xmin`). O `ob_tick` continua `066a986c…`. Quem chama `ob_cx_pessoa`:
  só as duas claims (nenhuma view, nenhuma outra função). Quem lê o ponteiro: só a edge.
- **Prompts = arquivos**:

  | Prompt | md5 |
  |---|---|
  | `score_v2` | `ec117e28…` |
  | `score_v3` | `91235a23…` |
  | `score_juiz_v2` | `c255bcc5…` |
  | `score_v4` | `8b67bf4b…` |
  | `score_v5` | `ad7597f8…` |
  | `copy_v2` | `7eb457c9…` |
  | `copy_juiz_v2` | `94b57434…` |

  Todos com config ativa (Haiku 5.5 para a nota e os juízes, Sonnet 5.5 para o redator).
- **Edge publicada = arquivo.** O `get_edge_function` foi salvo em arquivo e comparado em Python. Versão **12**, ACTIVE,
  publicada às 17:05:09 UTC, `verify_jwt=false`. O `index.ts` tem **101.712 bytes**, `e222557e…`, idêntico ao disco. Nenhuma
  chamada de IA caiu na janela 16:55–17:06 entre as migrations e o deploy.
- **Suítes do arquivo** (`query_logs`, `%PLACAR%`/`%ARQUIVO md5%`, 22/10 16:00–21:00; o md5 final de cada uma = o `md5sum` de
  hoje):

  | Suíte | Hora (UTC) | md5 | Placar |
  |---|---|---|---|
  | `049_ob_cx_pessoa_site.test.sql` | 18:27 | `044ced03…` (26.440 B) | **12/12** |
  | `040_ob_cx_site.test.sql` | 17:44 | `78f3a6a0…` (94.340 B) | **36/36** |
  | `018_ob_cx_score_review.test.sql` | 17:47 | `ec3108fa…` (54.713 B) | **28/28** |
  | `025_ob_cx_voz_copy.test.sql` | 17:31 | `5df4e165…` | **35/35** |
  | `044_ob_cx_site_resumo.test.sql` | 17:34 | `117d8cd6…` | **12/12** |
  | `045_ob_cx_site_etapa5.test.sql` | 17:37 | `b578928a…` | **17/17** |
  | `006_ob_cx_blindagem.test.sql` | 17:32 | `a01cdab4…` | **12/12** |

  Nenhuma rodada vermelha escondida, mas o histórico tem duas suítes que caíram antes de passar, e as trocas foram legítimas:
  - a `040` falhou 2 vezes no caso 36 (17:13 e 17:25, `da4e263c…`): o inventário de md5 ainda não tinha as funções novas;
  - a `018` falhou 2 vezes (17:16 e 17:28, `16130f24…`): a suíte referenciava a `ob_cx_apply_review_v1_obsoleta`, que a dona
    apagou em 21/10. A troca foi `to_regprocedure(...) is not null`;
  - a `049` passou duas vezes (17:08 e 17:20) com uma versão anterior (`1176d328…`, 26.321 B) e a versão final de novo às
    18:27, depois da `048e`.
- **Node, rodado por mim** (Node 24.19, contra o `index.ts` = publicado):
  - `020_ob_cx_ai.unit.test.mjs` **41/41** e `027_ob_cx_ai_voz_copy.unit.test.mjs` **36/36**;
  - mutantes **54/54** e **59/59**.

  O runner não roda o M0 e conta qualquer saída ≠ 0 como "morto". Por isso instrumentei uma cópia no scratchpad para registrar
  a asserção que derruba cada um. Os 16 mutantes da v8 caem pela asserção que os nomeia, com **zero crash**:
  - ponteiro: caso 26;
  - `site` em `CAMPOS`: caso 27;
  - lastro da nota e do juiz: casos 27–29;
  - M2 da 1.0: caso 32;
  - fato na copy: caso 33;
  - juiz e redator: caso 34.
- **As quatro medidas são atribuíveis ao prompt certo, mas só pelo relógio** (m2). A janela de chamadas de cada rodada cabe
  entre as migrations do ponteiro:

  | Rodada | Chamadas (UTC) | Ponteiro naquela janela |
  |---|---|---|
  | `70d52cec` | 17:56–18:03 | v2 + juiz v1 |
  | `1582a91a` (nota) | 18:07–18:08 | v3 + juiz v2 |
  | `c228c39f` | 18:12:55–18:14:37 | v4 |
  | `500406c5` | 18:17:58–18:19:32 | v5 |
  | `1582a91a` (copy) | 18:22:53–18:23:12 | depois da `048e`: copy v2 + juiz v2 |

  O custo também bate: `spent_usd` das 4 rodadas = 1,5433 + 0,1649 + 0,0825 + 0,0827 = **US$ 1,8734**, contra o teto de US$ 3.
- **Notas pessoa a pessoa** (`ob_cx_round_items` das 4 rodadas × piloto `e57624d3`, pelo `public_identifier`): a tabela do
  registro confere, inclusive os `s/n`, os 3 `empresa_concorrente` e as notas de cada coluna.
- **O objeto do site na pessoa** (`ob_cx_pessoa` com o snapshot da rodada, só forma):
  - 36/40 com `empresa.site` e 29 com `mercado`, como o registro diz;
  - **33 pessoas (31 empresas) com ganchos e 6 com aderência afirmada**, e não "12 e 4" (m4). Nada em `ob_cx_sites` mudou
    depois das 17:54:33;
  - nos objetos reais só existem as chaves `valor/trecho/url` (setor, vende, público), `fato/trecho/url` (ganchos) e
    `trecho/url` (evidências);
  - os 32 resumos trazem as 3 ofertas ativas; o "não dá para saber" é gravado como entrada com `aderencia` nula. Por isso o
    `resumo_cobre` fica verdadeiro depois do `deep` e não há laço de `deep` pago.
- **Rodadas abertas.** Das rodadas não abortadas da oferta de legado, **só a `1582a91a`** tem itens `aprovado`/`copy_pronto`/
  `carregado`: os 4 `copy_pronto` (`dc6f81f6`, `3d97a40a`, `ce391d6a`, `0f4b59c2`). O piloto `e57624d3` está abortado. Nenhuma
  tem campanha. `ob_cx_site_has_work()` e `ob_cx_enrich_has_work()` estão falsos, sem job aberto, e o cron das 18:35 não teve o
  que fazer. Ou seja: o efeito das rodadas abertas é exatamente o que o executor disse.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `048_ob_cx_prompt_score_v2.sql` (guarda + v2 + ponteiro) | ✅ OK | 0 (a guarda confere) |
| `048b_ob_cx_prompt_score_ajuste1.sql` (v3 + juiz v2, **vigente**) | ⚠️ Problemas | 2 (M1: a regra do porte; m1: sinais sem teto por faixa) |
| `048c` / `048d` (v4, v5 — registro) | ✅ OK | 0 (entram na M3 como medida) |
| `048e_ob_cx_prompt_score_escolha.sql` | ⚠️ Problemas | 2 (M3: a justificativa da escolha; m2: ponteiro sem amarração) |
| `049_ob_cx_pessoa_site.sql` | ⚠️ Problemas | 2 (M1: o porte segue como texto de faixa, sem a contagem; m3: objetos crus para o redator) |
| `049b_ob_cx_site_deep_da_oferta.sql` | ✅ OK | 0 |
| `050_ob_cx_prompt_copy_site.sql` (copy v2 + juiz v2) | ⚠️ Problemas | 2 (M2; m5) |
| `edge-functions/ob-cx-ai/index.ts` (v8 = versão 12) | ⚠️ Problemas | 2 (M2: URL como lastro, fato ao redator, sem data, laço de 3 tentativas; m2) |
| `049_ob_cx_pessoa_site.test.sql` (12/12) | ⚠️ Problemas | 1 (m2c: não fixa o md5 dos prompts vigentes) |
| `020`/`027` unit + mutantes (41/41, 36/36; 54/54, 59/59) | ✅ OK | 0 (faltam os casos novos do M2, naturais: são lacunas de código) |
| `018`/`040`/`044` (ajustes) | ✅ OK | 0 |
| `INTEGRACAO-site-6-0.md` | ⚠️ Problemas | 2 (M3: a escolha; m4: números e a omissão das 2 reprovações) |
| `README.md` (CX-143…CX-153, Dívidas), `INDEX.md`, `conexoes/CLAUDE.md`, `techspec.md`, `tasks.md`, `07`–`09_task.md` (a 9.0 de então é hoje a `13_task.md`) | ⚠️ Problemas | 1 (M3: a herança da 9.0 não diz como medir para decidir) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. As quatro rodadas não têm campanha; nada fora do prefixo `ob_cx_` mudou; o cron do site
não tem trabalho; nenhuma mensagem saiu. A planilha da revisão 1 e a da revisão 2 continuam sendo portões humanos.

### 🟡 Problemas Major

**M1. "A faixa que chega ao mínimo = alcança" e a contagem de funcionários escondida: o porte da oferta (RF-18) fica desligado
nos EUA e rebaixado no Brasil. Na amostra, 6 dos 10 aprovados da v3 estão abaixo do mínimo pela contagem.**

O prompt vigente diz como ler o porte (`048b_ob_cx_prompt_score_ajuste1.sql:44`):

```
a EMPRESA encaixa quando ... E o porte alcança o porte mínimo que vale para ela (a faixa inteira abaixo do mínimo = abaixo;
a faixa que chega ao mínimo = alcança).
```

E o que o modelo recebe como porte (`018_ob_cx_score_review.sql:177`, usado pelo `ob_cx_pessoa` da `049`):

```sql
select case when nullif(btrim(p_range), '') is not null then btrim(p_range) || ' funcionários'
            when p_count is not null then p_count::text || ' funcionários' end;
```

Ou seja, a **faixa** do LinkedIn vai sempre que existe, e a **contagem** (`ob_cx_companies.employee_count`, presente em 593 de
598 pessoas com empresa no piloto) só vai quando não há faixa. Os mínimos da oferta de legado (US 10, BR 200) **coincidem com o
topo de uma faixa do LinkedIn** ("2-10", "51-200"). Com a regra do prompt, o mínimo cai uma faixa inteira: nos EUA ele vira ≥ 2
(qualquer empresa que não seja de uma pessoa só), e no Brasil vira ≥ 51.

Os aprovados (≥ 70) da v3 com faixa e contagem (sem nome; mercado pelo `ob_cx_pessoa`):

| id | nota v3 | faixa | contagem | mercado → mínimo |
|---|---|---|---|---|
| `4d0f7c01` | 89 | 2-10 | **6** | sem mercado → 10 |
| `ce391d6a` | 78 | 2-10 | **4** | sem mercado → 10 |
| `3f2f3e5e` | 78 | 2-10 | **3** | US → 10 |
| `b29487c0` | 75 | 2-10 | **1** | sem mercado → 10 |
| `4aa0de1b` | 74 | 51-200 | **177** | BR → 200 |
| `314d3395` | 72 | 51-200 | **64** | BR → 200 |
| `0ebc575f`, `dc6f81f6`, `0f4b59c2`, `3d97a40a` | 92, 88, 80, 78 | 1001+/5001+/11-50/11-50 | 2.366 / 4.377 / 15 / 10 | ≥ mínimo ✅ |

Na rede do piloto, **97 de 598** pessoas com empresa estão numa faixa que só encosta no mínimo: 47 em "2-10" fora do Brasil (42
com contagem < 10) e 50 em "51-200" no Brasil (44 com contagem < 200).

Nenhuma camada pega isso:

- a barreira só confere grafia;
- o juiz v2 **não recebe a oferta** e aceita "o porte alcança o mínimo" como avaliação por definição (`048b`, prompt do juiz:
  "Valem como sustentadas: … a AVALIAÇÃO, contra a oferta, de um fato que está nos DADOS");
- a M-a não vê, porque o pré-registro (corretamente) pôs esses CTOs em `D_amb`.

O executor levantou a pergunta 1, e isso conta. Mas o prompt **já decidiu** "alcança" sem a dona, e o dado para decidir de
outro jeito está no banco. A contagem do LinkedIn subconta (nem todo funcionário tem perfil), mas, em "2-10" e "51-200", a
própria faixa diz "no máximo o mínimo".

*Correção sugerida.* Tirar a aritmética do LLM, como já foi feito com o `mercado`:

```sql
-- ob_cx_porte_alcanca(p_range text, p_count int, p_minimo int) returns text  -- 'sim' | 'nao' | 'incerto' | null
-- regra conservadora até a dona responder: 'sim' se o PISO da faixa >= minimo, ou (faixa que encosta) e contagem >= minimo;
-- 'nao' se o TETO da faixa < minimo, ou (faixa que encosta) e contagem < minimo; 'incerto' sem contagem; null sem dado
'porte_minimo_que_vale', <minimo do mercado (ou o menor)>,
'porte_alcanca',         public.ob_cx_porte_alcanca(c.employee_count_range, c.employee_count, <minimo>)
```

O prompt passa a ler o código ("`porte_alcanca: sim` = encaixa no porte; `incerto` = trate como porte não dito, faixa 50–69").
A justificativa continua escrevendo a faixa como está. Precisa de um prompt novo (v6) e da troca do ponteiro, e de um caso na
`049` com as linhas da tabela acima em fixture (faixa e contagem).

O mesmo movimento resolve a ressalva 1 do executor (setor do cadastro calculado no SQL), e é a saída para a M3: com setor e
porte determinísticos, o prompt não carrega mais o bloco de indústrias que custou a barreira na v4/v5.

---

**M2. A barreira da copy deixou passar a paráfrase do fato e um fato de 2021 dito como novidade. E não foi por azar: o juiz
reprovou o texto duas vezes, e a 3ª tentativa passou. O critério "nenhuma afirmação sem lastro passa pelo juiz" não foi
cumprido (1 de 4).**

O que aconteceu na `3d97a40a`, pela ordem (`ob_cx_ai_calls`, purpose `copy`):

| Hora (UTC) | Resultado |
|---|---|
| 18:22:53 | `reprovado/juiz_sem_lastro` |
| 18:23:02 | `reprovado/juiz_sem_lastro` |
| 18:23:12 | `ok` (3ª tentativa, a última que a claim permite: `tentativas_max = 3`) |

O texto aprovado afirma que a empresa lançou "a linha de displays digitais 2021, com novos modelos de quiosque de
autoatendimento". Isso é, quase palavra por palavra, o **`fato`** do gancho (a paráfrase do modelo do `deep`). O trecho do
mesmo gancho diz que a linha 2021 traz *"upgrades to current models"*. São cinco furos encadeados, e cada camada pode fechar um:

1. **O redator recebe o `fato` e o copiou.** O prompt (`050`, regra "fato da EMPRESA…") manda afirmar só o que o trecho diz, mas
   o `fato` está na frente do modelo como "sugestão". O contrato veio do **review da 4.0 (M3)**, que recomendou "o fato como
   sugestão, o trecho como o que se pode afirmar", e a amostra mostra que ele não se sustenta. A `027` hoje **trava** esse
   comportamento: o mutante "o redator perde o fato do gancho" é morto pelo caso 34.
2. **O juiz aceita juntar trechos.** "Sobre a EMPRESA, vale só o que um trecho de empresa.site diz" não exige que seja **um**
   trecho. Cada substantivo do texto tem algum lastro: displays e quiosques estão nos trechos do `setor` e do `vende`, e "2021"
   está no trecho do gancho. A combinação é que não está em lugar nenhum.
3. **O caminho da URL do gancho conta como lastro.** O `prova()` (`index.ts:180`) devolve `{trecho, url}`, e o `url` entra no
   corpus das duas barreiras e no que os juízes leem. O caminho da URL desse gancho tem, por extenso, o ano e "linha de produtos de displays digitais" (em inglês).
   Reproduzi no `index.ts` publicado, com o harness da `027`:

   | Experimento | Resultado |
   |---|---|
   | X1, copy: um nome e um ano que **só** estão no caminho da URL do gancho | **`ok`** |
   | X1b, controle: a mesma frase com a URL sem o caminho | `reprovado/termo_sem_lastro` |
   | X4, nota: o caminho da URL como evidência `site` e na frase | **`ok`** |

4. **Ninguém olha a data.** X2 ("lançaram a nova linha 2021", com 2021 no trecho) → **`ok`**. A página é um comunicado de cinco
   anos atrás, e a mensagem o apresenta como notícia para um CTO em 2026.
5. **O laço de tentativas contra um juiz estocástico.** O Haiku 5.5 não aceita `temperature` (`index.ts:618`). Com 3 tentativas,
   um texto problemático que o juiz pega 2 vezes em 3 ainda tem boa chance de passar. O laço "procura" o sim do juiz.

A barreira determinística é léxica (maiúscula, sigla, número). "Quiosque de autoatendimento" em minúscula ela não lê, e nem
deveria: X3 → `ok`. Esse é o limite conhecido. O que está errado é o resto da cadeia ter ficado sem as camadas que fecham.

*Correção sugerida* (em ordem de custo):

1. **O redator não recebe o `fato`.** Ou o `paraLastro` também para o redator, ou o SQL passa ao redator só `trecho` e `url`.
   Inverter o mutante "o redator perde o fato" para uma asserção de que ele **não** vê o fato (`027` caso 34), e registrar no
   CX-151 que o contrato da 4.0 foi revisto pela amostra.
2. **A URL fora do corpus e do juiz:** `prova()` devolve `{trecho}` para o lastro (a URL fica só como identificação). Os casos
   X1/X4 entram na `020`/`027`.
3. **O juiz estruturado**, o padrão que funcionou na calibração do comentário: `afirmacoes_empresa: [{afirmacao, trecho}]`. A
   edge confere que cada `trecho` é **um** dos trechos do site (contido, depois do `norm`) e reprova o que vier vazio ou sem
   casar.
4. **Tentativas:** depois de dois `juiz_sem_lastro` no mesmo item, a 3ª tentativa vai **sem os ganchos** (só cargo, empresa e
   setor), ou não há 3ª tentativa.
5. **Data:** um ano ≤ (ano corrente − 2) na mesma frase de um verbo de novidade (lançou/lançaram/anunciou/novo/nova/acaba
   de/launched/unveiled/new) → `fato_datado`. No prompt: "fato com ano antigo só como história ('desde 1995'), nunca como
   novidade". Opcionalmente, o `deep` (4.0) marca o ano do gancho.

O tamanho: os itens 1–5 somam poucos KB na edge (hoje 101,7 KB, ~18 KB abaixo do teto do MCP; m7).

---

**M3. A escolha v3 × v5 e as "metas fechadas" não se separam do ruído: o modelo não tem temperatura fixa, cada pessoa teve uma
amostra, a M-a tem n = 3, e na redação da `038` as três versões passariam.**

1. **Não há temperatura fixa.** `index.ts:617–618`: "o modelo não aceita temperature: o campo não vai (a nota deixa de ser
   reprodutível…)". Cada pessoa teve **uma** amostra por versão.
2. **O ruído medido com a mesma regra.** Comparei os textos: a parte da regra (até `2. "justificativa"`) é **idêntica** em v2 e
   v3, e idêntica em v4 e v5. Mesmo assim:

   | id | v2 → v3 (mesma regra) | v4 → v5 (mesma regra) |
   |---|---|---|
   | `d14f8220` | **72 → 40** (cruzou o corte) | 72 → 72 |
   | `4aa0de1b` | s/n → 74 | **40 → 72** (cruzou o corte) |
   | `5323aedf` | s/n → 14 | **45 → 15** |
   | `4fadfad9` | s/n → 10 | s/n → 40 |
   | `88cc098e` | s/n → 55 | 55 → s/n |

   "A v3 lê a indústria de dois jeitos", o motivo do ajuste 2, acontece igual **dentro** do par v4/v5. Com uma amostra, não dá
   para dizer quanto da diferença entre versões é o texto.
3. **A M-a com n = 3 é uma pessoa.** A `dc6f81f6` decide sozinha entre 100% e 67%. A perda dela na v4/v5 (3 recusas da barreira
   em cada) pode ser sistemática (o bloco de indústrias), mas também não se separa do acaso com 3 tentativas.
4. **A M-a mudou de redação.** A `038` (pré-registrada pela dona em 20/10) diz "decisores … em empresa de **setor** da oferta",
   sem porte. A `techspec.md`, a `06_task.md` e a `048` dizem "setor **e** porte". Pelo texto da `038`, contando o setor do
   cadastro ou do site:

   | Versão | Decisores no setor com ≥ 70 | Sem nota |
   |---|---|---|
   | v3 | 8 de 8 | — |
   | v4 | 6 de 8 | 2 |
   | v5 | 7 de 8 | 1 |

   **As três passam.** O estreitamento é anterior ao executor, mas é ele que faz a meta discriminar por uma pessoa.
5. **Não há amostra de controle.** As mesmas 37 pessoas serviram para três ajustes e para a escolha. O `preregistro.json` tem
   rótulos e metas, mas não a regra de escolha ("vale a que fechar as metas"). O registro em si é honesto (17:40:41, antes da 1ª
   nota, às 17:56:25).

A `09_task.md` (hoje `13_task.md`) herda "a nota varia de uma medida para outra", e isso conta. Mas o README (CX-145), a `048e` e o registro
apresentam a v3 como "a que fechou as quatro metas", o que, com esses números, é um empate.

*Correção sugerida.*

- **Texto.** A `048e`, o CX-145 e o registro dizem "v3 provisória; empate técnico com a v5 dentro do ruído medido".
- **Herança da 9.0 (`09_task.md`, hoje `13_task.md`).** Antes de disparar, gravar a regra de escolha. Medir os candidatos (a v3 e a versão com
  setor/porte determinísticos do M1) em **gente fora das 40**, com **2 amostras por pessoa**, e publicar a variação dentro da
  mesma pessoa. A conta: ~0,07 por 37 pessoas por amostra, então ~US$ 0,30 para 2 candidatos × 2 amostras × ~40 pessoas.
- **A M-a volta a dizer de que lado está.** Ou "setor" (a `038`) ou "setor e porte" (a techspec), mas escrito antes e com n
  suficiente: na rede do piloto há poucos decisores no setor e no porte, e a 9.0 pode precisar de outra conta.

### 🟢 Problemas Minor

**m1. Os sinais podem levar acima do corte quem está numa faixa de "falta de dado" ou de "um lado só" (RF-18: "falta de dado
sobre o cargo ou a empresa continua sendo nota baixa").**

`048b:48–51`: as faixas 50–69 ("PESSOA não diz o setor ou o porte") e 30–49 ("só um lado encaixa") e, logo depois, "SINAIS …
soma acima da base … Até 100", sem teto por faixa. Dois exemplos:

- um decisor sem dado da empresa (69) com COBOL nas competências (forte, +10) dá **79**;
- um desenvolvedor em empresa que encaixa (45), com aderência média do site (+6) e dois sinais fortes no perfil (+20), dá **71**.

Na amostra, a `d04ae0ab` (desenvolvedor, 46 "com sinal médio no site") é o começo disso. A M-b (cargos sem decisão abaixo de 50)
passa a depender de a rede não ter devs com competências de legado.

*Correção:* teto de 69 para as faixas abaixo de 70 ("o sinal soma dentro da faixa"), ou a dona decide que o sinal pode
promover. Na 9.0, um caso de M-b com sinal.

**m2. O ponteiro não fica amarrado à rodada, não fica registrado, aceita prompt de outro uso, e o md5 do texto vigente não
está preso em lugar nenhum.**

- **(a) Não há registro.** `ob_cx_ai_calls` não tem `prompt_id`, e os eventos `pontuacao_lote`/`pontuacao_concluida`/`copy_lote`
  não guardam os prompts (conferi as chaves dos 17 eventos da `1582a91a`). Os `prompts` só voltam na resposta HTTP, que o pg_net
  guarda por 6 h. Trocar o ponteiro no meio de uma rodada (o "voltar para a v5 = uma migration de ponteiro" do registro) mistura
  versões sem rastro. As medidas desta tarefa só se atribuem pelo relógio (conferido acima).
- **(b) O ponteiro aceita prompt de outro uso.** `lerUmPrompt` (`index.ts:586`) confere só os marcadores. Por isso, `score` →
  `ob_cx_score_v1` (o prompt do formato 1, que pede `para_quem`) ou `score` → `ob_cx_copy_v2` (que também tem `{{oferta}}` e
  `{{pessoa}}`) passam calados.
- **(c) A suíte não prende os textos vigentes.** A `049` caso 11 fixa o md5 dos v1 (`ba3cb938…`, `6073f802…`, `e9831c7e…`), mas
  não o dos vigentes (`91235a23…`, `c255bcc5…`, `7eb457c9…`, `94b57434…`). Um `UPDATE` pelo SQL Editor, com o precedente da
  `024b`, muda o que "v3" quer dizer sem falhar nada. O md5 do ponteiro prova o id, não o texto.
- **(d) Nit:** o ponteiro é `immutable`, mas foi feito para mudar; `stable` é o honesto.

*Correção:*

- `prompts: {nota, juiz}` no `data` dos eventos de lote, ou uma coluna `prompt_id` em `ob_cx_ai_calls`, ou o ponteiro congelado
  em `ob_cx_rounds` na 1ª nota (como o RF-06 congela a oferta);
- prefixo por uso na edge (`score` → `^ob_cx_score_v\d+$`, `score_juiz` → `^ob_cx_score_juiz_v\d+$`, …);
- os 4 md5 na `049`.

**m3. O `ob_cx_site_da_pessoa` passa os objetos crus ao redator.**

`049:109–121` repassa `s.decisao -> 'setor'`, `-> 'vende'`, `-> 'publico'`, `s.resumo -> 'ganchos'` e as evidências como estão.
Hoje as chaves são só `valor/trecho/url` e `fato/trecho/url` (conferido). Mas o redator vê a pessoa **crua**: a lista fechada
(`paraLastro`) protege só a nota e os juízes. Uma chave nova no esquema da decisão ou do `deep` (uma `confianca`, um `motivo` no
gancho) chega ao redator sem passar por review.

*Correção:* projetar as chaves no SQL (`jsonb_build_object('valor', …, 'trecho', …, 'url', …)`), com a mesma lista do
`paraLastro`, e um caso na `049` com uma chave estranha que não pode vazar.

**m4. O registro (`INTEGRACAO-site-6-0.md`) tem dois números e uma omissão.**

- **(a)** "12 com ganchos e 4 com a aderência". No estado que as notas leram (nada mudou em `ob_cx_sites` depois de 17:54:33),
  são **33 pessoas (31 empresas) com ganchos e 6 com aderência afirmada** (3 `baixa`, 2 `media`, 1 `nenhuma`). O número
  provavelmente é de antes do fim dos `deep`.
- **(b)** A seção da copy registra "2 reprovadas pelo juiz antes", mas não diz que **as duas eram da `3d97a40a`**, nem que o
  texto problemático passou na 3ª e última tentativa. É o fato que muda o diagnóstico de "o juiz não viu" para "o juiz viu 2
  vezes e o laço deixou passar" (M2, item 5).

*Correção:* acertar os números e acrescentar a sequência `reprovado → reprovado → ok` da `3d97a40a`.

**m5. O critério "só cita fato que está num gancho" é mais estreito do que o prompt e a barreira aplicam.**

A mensagem da `dc6f81f6` afirma um fato tirado do trecho do **`setor`** (o que a plataforma da empresa é), não de um gancho. A
da `0f4b59c2` junta o trecho do `setor` com o do gancho. O prompt `050` permite "o setor" sem gancho, e a barreira aceita
qualquer trecho do site como lastro. Não há invenção nesses dois (o texto está na página), mas a regra escrita e a aplicada
divergem.

*Correção:* decidir uma das duas.

- O RF-20 ("evidência no resumo") vale para qualquer trecho → o critério da tarefa e o CX-153 passam a dizer "trecho do site".
- Ou só gancho → o prompt e o juiz restringem (`afirmacoes_empresa[].trecho` tem de ser de um gancho).

**m6. Código interno e "aderência" disfarçada na justificativa, sem barreira.**

Foram 2 de 36 justificativas da v3:

- a da `0f4b59c2` diz "o site mostra o setor `software_produto`" (código em `snake_case`, contra a regra da v3 "por extenso e em
  minúscula");
- a da `2e86371d` diz "o site mostra oferta de nível médio" (é a aderência com outro nome, e um leigo não entende).

*Correção:* a barreira da nota reprova token `[a-z]+_[a-z_]+` (`codigo_na_frase`) e "nível (alto|médio|baixo)" junto de
"oferta", ou o juiz ganha esse item.

**m7. Tamanho da edge (informativo).** 101.712 bytes, ~18 KB abaixo do teto prático do MCP (~120 KB). As correções do M2 cabem.
A 8.0 deve medir antes do deploy e ter a pasta da CLI pronta se passar (decisão 16).

## ✅ Destaques Positivos

- **A guarda da `048` prova o que diz**: md5 do `ob_cx_score_v1` = o registrado, `updated_at` anterior à 1ª chamada do piloto e
  o piloto com 1.352 chamadas. Se qualquer um falhar, a migration aborta. Conferi os três no banco.
- **Versionamento por inserção, e o ponteiro falha fechado.** Uso sem id, id fora do padrão ou ponteiro ilegível dá
  `prompt_ausente` com o `uso`, e o erro de banco sai nomeado, nunca "sem ponteiro" (a lição do catch vazio). Tem três mutantes
  dedicados, e todos caem pelo caso 26.
- **`paraLastro` é uma lista fechada e idempotente.** O fato do gancho, o motivo e o trecho com cargo + nome nunca chegam à nota
  nem aos juízes. Os mutantes caem pela asserção certa (27–29, 33, 34).
- **O M2 da 1.0 está fechado de verdade.** Com a oferta no formato 2, "200, ERP, 1995, 12 meses" reprovam (caso 32), e o mutante
  "a oferta inteira volta ao corpus" é pego.
- **O `ob_cx_pessoa` respeita as heranças.**
  - "Sem site" não é "não": a chave nem existe sem leitura válida com decisão v2.
  - A oferta casa por id **e** versão.
  - Fica de fora: `paises`, `setor_regulado`, motivo do bom alvo e motivo da aderência.
  - O bom alvo final segue a decisão 14.
  - O mercado vai da sede, para os países do site, para nulo.
  - O endereço do cadastro sai do objeto.
- **A `049b` paga o `deep` só quando um `deep` novo cobriria a versão do snapshot.** O "não dá para saber" fica gravado como
  entrada, então não há laço de `deep` pago (conferido nos 32 resumos).
- **A prova reversa e "nada vivo mudou"** estão em ordem: 13 funções, todas `ob_cx_`; `ob_tick` igual; os diffs têm só as trocas
  anunciadas.
- **O pré-registro antes da 1ª nota**, os rótulos que tiraram de propósito os casos ambíguos da M-a (`D_amb`), a leitura texto a
  texto da M-d e as ressalvas com números. Na M-d, li as 36 justificativas da v3: toda nota baixa diz qual parte da base não
  encaixa, e nenhuma usa a falta de sinal.
- **O custo cabe no teto** (US$ 1,87 de 3), e o efeito das rodadas abertas foi previsto exatamente (só a `1582a91a`, 4 pessoas).

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (CLAUDE.md raiz e de `conexoes/`: MCP só no `pbvjsixlqnuzcnqahbxu`, dry_run, nada fora de `ob_cx_`, segredo fora de arquivo, LGPD) | ✅ |
| TypeScript/Deno (edge de arquivo único, `verify_jwt=false` com a trava do header, falha fechada) | ⚠️ (M2: URL como lastro; m2b) |
| SQL/Postgres (search_path fixo, definer só onde precisa, ACL, versionamento por inserção, prova reversa) | ✅ (m2d nit) |
| Prompts de LLM (pré-registro, leitura texto a texto, juiz estruturado, amostras) | ⚠️ (M2: juiz sem lista, laço; M3: uma amostra sem temperatura) |
| Logging/LGPD (só contadores; nada de perfil em resposta ou log) | ✅ |
| Testes (suítes do arquivo com md5, Node + mutantes) | ⚠️ (m2c; faltam X1–X4 e o caso de porte) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério | Resultado | Situação |
|---|---|---|
| Decisores no setor e porte ≥ 70 em ≥ 70% | 3/3 | **n = 3** (M3); 6 dos 10 aprovados da v3 dependem da regra do porte (M1) |
| Cargos sem decisão < 50 em ≥ 90% | 14/14 ✅ | — |
| `nota_sem_lastro` ≤ 30% | 1/37 ✅ | — |
| Nenhuma justificativa usando a falta de sinal | 36/36 ✅ | lido por mim |
| A copy só cita fato que está num gancho | 2 de 4 citam o trecho do `setor` | m5 |
| Nenhuma afirmação sem lastro passa pelo juiz | ❌ | 1 de 4, na 3ª tentativa depois de 2 reprovações (M2) |

## O que a 7.0/8.0/9.0 herdam (para o Tratamento registrar nos `0N_task.md`)

- **7.0** — Se o M1 for aceito, a coluna de porte da planilha deve usar o mesmo `porte_alcanca` do SQL (não o texto da faixa),
  para a dona ver o que a nota viu.
- **8.0**
  - A skill não pode oferecer "voltar para a v5" no meio de uma rodada enquanto o m2a não estiver resolvido.
  - A revisão 2 deve mostrar ao dono, ao lado da mensagem, o **trecho** do site que ela cita, para ele conferir a afirmação
    (o portão humano do M2).
  - O tamanho da edge depois das correções (m7).
- **9.0**
  - O desenho de medida da M3: regra de escolha pré-registrada, gente fora das 40, 2 amostras por pessoa, variação dentro da
    pessoa publicada.
  - A M-a com a redação decidida (setor, ou setor + porte).
  - Um caso de M-b com sinal (m1).
  - Ler cada copy contra o trecho e contra a **data** da página (M2).

## Efeito em produção agora

- **Rodadas abertas:** `70d52cec`, `c228c39f`, `500406c5` (`pontuada`) e `1582a91a` (`copy`). Só a `1582a91a` afeta alguém: os 4
  `copy_pronto` saem `ja_abordado_nesta_oferta` numa rodada nova de legado. O piloto `e57624d3` está abortado, e nenhuma tem
  campanha.
- **Custo parado:** `ob_cx_site_has_work()` e `ob_cx_enrich_has_work()` falsos, sem job aberto; o cron das 18:35 não teve
  trabalho.
- **Dado pessoal guardado:** as 4 mensagens prontas da `1582a91a` estão gravadas **com o primeiro nome** de quem receberia (e o
  nome da empresa). O SQL de encerramento do registro aborta a rodada, mas deixa os textos.

  *Recomendação:* no mesmo `begin … commit` da dona, `update ob_cx_round_items set copy = null, copy_md5 = null where round_id =
  '1582a91a-…' and status = 'copy_pronto'`, se o CHECK de fase permitir; senão, registrar como dívida LGPD da fixture. O mesmo
  vale para as notas e justificativas das 4 rodadas, que são cópias de pessoas reais feitas só para medir.
- **Nada fora do prefixo `ob_cx_`** mudou; a edge `ob-cx-ai` só é chamada pela skill, que ainda não roda em rede real (até a
  8.0).

## Opinião sobre as quatro perguntas do executor à dona

1. **Porte pela faixa: não.** "2-10" não alcança 10, e "51-200" não alcança 200.
   - Os mínimos coincidem com o topo dessas faixas, e a regra atual rebaixa o mínimo uma faixa inteira (M1).
   - A contagem do LinkedIn já está no banco e confirma: 6 dos 10 aprovados da v3 estão abaixo do mínimo.
   - Sugestão: o SQL decide (`porte_alcanca`), com a regra que a dona escolher. A conservadora é "piso da faixa ≥ mínimo, ou
     contagem ≥ mínimo quando a faixa só encosta".
2. **"Tech lead": só o do sistema legado.** A ambiguidade está na **oferta** ("Tech lead ou especialista do sistema legado"), não
   no prompt. A correção é a dona reescrever o item (oferta v4): "Tech lead do sistema legado (core, ERP, mainframe)". Se quiser
   o tech lead genérico, que seja um item à parte, de influência fraca. A oscilação da `4aa0de1b` (74/40/72) é em parte essa
   ambiguidade e em parte ruído (M3).
3. **Sede fora dos mercados: não pesar contra por si.**
   - Antes do "menor mínimo", usar o país da **localidade da pessoa** quando ele é mercado da oferta: é o caso da subsidiária
     brasileira de grupo sueco ou francês, comum na amostra.
   - Pesar contra só quando nem a sede, nem a pessoa, nem os países do site estão num mercado da oferta. Nesse caso, de forma
     determinística: "a empresa fora dos mercados" = o lado da empresa não encaixa (faixa 30–49), e nunca contraindicação.
4. **v3 ou v5: a v3, provisoriamente.** Com os números de hoje, é um empate (M3). A decisão de verdade vem depois de duas coisas:
   - setor e porte calculados no SQL, o que tira do prompt o bloco que custou a barreira na v4/v5;
   - uma medida na 9.0 com regra de escolha escrita antes, gente nova e 2 amostras por pessoa.

## Recomendações

1. **M1:** `ob_cx_porte_alcanca` + `porte_minimo_que_vale` no `ob_cx_pessoa`; prompt v6 lendo o código; caso na `049` com as 6
   linhas da tabela em fixture. Junto, o setor do cadastro calculado no SQL (a ressalva 1 do executor). Aguarda a resposta da dona
   à pergunta 1 para a regra; até lá, a conservadora.
2. **M2:**
   - o redator sem o `fato` (inverter o caso 34);
   - a URL fora do lastro;
   - o juiz estruturado com o trecho de cada afirmação, conferido pela edge;
   - a 3ª tentativa sem ganchos depois de 2 `juiz_sem_lastro`;
   - a regra de data;
   - os casos X1–X4 na `020`/`027`, com mutantes.

   Medir de novo com as 4 mensagens da amostra (US$ ~0,10).
3. **M3:** reescrever a justificativa da escolha (empate, v3 provisória) na `048e` (comentário), no CX-145 e no registro; e o
   desenho de medida na `09_task.md` (hoje `13_task.md`).
4. **m2:** os prompts nos eventos de lote, ou o congelamento na rodada; o prefixo por uso; os md5 dos vigentes na `049`.
5. **m1:** decisão da dona sobre o teto por faixa; caso de M-b com sinal na 9.0.
6. **m3, m5, m6:** projeção explícita no SQL; decidir "gancho" × "trecho do site"; barreira de código na justificativa.
7. **m4:** acertar o registro.
8. **LGPD da fixture:** limpar as mensagens prontas com primeiro nome junto do encerramento das rodadas.

## Veredito

**MUDANÇAS SOLICITADAS.** O que esta tarefa construiu está correto e provado byte a byte:

- o texto medido preservado com guarda;
- o ponteiro que falha fechado;
- o site na pessoa só com evidência;
- o `deep` da oferta sem laço;
- o M2 da 1.0 fechado.

Mas os três Major atacam o que a tarefa promete à dona.

- **M1:** a nota diz "encaixa no porte" para empresas que a própria faixa e a contagem dizem que não encaixam — 6 dos 10
  aprovados.
- **M2:** a copy pode afirmar paráfrase e notícia velha, e o laço de tentativas leva o juiz ao "sim".
- **M3:** a escolha do prompt foi apresentada como decidida pelas metas, quando os dados não a separam do acaso.

O M1 e o M2 precisam estar resolvidos antes da 9.0. O M3 é texto agora e desenho de medida na 9.0. Nenhuma correção pede chamada
paga além de uma re-medida pequena (US$ ~0,40 somando M2 e M3).

## Tratamento (22/10/2026, executor — decisões da sessão principal)

**Banco — três migrations novas** (nenhum objeto removido; só funções do prefixo `ob_cx_` e linhas novas em `prompts`/`prompt_configs`):

- **`ob_cx_nota_site_v2a_porte_alcanca`** ([`051`](../../051_ob_cx_porte_alcanca.sql), 19:21 UTC, `55246cdb…`, 11.248 bytes) — o porte
  calculado (M1), as chaves do site projetadas e o fato do gancho fora (m3, M2);
- **`ob_cx_nota_site_v2b_prompts_no_lote`** ([`052b`](../../052b_ob_cx_apply_prompts_lote.sql), `45cd3c47…`, 4.058 bytes) — o prompt
  usado no evento do lote (m2a), por **patch âncora-aborta** nos dois applies;
- **`ob_cx_nota_site_v2c_prompts_review`** ([`052`](../../052_ob_cx_prompts_review_6_0.sql), `6343758f…`, 16.852 bytes) — a nota **v6**, a
  copy **v3**, o juiz da copy **v3** e o ponteiro `stable` (M1, M2, m2d), com o EMPATE da `048e` registrado no cabeçalho (M3).

md5 de `schema_migrations` = arquivo nas três. As três foram ensaiadas antes num bloco que executa e desfaz (`raise` no fim). **Nove funções
mudaram desde a `051`, todas `ob_cx_`** (pelo `xmin`); o `ob_tick` continua `066a986c…`:

| Função | Antes | Agora | Prova |
|---|---|---|---|
| `ob_cx_pessoa` | `701a5e5f…` (`049`) | `7cd007b8…` = `051` | guarda de md5 na `051` + `diff` de corpo contra a `049`: só `mercado` via lateral, `porte_minimo`, `porte_alcanca` e o lateral novo |
| `ob_cx_site_da_pessoa` | `994a627d…` (`049`) | `4c41b0dd…` = `051` | guarda + `diff`: só a projeção de `setor`/`vende`/`publico`, `ob_cx_provas` nas evidências e nos ganchos |
| `ob_cx_score_apply` | `09f39c82…` | `04e12f66…` | patch da `052b`: md5 de antes, âncora única e md5 de depois conferidos **dentro** da migration; uma linha |
| `ob_cx_copy_apply` | `db125923…` | `8235c4c6…` | idem |
| `ob_cx_prompts_vigentes` | `21d841a4…` (`048e`) | `89b3c08f…` = `052` | `stable` agora |
| `ob_cx_porte_minimo`, `ob_cx_porte_alcanca`, `ob_cx_provas`, `ob_cx_prompts_do_lote` | — | `fa8619ca…`, `4686a2df…`, `8f32423f…`, `5c30bdc4…` = arquivos | novas; `search_path` fixo; ACL só `postgres` |

Prompts novos (md5 do texto = gerado do arquivo): `ob_cx_score_v6` `a94bb341…`, `ob_cx_copy_v3` `5c7bd1fd…`, `ob_cx_copy_juiz_v3`
`16ea5ae8…`. **Edge `ob-cx-ai` v9** = versão **13** da plataforma, `508e0069…`, **106.873 bytes**, `verify_jwt=false`, publicado = arquivo
byte a byte (`get_edge_function` salvo em arquivo e comparado em Python). Coube no MCP (~11 KB do teto).

| Achado | Feito | Prova |
|---|---|---|
| **M1** — o porte pela faixa que só encosta no mínimo; a contagem escondida | `ob_cx_porte_alcanca(faixa, contagem, mínimo)` — a regra da coordenação, **isolada numa função** (com a contagem, o número decide; só a faixa: piso ≥ mínimo `sim`, topo < mínimo `nao`, a que encosta/atravessa `nao_da_para_saber`, neutro; sem dado `nao_da_para_saber`) — e `ob_cx_porte_minimo` (o do mercado; sem mercado, o menor). A pessoa ganha `porte_minimo` e `porte_alcanca`; a **nota v6** (da v3) lê o código e não interpreta faixa | `049` caso 13 (as faixas e contagens da tabela do M1 em fixture); **remedida** nas mesmas 37: os 6 do M1 foram de 72–89 para **40–48**; nenhum dos 10 com `nao` ≥ 70; M-a 3/3, M-b 14/14, 0 sem nota |
| **M2** — paráfrase do fato e fato de 2021 aprovados na 3ª tentativa | (1) o redator **não recebe o `fato`** (o SQL já não o manda — `051` — e a edge usa `paraCopy`); (2) a **URL fora do lastro** (só o trecho) nas duas barreiras e no que os modelos veem; (3) **juiz estruturado** (`afirmacoes_empresa: [{afirmacao, trecho}]`, juiz v3) com o trecho conferido pela edge (`juiz_trecho_sem_lastro`); (4) a **3ª tentativa sem os ganchos**; (5) **`fato_datado`** (ano passado + palavra de novidade) na barreira e no texto do redator v3 | `020` 30 (X4), `027` 34 invertido, 36 (X1), 37, 39, 40, 41; mutantes; **remedida da copy**: 3 de 4 escritas, todas com lastro em UM trecho; a `3d97a40a` saiu **sem copy** (3× `termo_sem_lastro`) em vez de com o fato de 2021 |
| **M3** — v3 × v5 dentro do ruído | registrado como **EMPATE** no `INTEGRACAO-site-6-0.md`, no README (CX-145) e no cabeçalho da `052` (o arquivo da `048e` não foi editado: o md5 dele é a prova de que é o aplicado); a `09_task.md` (hoje `13_task.md`) herda o desenho da medida (regra escrita antes, gente fora das 40, 2 amostras por pessoa, variação dentro da pessoa publicada, a M-a com a redação decidida) | os três textos; `09_task.md` (hoje `13_task.md`) |
| **m1** — sinal pode levar acima de 70 quem está em faixa de falta de dado ou de um lado só | **registrado, sem código** — ponto aberto para a dona decidir na 9.0 com os números; a 9.0 herda um caso de M-b com sinal | `INTEGRACAO` (pergunta 4), README (Dívidas); na remedida, a `4d0f7c01` ficou em 48 |
| **m2** — o ponteiro sem registro, sem amarração ao uso, texto vigente sem md5, `immutable` | (a) a edge manda `prompts` em cada resultado e os applies gravam os distintos no evento do lote (`ob_cx_prompts_do_lote`); (b) o id tem o **prefixo do uso** na edge; (c) a `049` prende o md5 do **texto** de cada vigente e confere prefixo e `stable`; (d) o ponteiro é `stable` | `049` 11 e 15; `020` 32–33; `027` 42; **ao vivo**: os 4 eventos `pontuacao_lote` da `46d046ef` com `[{score: ob_cx_score_v6, score_juiz: ob_cx_score_juiz_v2}]` |
| **m3** — objetos crus ao redator | `ob_cx_site_da_pessoa` projeta as chaves (lista fechada = a do `paraLastro`); `ob_cx_provas` para evidências e ganchos | `049` caso 14 (o CHECK de hoje já recusa chave estranha; a projeção segura quando o esquema crescer) |
| **m4** — números do registro e a omissão das 2 reprovações | "33 pessoas (31 empresas) com ganchos e 6 com aderência"; a sequência `reprovado → reprovado → ok` da `3d97a40a` | `INTEGRACAO-site-6-0.md` |
| **m5** — "só gancho" × o que o prompt e a barreira aplicam | decisão da coordenação: **o lastro da copy sobre a empresa é o trecho de um gancho OU das evidências de `setor`/`vende`/`publico`** — a `06_task.md` diz isso; a copy (`paraCopy`) deixou de usar a evidência da aderência e o bom alvo | `027` 33 (a evidência da aderência deixou de ser lastro) e 41 |
| **m6** — código interno na justificativa | `codigo_na_frase` (snake_case, `empresa.site`, "nível alto/médio/baixo", "bom alvo", "gancho", "aderência") na barreira da nota **e** da copy; a v6 e a copy v3 o dizem no texto | `020` 31, `027` 38; mutantes; as 37 justificativas da v6 sem código |
| **m7** — edge perto do teto | informativo: **106.873 bytes** (~11 KB do teto do MCP); a 8.0 mede antes do deploy | README (Dívidas), `08_task.md` |

**Suítes do arquivo** (`query_logs`, `%ARQUIVO md5%`/`%PLACAR%`, 22/10 19:38–19:50 UTC, **uma tentativa cada**, nenhuma vermelha): `049`
**15/15** (`bb0c058c…`, 34.962 B), `040` **36/36** (`6e75e794…`; o md5 novo do `ob_cx_site_da_pessoa`), `018` **28/28** (`ec3108fa…`),
`025` **35/35** (`5df4e165…`), `044` **12/12** (`117d8cd6…`), `045` **17/17** (`b578928a…`), `006` **12/12** (`a01cdab4…`). **Node**
(contra o `index.ts` = publicado): `020` **45/45** com **58/58** mutantes; `027` **43/43** com **70/70** mutantes — os 16 mutantes novos
instrumentados um a um: cada um cai pela asserção que o nomeia, sem crash.

**A remedida** (rodada de teste `46d046ef`, pré-registro às 19:51 UTC antes da 1ª chamada; números no `INTEGRACAO-site-6-0.md`): nota v6
**0/37 sem nota**, M-a **3/3**, M-b **14/14**, M-d ok, **M-porte 0 de 10**; 5 aprovados (eram 10 na v3) — os 3 `D_in`, a `0f4b59c2` e a
`71a0bb09` ("Tech Lead de Soluções": 40 → 72, a pergunta 2 da dona). Copy v3 + juiz v3: 3 de 4 escritas, nenhuma afirmação sem lastro em UM
trecho; a `3d97a40a` sem copy. **US$ 0,1881**; a tarefa inteira, **US$ 2,0615** de US$ 3.

**Não feito, por decisão:** encerrar as rodadas de teste e apagar as mensagens com primeiro nome (o conector recusou o `UPDATE`; a
coordenação faz com a autorização da dona) — **um bloco de SQL** que encerra as **cinco** (as 4 da amostra + a `46d046ef`) **e** apaga o
texto das 7 mensagens de teste, com a prévia das contagens antes e a conferência antes do `commit`, **ensaiado com rollback** (5 abortadas,
0 texto), está no `INTEGRACAO-site-6-0.md`. A variante da regra do porte que o review sugeriu (a faixa primeiro, a contagem só na faixa que
encosta) **não** foi aplicada — a coordenação mandou a outra, e na amostra a diferença é uma pessoa (`d14f8220`: faixa 11-50, contagem 6).

**O que a 7.0/8.0/9.0 herdam** está nas seções "Herdado do review da 6.0" de cada `0N_task.md`.
