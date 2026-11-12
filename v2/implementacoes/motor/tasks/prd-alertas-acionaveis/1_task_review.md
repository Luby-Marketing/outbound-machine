# Review: Task 1.0 - Classificação de bounce e base de eventos

**Revisor**: AI Code Reviewer
**Data**: 2026-11-06
**Arquivo da task**: 1_task.md
**Status**: APROVADO COM AJUSTES

## Resumo

A tarefa criou `ob_bounce_categoria` (régua de 7 regras, `immutable`) e `ob_email_bounces` (bounces do intervalo com
categoria, domínio, campanha e caixa), publicadas pela migração `20261106031804`. O que está no ar é o que está no
espelho, byte a byte. A suíte passa (72/72) quando eu a rodo, e não deixa resíduo. Os 6 mutantes do executor aparecem
nos logs, cada um morto por asserções próprias. Fiz uma classificação independente dos 90 dias: ela concorda com a
função em 1.858 de 1.868 bounces, e as 10 diferenças são as duas revisões declaradas. Junção, LGPD, grants e custo
estão corretos.

O achado que pede ajuste é de regra, não de código. A regra 4 joga em `invalido_dominio` a família de expiração do
**Exchange Online do destinatário** (`5.4.315/316/317 Message expired, …`). Os dados dizem o contrário: 10 de 10
endereços dessa família tinham entrega **antes** do bounce e 9 de 10 tiveram entrega **depois**. Essa categoria
dispara a supressão do domínio inteiro (4.0) e alimenta o limite de inválido por campanha (3.0), então precisa ser
corrigida antes que alguém a consuma. Hoje nenhuma função a usa. Há ainda um furo de teste (o "diagnóstico em texto"
do formato antigo não é provado) e cinco ajustes baixos.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Publicado = espelho | `md5` do trecho do `.sql` (LF, a partir da linha 177) × `schema_migrations.statements` da `20261106031804`; `md5(prosrc)` × trechos entre `$fn$` | 5.947 chars, `7a2b4f9051647b775c1dafb980aefcd4` nos dois; `prosrc` `f60a594e…` e `0e5644bb…` iguais ao arquivo; arquivo sem CRLF |
| Atributos | `pg_proc` | categoria: `i`, `parallel safe`, `search_path=""`, não secdef. bounces: `s`, secdef, `search_path=public`. As duas com ACL `{postgres=X/postgres,service_role=X/postgres}` (mesmo padrão de `ob_engine_alerts`, `ob_alert_reconcile`, `ob_bounce_watch`) |
| Suíte | envelope `do $wrap$ … execute v_src … exception … md5(v_src)` com o arquivo inteiro | `[ARQUIVO md5=3f70578b2157b2bae2c8abb6df548a09 bytes=28105] PLACAR {"ok": true, "asserts": 72, "falhas": [], "ms_7d": 17.4, "outro_90d_pct": 9.53}` às 03:44:58 UTC. O md5 é o do `md5sum` do arquivo |
| Resíduo | contagem de `%alertas01%` / `_alertas01_fx` em `email_events`, `email_outbox`, `ob_campaigns`, `ob_leads`, `ob_suppression`, `ob_enrollments` | 0 em todas |
| Mutantes | `query_logs` (`postgres_logs`, `%RODADAS%`, `%3f70578b%`), 03:28:14 UTC | M1 C16+E07 · M2 E25 · M3 E14 · M4 E22 · M5 I01,I06–I11,D01,D02 · M6 I03,I07,I14. Todos caem por asserção além da P01 |
| Gatilho em `email_events` | `trg_apply_email_event_v2` → `apply_email_event_v2` | só toca `outbound_messages`/`people` quando o evento tem esses ids; a fixture não tem. A suíte não mexe em linha viva |
| Reclassificação | classificador meu (regex própria, `ilike`, sem as funções novas) sobre `payload.data.bounce` | ver tabela abaixo |
| Custo a quente | `do` com `clock_timestamp()` | 7 d: 22,8 / 11,1 ms (150 linhas) · 30 d: 46,2 / 41,9 ms (722) · 90 d: 108,4 ms (1.868). O frio do executor (400,6 ms / 1,32 s / 3,5 s) está no log das 03:15:57 |

**Reclassificação independente.** Usei a mesma janela do diagnóstico (06/10 21h → 05/11 21h UTC, 714 bounces):

| Categoria | Diagnóstico 05/11 | Meu classificador | Função | Leitura |
|---|---|---|---|---|
| inválido inexistente | 188 | 187 (só Permanent) | 190 | +3 = Transient 5.1.1 (regra 6) |
| inválido domínio | 315 | 274 | 274 | os 41 que faltam são "Hop count exceeded" (5.4.14 ×32, 5.4.12 ×9): 274 + 41 = 315 |
| bloqueio | 175 | 181 | 181 | +6 = "550 blocked" ×3 e "Administrative prohibition … envelope blocked" ×3 |
| caixa cheia + outro | 3 + 34 | 3 + 69 | 69 | a função põe caixa cheia em `outro` e tira os 3 da regra 6 |

Em 90 dias a função dá 604 / 582 / 504 / 178 (`outro` 9,53%). Contra o meu classificador, as diferenças são só os 9
da regra 6 e 1 "sender rejected", que eu não tinha previsto. A conta do executor fecha. Só não dá para conferir a
regra que o diagnóstico de 05/11 usou: a consulta original não está em `pg_stat_statements`. O "315 = 274 + 41" exato
é o indício mais forte de que ele somou o hop count a domínio. A tabela do próprio contexto também se contradiz: diz
34 "outros", incluindo hop count, mas só o hop count soma 41 na janela.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---|---|---|
| `v2/implementacoes/motor/alertas_01_bounce_categoria.sql` (espelho = migração `20261106031804`) | ⚠️ Problemas | 1 alto (A1), 3 baixos (B2, B3, B4) |
| `v2/implementacoes/motor/alertas_01_bounce_categoria.test.sql` | ⚠️ Problemas | 1 médio (M1), 2 baixos (B1, B5) |
| `v2/implementacoes/motor/tasks/prd-alertas-acionaveis/1_task.md` | ✅ OK | 0. Os números conferem; ajustar o texto se a A1 mudar a contagem |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. Nenhuma função consome as duas ainda, e nada escreve em tabela.

### 🟠 Problemas Altos

**A1. A regra 4 classifica como "domínio morto" a expiração do Exchange Online do destinatário, que é de domínio vivo.**
`alertas_01_bounce_categoria.sql:204-207` (casos C13 e C22 da suíte, `.test.sql:98-100` e `:123-125`).

O texto `550 5.4.317 Message expired, cannot connect to remote server` (e os irmãos `5.4.315 … connection timed out`
e `5.4.316 … connection refused`) não vem do Resend/SES. Vem do Exchange Online **do destinatário**, que já aceitou a
mensagem no MX dele e não conseguiu repassá-la ao servidor seguinte (on-prem ou conector). O MX respondeu, então o
domínio está vivo por definição. A expiração do SES, que é a que diz "não achei o domínio por 14 h", tem outro
formato: `550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS …>`. A regra 4
aceita os dois porque procura só `message expired` + `cannot connect|connection timed out|connection refused`.

Evidência (90 dias; entregas por `email.delivered`, mesmo endereço em minúsculas, 125 dias):

```sql
-- família por código e entrega do MESMO endereço antes/depois do bounce
... case when d ~ '5\.4\.31[5-7]' then 'exo 5.4.315-317'
         when d ilike '%hop count%' then 'hop'
         when d ilike '%establish connection%' and d ilike '%expired%' then '4.4.1'
         when d ilike '%lookup DNS%'           and d ilike '%expired%' then '4.4.0' end
```

| Família | Bounces | Endereços | Entregue antes | Entregue depois |
|---|---|---|---|---|
| **EXO 5.4.315/316/317** (hoje `invalido_dominio`) | 52 | 10 | **10** | **9** |
| hop count (hoje `outro`) | 90 | 21 | 21 | 20 |
| 4.4.0 DNS do SES (`invalido_dominio`) | 338 | 76 | 19 | 2 |
| 4.4.1 conexão do SES (`invalido_dominio`) | 166 | 41 | 4 | 2 |
| Permanent (`invalido_inexistente`), para comparar | 595 | 595 | 237 | 5 |

Por domínio dá o mesmo resultado:
- 5.4.317: 9 de 9 domínios com entrega nos 30 dias antes e depois do 1º bounce;
- 5.4.315: 3 de 3 antes e 2 depois;
- 5.4.316: 1 de 1 antes e depois.

O DNS do SES, ao contrário, é morte de verdade: dos 29 domínios em que o DNS que falhou é o do próprio
destinatário, só 1 teve entrega depois do último bounce. Os MX `pphosted.com` e o "DNS for >" vazio não têm
nenhuma.

Impacto nos consumidores:
- **3.0 (inválido por campanha):** em 30 dias foram 20 desses bounces. "AI Implementation - Manufacturing - US -
  Set/26" tem 6 dos seus 11 inválidos vindos dessa família; ICP A Legacy-Bound, 6 de 62; Sem Porte, 8 de 185.
- **4.0 (supressão do domínio inteiro na 1ª ocorrência):** quem segura é só a exceção do RF-13 (entrega nos últimos
  30 dias). Neste histórico ela pegaria os 10 domínios, mas ainda não existe, e qualquer domínio dessa família que
  fique 30 dias sem entrega seria suprimido inteiro.

O hop count, que o executor manteve em `outro`, é a mesma doença (roteamento do Exchange do destinatário). Os
números são quase iguais. Deixar um em `outro` e o outro em `invalido_dominio` é incoerente.

Correção sugerida: a regra 4 deixa de aceitar o código 5.4.3xx do Exchange do destinatário.

```sql
when x.t = 'transient'
 and x.d ~* '(message expired|unable to deliver in|exceeded max time)'
 and x.d !~ '(^|[^0-9.])5\.4\.3[0-9]{2}'      -- expiração do Exchange do destinatário: o MX dele aceitou
 and x.d ~* '(lookup dns|dns lookup|dns query failed|…|could not find a mail server)'
  then 'invalido_dominio'
```

O que vem junto com a correção:
- C13 e C22 passam a esperar `outro`, mais um caso para 5.4.316 e um para 5.4.312 (`Message expired, DNS query
  failed`, 1 em 150 dias, mesma origem).
- Um mutante sem a exclusão, que tem de cair por C13/C22.
- Remedir: `outro` vai a ≈12,3% dos 90 dias (178 + 52 = 230 de 1.868), acima do teto de 10% da subtarefa 1.2. **Essa
  é uma decisão para a Karime:** aceitar o `outro` de ~12%, sabendo que 142 dos 230 são roteamento do destinatário
  (hop count + EXO), ou criar a regra que ela preferir. O teto foi um sinal de sanidade, não um requisito do PRD
  (RF-05).

### 🟡 Problemas Médios

**M1. A suíte diz que prova o `diagnosticCode` em texto do formato antigo, mas nenhuma asserção depende disso.**
`.test.sql:253-261` (ev2) e asserção I08 (`:303`); ramo `when 'string'` em `alertas_01_bounce_categoria.sql:255`.

O ev2 é `type: Permanent`, e a regra 1 decide antes de olhar o diagnóstico. Sem o ramo `when 'string' then j.bb ->>
'diagnosticCode'`, o `diag` vira nulo e a categoria continua `invalido_inexistente`. A própria C18 ("Permanent sem
diagnóstico" → `invalido_inexistente`) prova isso. I07 e I09 também não leem o diagnóstico. A I08 prova que
`bounce.*` na raiz é lido, mas não que o diagnóstico em texto é lido. A tarefa exige ler os dois formatos, e o
cabeçalho da suíte (`:23-24`) promete o texto. Hoje não há nenhuma linha no formato antigo (5.155 de 5.155 em
`data.bounce`, todas com `diagnosticCode` em lista), então o risco é de regressão, não de produção.

Correção sugerida:
- Pôr no formato antigo um evento `Transient` cujo diagnóstico em texto decida a categoria. Por exemplo, ev6 com
  `'bounce', {'type':'Transient','subType':'General','diagnosticCode':'smtp; 550 5.7.1 blocked'}` e esperado
  `bloqueio`.
- Acrescentar o mutante M7 (sem o ramo `'string'`), que tem de cair por essa asserção.

### 🟢 Problemas Baixos

**B1. Duas asserções provam menos do que o nome diz.** `.test.sql:350-363` (D04) e `:279-281`/`:374` (T01).
- A D04 compara a contagem por campanha da função com uma consulta que usa **a mesma junção**
  (`email_outbox.resend_email_id` → `ob_enrollments`). Ela pega duplicação e filtro trocado, mas não uma chave de
  junção errada. Conferi a chave por fora: 1.863 dos 1.866 bounces de 90 dias casam por `resend_email_id` e 0 casam
  por `email_outbox.provider_message_id`. Hoje a chave está certa.
- A T01 mede só a chamada a quente. O frio de 400,6 ms (80% do limite) está fora da suíte, nos logs.

Sugestão: chamar a D04 de regressão da junção e não de contagem independente, ou comparar com
`email_outbox.bounced_at` não nulo. Na T01, registrar que é a quente.

**B2. A regra 5 ("qualquer X.7.X") põe em "bloqueio do destinatário" falhas que são do nosso lado ou de roteamento.**
`alertas_01_bounce_categoria.sql:208`.

Em 90 dias, cerca de 29 dos 504 bloqueios (≈6%) são desse tipo:
- **DMARC do nosso remetente:** `5.7.509 … sending domain lubysoftware.com does not pass DMARC` 7×, `.tech` 2×,
  `nearsmarter.com` 1×, mais 3 rejeições genéricas por DMARC;
- **relay negado com código 5.7:** `554 5.7.1 Relay access denied` 2× e `5.7.367 not permitted to relay` 3×. O mesmo
  fenômeno **sem** código 5.7 ("Please turn on SMTP Authentication", "Open relay not allowed") vai para `outro`
  (17×: 12 + 5). É a incoerência que o próprio cabeçalho registra na linha 51;
- **limite do tenant:** `5.7.233 tenant has exceeded its daily limit` 4×;
- **outros casos de endereço que não recebe:** "unmonitored email address" 4× e "Internal Domain Delivery Only" 3×.

O DMARC é o que mais importa: é acionável e a ação é no nosso DNS, não na lista. Para um PRD de alertas
acionáveis, ele não deveria sair escondido como "o destinatário bloqueou".

Sugestão (sem mudar as 4 categorias): na 3.0, mostrar no detalhe do alerta de bloqueio quantos são
`does not pass DMARC`. Ou criar uma regra antes da 5 que mande o DMARC do remetente para `outro`, com aviso
próprio. Decisão de produto, de baixo volume.

**B3. A `caixa` de bounce fora do motor é o `from` cru do evento e pode ser de terceiros.**
`alertas_01_bounce_categoria.sql:247-249`.

Dos 3 bounces fora do motor em 90 dias:
- 2 têm remetente de terceiros: `email.plaid.com` (12/08) e `relacionamento-ifoodbeneficios.ifood.com.br` (16/09).
  Provavelmente são mensagens repassadas pelo Resend;
- 1 é de uma caixa `luby.com.br` que não está em `email_senders`.

Nenhuma das 5 caixas fora do motor desde junho é remetente do motor, e nenhuma é endereço de lead (conferido contra
`ob_leads`). O contrato está certo (fora do motor conta para a conta, não para a campanha). O risco está na 3.0 ou
num resumo tratar esse campo como "caixa do motor".

Sugestão: dizer isso no comentário da função, ou devolver `caixa` nula quando não houver `email_outbox` e deixar o
`from` num campo à parte.

**B4. Janela nula vira conjunto vazio em silêncio.**
`alertas_01_bounce_categoria.sql:263-264`.

`ob_email_bounces(null)` ou `p_ate => null` devolve zero linhas, sem erro. Um detector que receba `p_agora` nulo leria
0% de bounce e fecharia o alerta como "resolvido". É a lição do `CLAUDE.md` sobre fallback silencioso.

Sugestão: a 3.0 recusa `p_agora` nulo. Se preferir resolver aqui, trocar para plpgsql com
`if p_desde is null or p_ate is null then raise exception …`.

**B5. A fixture carrega dois identificadores copiados de bounces reais e usa domínios de exemplo registráveis.**
`.test.sql:75` (token Mimecast `TBmZ4_YyMEuteQ_lG52nig.us96`) e `:69`/`:78` (id de rastreio `08DF2DE707C62144`).

Cada um casa com exatamente 1 linha de `email_events`. Quem tem acesso ao banco chega daí ao destinatário real. Os
domínios `exemplo.com`, `exemplo.io`, `exemplo-morto.com` e `blocked-spam-policy.com` não são reservados. Nenhum
endereço de lead aparece nos arquivos: o `grep` de `@` só acha `.invalid` e os marcadores `<email>`/`...`. O
`lubysoftware.com`/`.tech` do cabeçalho é domínio nosso.

Sugestão: trocar por tokens sintéticos e por `.example`/`.invalid` (RFC 2606). Isso não muda o que os casos provam.

## Pontos de atenção pedidos

| Ponto | Resultado |
|---|---|
| Dois formatos de payload | `coalesce(nullif(data.bounce,'null'), bounce)` está certo, e I07/I08 provam a leitura na raiz. O diagnóstico em texto não é provado (M1). Em produção, 5.155 de 5.155 estão em `data.bounce`, todos em lista |
| Bounce fora do motor | `left join`, `campaign_id` nulo: I06 na fixture e 3 casos reais em 90 dias. Nenhum `email_outbox` sem matrícula (a FK é `on delete cascade`, então lead apagado some do outbox e o bounce passa a contar como fora do motor, o que é coerente com o contrato) |
| Duplicidade na junção | impossível: `email_outbox_resend_email_id_key` é único, e `ob_enrollments`/`email_senders` entram pela PK. `ob_email_bounces('2026-06-01')` dá 5.155 linhas e 5.155 `event_id` distintos. `uq_email_events_dedupe_key` impede evento repetido |
| `immutable` honesto | só usa `lower`, `btrim`, `coalesce`, `regexp_replace` e `~*`, todos imutáveis, sem tabela e sem `now()`. O `set search_path=''` impede a função de ser embutida na consulta (≈45 µs por linha, aceitável). Se um dia ela for para índice ou coluna gerada, toda revisão de regra exige `REINDEX` |
| Custo frio × quente | dentro do limite: a quente 11–23 ms para 7 dias, a frio 400,6 ms. O custo frio é leitura do `payload` (TOAST). Para a 3.0: chamar uma vez por rodada e agrupar, porque a função não é embutida e um `where campaign_id = …` não desce para dentro dela |
| LGPD | a função devolve só o domínio do destinatário (I14 confere que não há `@` nem maiúscula em 90 dias). Nenhum e-mail de lead nos arquivos. Só os dois tokens reais da B5 |
| Asserções pelo motivo errado | I08 (M1), D04 e T01 (B1), C13/C22 afirmam a classificação da A1 |
| Hop count em `outro` | defensável: 19 de 19 domínios e 21 de 21 endereços com entrega antes, 20 de 21 depois. Não é domínio morto nem endereço inválido |
| Bloqueio ampliado × inválido | o que a ampliação pegou além do texto do contexto: "(…:blocked)" 99, URL listada na invaluement 20, "Administrative prohibition" 9, "550 blocked" 6, "sender rejected" 1, DMARC 1. Nada disso é endereço inexistente. No sentido contrário, nenhum Permanent tem palavra de bloqueio, e nenhum bloqueio tem código 5.1.x além do "sender rejected", que é do remetente. Os desvios estão na B2 |

## ✅ Destaques Positivos

- **Espelho honesto:** `statements[1]`, `prosrc` e arquivo batem por md5, em LF, e o cabeçalho diz de onde até onde
  o arquivo é o publicado.
- **Endereço mascarado antes das regras:** sem isso, "blocked.policy@…" no texto de um hop count viraria bloqueio. M1
  prova que a máscara importa (C16, E07).
- **Regra 4 exige a expiração:** "Failed to establish connection, will retry" sozinho não suprime domínio (E25, M2), e
  o 5.4.310 com domínio vivo foi deixado de fora com prova de entrega.
- **Conta fechada linha a linha:** a diferença contra o diagnóstico de 05/11 fecha, e eu a reproduzi com um
  classificador próprio.
- **Suíte bem montada:** termina em `raise`, recusa o "ok" com contagem diferente de 72, roda pelo envelope de bytes,
  tem mutantes cada um com asserção própria e não deixa resíduo.
- **Grants e atributos** no padrão do detector, com o `revoke` explícito de `anon`/`authenticated`, que o default ACL
  daria.
- **Nada consome as funções ainda.** Corrigir a A1 agora não custa nada em produção.

## Conformidade com Padrões

| Padrão | Status |
|---|---|
| Convenções do repo (`CLAUDE.md`, "Princípios" do `tasks.md`) | ✅ Tudo via MCP no `pbvjsixlqnuzcnqahbxu`, ensaio antes de publicar, espelho em `motor/`, suíte `do $suite$ … raise`, sem `DELETE` |
| SQL/Postgres (`supabase-postgres-best-practices`) | ✅ Índices usados (`idx_email_events_type_time`, `email_outbox_resend_email_id_key`), volatilidade correta, `security definer` com `search_path` fixo e tudo qualificado |
| Regras de negócio (RF-05, `contexto-e-decisoes.md`) | ⚠️ A1 (EXO 5.4.31x como domínio morto) e B2 (DMARC como bloqueio do destinatário) |
| Lições do `CLAUDE.md` (fallback silencioso) | ⚠️ B4 |
| LGPD | ✅ Só domínio na saída e nenhum lead nos arquivos (B5 é ajuste fino) |
| Testes | ⚠️ M1 e B1. O resto está sólido: 72/72, 6 mutantes, zero resíduo |

## Recomendações

1. **A1, antes da 3.0:** excluir `5.4.3xx` da regra 4, ajustar C13/C22, acrescentar 5.4.316/5.4.312 e o mutante,
   remedir, republicar pelo padrão âncora-aborta, espelhar e atualizar `prosrc` md5 na P01. Levar à Karime a decisão
   sobre o `outro` de ~12,3%.
2. **M1:** um bounce no formato antigo cujo diagnóstico em texto decida a categoria, mais o mutante M7. Cabe na mesma
   republicação.
3. **B1–B5:** junto da republicação. B4 e B3 podem ficar como requisitos de entrada da 3.0.
4. **Para a 3.0 e a 4.0 (observação, fora do escopo da 1.0):** bounce soft se repete no mesmo endereço porque
   `ob_stop_on_bounce` só para o hard:
   - hop count: 90 bounces em 21 endereços;
   - EXO: 52 em 10;
   - um único endereço com 9 "MailboxFull … inactive";
   - outro endereço com 9 Transient 5.1.1. A regra 6, que tirou o `outro` de 10,07% para 9,54%, se apoia nesse
     endereço só.

   A taxa por evento infla com isso. Vale decidir na 3.0 se o limite conta eventos ou endereços, e na 4.0 se N soft
   no mesmo endereço suprime o endereço.

## Veredito

**Aprovado com ajustes.** O código está certo, publicado e espelhado, e a suíte e os números se sustentam quando
refeitos por fora. Antes que a 3.0 ou a 4.0 leiam `invalido_dominio`, é preciso corrigir a A1: a família 5.4.315–317
do Exchange do destinatário não é domínio morto, e com ela entram 52 bounces de endereços que recebem e-mail. A
correção move o `outro` para cerca de 12%, e a Karime decide se isso é aceitável. O M1 entra na mesma republicação.
Os baixos podem ir juntos ou virar requisito de entrada da 3.0.

## Ajustes aplicados

Executor, 06/11/2026, por decisão do orquestrador. Tudo republicado numa migração nova, sem DROP:
`20261106035837` `alertas_01b_bounce_categoria_ajustes`, com `create or replace` das duas funções. Ela só aplica se
o corpo no ar ainda for o da v1: a guarda confere `md5(prosrc)` `f60a594e…`/`0e5644bb…` no início.

| O quê | Evidência |
|---|---|
| Publicado = espelho | `statements[1]` md5 `1fe281214d45f8641449ac6faecef7fa` (7.653 caracteres) = `motor/alertas_01_bounce_categoria.sql` da linha 220 ao fim, em LF |
| `prosrc` no ar | `ob_bounce_categoria` `0b00db0a56c8a528cb9c69caf87857cb`; `ob_email_bounces` `5ad0a0cb04f6196bcb24e85cf41ecbdd`. Os dois iguais ao md5 do texto entre `$fn$` no arquivo |
| Atributos | categoria: `sql`, `i`, parallel safe, `search_path=""`. bounces: agora `plpgsql`, continua `s`, secdef, `search_path=public`. ACL das duas `{postgres=X/postgres,service_role=X/postgres}`; anon e authenticated sem EXECUTE |
| Suíte | envelope com os bytes do arquivo (md5 `b553aa88188a56124e7aa8dc211cde97`, 31.918 caracteres): `ok`, **79/79** |
| Mutantes | 10 na mesma chamada, todos mortos por asserção própria além da P01. M1–M6 como antes. M7 sem o ramo `'string'` → I15. M8 regra 4 sem a exclusão 5.4.3xx → C13, C22, E26, E27. M9 junção por `o.provider_message_id` → I02, I05, D03, D04. M10 sem a guarda da janela → J01, J02, J03 |
| Resíduo | 0 linhas de fixture em `email_events`, `email_outbox`, `ob_campaigns` e `ob_leads` depois das rodadas |

**A1 (alto): aplicado.**
- A regra 4 ganhou `and x.d !~ '(^|[^0-9.])5\.4\.3[0-9]{2}'`. A expiração 5.4.312/315/316/317 do Exchange do destinatário passa a `outro`.
- C13 (5.4.317) e C22 (5.4.315) passam a esperar `outro`.
- Casos novos:
  - E26 (5.4.316) e E27 (5.4.312) → `outro`;
  - E28: a mesma frase "Connection timed out" na expiração do SES continua `invalido_dominio`.
- Números da v2:
  - 90 dias: 604 / 532 / 504 / **231**. `outro` = **12,35%**, eram 9,53%; os 53 do 5.4.3xx mudaram de categoria.
  - Janela do diagnóstico: 190 / 254 / 181 / 89.
  - 30 dias: 194 / 258 / 183 / 90.
  - A tabela de casos e a comparação no cabeçalho do espelho estão atualizadas.
- O critério 1.2 ficou `[~]` no `1_task.md`, com o número e a causa: 143 dos 231 são roteamento do Exchange do destinatário (hop count 90 + 5.4.3xx 53). Não foi criada regra para baixar o número.

**M1 (médio): aplicado.** Fixture nova `ev6`, no formato antigo (`bounce.*` na raiz), `Transient` e `diagnosticCode` em
texto `'smtp; 550 5.7.1 blocked'`. A asserção I15 espera `bloqueio` e fora do motor. Sem o ramo `'string'`
(mutante M7), ela cai: deu `outro`.

**B1: aplicado.**
- A D04 agora resolve a campanha de cada evento por subconsultas escalares sobre `email_events`, sem a junção da função. A subconsulta escalar também daria erro se a chave casasse mais de um envio. O M9 (chave de junção errada) derruba D03 e D04.
- A T01 passou a ser "a quente". O cabeçalho do `.sql` diz que o frio não é forçável na suíte e registra os números a frio: 401 ms para 7 dias, 1,32 s para 30 dias, 80% do limite.

**B2: documentado.** No cabeçalho do espelho, em "Limitações conhecidas":
- cerca de 29 dos 504 bloqueios de 90 dias (~6%) são do nosso lado ou de roteamento: DMARC do remetente, relay com código 5.7, limite do tenant, endereço que não recebe;
- sugestão para a 3.0: destacar o DMARC no detalhe do alerta de bloqueio.

A regra não mudou.

**B3: documentado.**
- No cabeçalho e no comentário da função: fora do motor, a `caixa` é o remetente cru do evento e pode ser de terceiros (2 dos 3 casos de 90 dias).
- A 3.0 não deve tratar esse campo como caixa do motor quando `campaign_id` for nulo.

**B4: aplicado.**
- `ob_email_bounces` virou plpgsql. Se `p_desde` ou `p_ate` for nulo, ou se `p_ate < p_desde`, ela dá `raise exception 'ob_email_bounces: janela inválida (...)'` com errcode `22023`.
- Asserções J01 (`p_desde` nulo), J02 (`p_ate` nulo) e J03 (janela invertida), cada uma conferindo o errcode e o texto. O mutante M10 derruba as três.
- Custo a quente sem mudança: 7 dias 10,5–11,6 ms; 30 dias 43,1–44,1 ms.

**B5: aplicado.**
- Saíram da suíte o token Mimecast, o id de rastreio `08DF…`, os nomes de servidor `*PEPF*` e o `Reason: JFE…`. No lugar entraram identificadores sintéticos: `AAAA….us00`, `XX0PEPF00000000.namprd00`, `0000000000000000` e `JFE000000`.
- Também saiu o IP e porta do SES: no lugar, `198.51.100.57`, de TEST-NET-2.
- Os domínios de exemplo passaram a `.example`: `morto.example`, `sem-mx.example`, `hybrid.vivo.example`, `blocked-spam-policy.example` e `exemplo.example`.
- Endereços da fixture: só `.invalid`.

**Andamento:** `1_task.md` com `**Status:** concluída — 06/11/2026` e os md5 novos; `tasks.md` com `[x] 1.0`; INDEX
com "1.0 concluída em 06/11". Sem commit.
