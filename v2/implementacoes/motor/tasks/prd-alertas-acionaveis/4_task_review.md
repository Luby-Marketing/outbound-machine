# Review: Task 4.0 - Higiene a cada 10 min: supressão de domínio morto e aviso de reclamação de spam

**Revisor**: AI Code Reviewer
**Data**: 2026-11-06
**Arquivo da task**: 4_task.md (executada até a 4.4, parada no "sim" da Karime)
**Status**: APROVADO COM AJUSTES nas 4.1–4.4 · **a 4.5 (aplicar a carga e ligar o cron) não deve rodar como está**

## Resumo

O que foi ao ar é o que está no repo, byte a byte, e está inerte: nenhum cron, cursor vazio, zero linhas com
`origem`, zero `spam_complaint:` no log (conferido às 13:42 UTC). O código faz o que a techspec pede e está bem
feito. O cursor por `(created_at, id)` não perde empate. A margem de 1 min cobre o webhook. O disparo único
separa `secret_ausente`, `secret_lookup_failed` e `http_post_falhou`. Nada de e-mail de lead vaza (0 `@` em 1.875
diagnósticos reais). A suíte tem 45 asserções e os 24 mutantes morrem.

O problema está na premissa, não no código: **"bounce `invalido_dominio` = domínio morto" não vale para uma parte
grande dos casos.** Os domínios `lubysoftware.*` mandam pela região **sa-east-1** do Resend, e o `nearsmarter.com`
manda pela **us-east-1**. Vários domínios americanos não resolvem DNS a partir do Brasil, nem pelo SES de São Paulo
nem pelo 8.8.8.8/1.1.1.1 da máquina de trabalho, e resolvem e entregam normalmente a partir dos EUA:

| Domínio | Pela us-east-1 (enviados / entregues) | Pela sa-east-1 (enviados / entregues) | Na carga |
|---|---|---|---|
| `countyofsb.org` | 24 / **24** | 46 / **0** (46 bounces) | suprimir (duvidoso) |
| `hma.com` | 36 / **36** (até 29/09) | 94 / **0** (93 bounces) | suprimir (**"claramente morto"**) |
| `apexcrypto.com` | 6 / **6** | 3 / 0 | suprimir (duvidoso) |
| `conwayregional.org` | 6 / **6** | 1 / 0 | suprimir (duvidoso) |
| `conceptcompany.com` | 6 / **6** | 3 / 2 | exceção (só endereço) |

Dos 80 domínios que a carga suprimiria inteiros:

- **11** falharam também pela us-east-1: mortos dos dois lados;
- **4** entregam 100% pela us-east-1;
- **65** nunca receberam envio pela us-east-1: não há prova nem de vida nem de morte.

Nenhum dos 18 "duvidosos" voltou com bounce pela us-east-1.

A coluna "DNS hoje" do relatório foi medida do Brasil e tem o mesmo viés: o `hma.com` aparece como "DNS não
responde" e está na lista dos "62 claramente mortos". Hoje, do Brasil, `dns.google` e `cloudflare-dns.com` devolvem
`SERVFAIL — No Reachable Authority` para `hma.com`, `countyofsb.org`, `bpa.gov`, `essent.us` e `breadfinancial.com`.
Esse é o padrão de servidor de nomes que só responde a consulta vinda dos EUA. Não é domínio extinto.

Os ajustes, em resumo:

- **Altos (A1, A2):**
  - A1: a regra suprime domínio vivo quando a falha é da região de envio;
  - A2: o relatório pede uma decisão sobre uma lista com dados enviesados.
- **Médios:**
  - M1: o desfazer não tem memória, e a opção A ainda não existe no código;
  - M2: a exceção `entrega_recente` suprime endereços que estão funcionando;
  - M3: a rotina não tem vigia;
  - M4: a assinatura e os helpers ficaram fora da techspec.
- **Baixos:** B1–B6.
- **Decisões da Karime:** K1–K4.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Publicado = espelho | `md5(statements[1])` de `20261106130338` × trecho 1 do `.sql` (`awk`, LF) | `b00abba0774ca350c43a41b7393d0865` nos dois (40.638 car. / 41.116 bytes) |
| Corpos = declarado | `md5(prosrc)` no `pg_proc` | `eba54698`, `c9fb3a9d`, `dcafc4bc`, `16416f15`, `3e50bc4e`, `1da6ebeb`, `f8bf27d6`, `3c0b3c53`: iguais ao `4_task.md` e à P01. Guardas `ob_bounce_categoria` `0b00db0a` e `ob_alert_oneshot_claim` `f86af2ae` intocadas |
| Atributos e grants (ponto 5) | `prosecdef`, `proconfig`, `has_function_privilege`, `relacl`, `pg_policies` | 8 funções: nenhuma executável por `anon`/`authenticated`. 6 são `security definer`, com `search_path` fixo. Tabelas novas com RLS, sem `anon`/`authenticated` (mas ver B1). `ob_suppression`: ver B2 |
| Inerte | `cron.job`, cursor, `ob_suppression`, `ob_alert_log` às 13:33 e às 13:42 | 0 cron com `higiene`, cursor vazio, 0 linhas com `origem`, 0 `spam_complaint:`; `ob_dominios_publicos` = 134 |
| Suíte | `query_logs` (`postgres_logs`) e `md5sum` do arquivo (sem CR) | arquivo `555115a408e72350286e1e7699e212c8` (43.684 bytes) = o `suite_md5` ecoado pelo banco às 13:17:32 e às 13:22:05. **M0 45/45 nos dois lotes.** Antes disso, às 13:07, a versão de 44 asserções `d88c5092…` deu 44/44. Não rodei de novo: os corpos têm o mesmo md5 e o estado de que a P05 e a P06 dependem foi conferido acima |
| Mutantes | mesmos logs | 5 + 19 = **24 `"morto": true`**, `vivos=0`, cada um caindo pela asserção esperada além da P01 |
| `created_at` do evento (ponto 2) | `email_events`: default e diferença `created_at − event_ts` em 90 dias | `created_at` é `now()` da inserção, nunca igual a `event_ts`. Bounce chega até 19,9 h atrasado: o cursor por `created_at` o lê quando chega, sem perder nada |
| Margem de 1 min (ponto 2) | `pg_db_role_setting` | `authenticator`: `statement_timeout=8s`, `lock_timeout=8s`. A transação do webhook, via PostgREST, não passa de ~16 s: 1 min sobra |
| Região de envio (ponto 1) | `mcp__resend__list-domains` (só leitura) | `lubysoftware.com/.co/.tech/.com.br`, `luby.co`, `luby.com.br`: **sa-east-1**. `nearsmarter.com`: **us-east-1** |
| Domínio morto × região (ponto 1) | `ob_email_higiene_eventos` (90 d) ⋈ `email_outbox.resend_email_id` ⋈ `email_senders`, e entregas por região; `ob_email_higiene_carga(now()-90d, true)` para a decisão | ver a tabela do Resumo e o A1. `invalido_dominio` por envio: **sa 0,84%** (488 de 57.788) × **us 0,33%** (47 de 14.246) |
| DNS hoje, do Brasil | DoH `dns.google` e `cloudflare-dns.com`, tipo MX | `hma.com`, `countyofsb.org`, `bpa.gov`, `essent.us` e `breadfinancial.com`: SERVFAIL "No Reachable Authority". `fizit.biz`: REFUSED pelo Route 53 (delegação manca, morto de verdade). `sce.com`: MX Proofpoint |
| LGPD (ponto 4) | `ob_email_higiene_eventos` sobre os 1.875 bounces reais de 90 d | 0 diagnósticos com `@`; 0 com a parte local do endereço (≥ 4 caracteres) |
| Aviso de reclamação (ponto 3) | `ob_email_reclamacao_texto` sobre as 2 reclamações reais | "Reclamação de spam — Teste Wagner Signals", caixa `wagner@lubysoftware.co`, "2 de 10.819 envios (0,018%)". As duas pessoas foram suprimidas pelo webhook 0,07 s e 0,47 s depois (`reason='complaint'`): o texto não mente |
| Faixa de disparo único | corpo da claim e `edge-functions/ob-engine-alert/index.ts:235-299` | a claim não filtra `source`, então pega `ob_email_higiene`. A edge desenha `🔴 Ação — …` para `spam_complaint`; o cron 38 (`*/15`, `{}`) roda a faixa como retentativa |
| Provedor público faltando | `ob_leads` × `ob_dominios_publicos` | só `yahoo.co.in` (1 lead), como o executor disse |
| Resíduo meu | estado às 13:42 | só leitura e o ensaio da carga (que não grava). Nada mudou |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_04_higiene_email.sql` (espelho da migração) | ⚠️ Problemas | A1 (regra), M1 (desfazer), M3 (sem vigia), B1, B5 |
| `motor/alertas_04_higiene_email.test.sql` (45) | ✅ OK | B6 |
| `motor/alertas_04_higiene_email.mutantes.sql` / `.py` (24) | ✅ OK | 0 |
| `motor/alertas_04_higiene_email.ensaio_24h.sql` | ✅ OK | 0 (a consulta independente refaz a regra, e a regra herda o A1) |
| `motor/tasks/prd-alertas-acionaveis/4_carga_inicial_ensaio.md` | ❌ Crítico para a decisão | A2 |
| `motor/tasks/prd-alertas-acionaveis/4_task.md` | ⚠️ Problemas | A2 (a recomendação "62 + 18"), M4 |
| `motor/tasks/prd-alertas-acionaveis/techspec.md` | ⚠️ Problemas | M4 (linhas 48 e 78 desatualizadas) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum. Nada foi gravado em produção, e a rotina não roda sem o cursor.

### 🟠 Problemas Altos

**A1 — `invalido_dominio` mistura "domínio morto" com "inalcançável a partir da sa-east-1"; a rotina e a carga suprimem domínio vivo.**
`alertas_04_higiene_email.sql:419-455` (rotina) e `:585-652` (carga). A regra suprime o domínio no primeiro bounce de
`ob_bounce_categoria = 'invalido_dominio'`. Esse bounce é o `4.4.7 Message expired … <421 4.4.0 Unable to lookup
DNS for X>` ou o `Failed to establish connection`, depois de 14 h de tentativa. O texto é o mesmo nos dois casos:

- **domínio que não existe;**
- **servidor de nomes que não atende consulta vinda do Brasil.**

Evidência (90 dias):

- `countyofsb.org`, `hma.com`, `apexcrypto.com` e `conwayregional.org`: **100% entregues pela us-east-1, 0% pela
  sa-east-1.** Dentro do mesmo lote de envio, na mesma hora, o e-mail pelo `nearsmarter.com` entrega e o e-mail pelo
  `lubysoftware.*` volta 14 h depois.
- Dos 18 "duvidosos", nenhum teve bounce pela us-east-1. Os 11 que falharam pela us-east-1 estão todos entre os
  "claros".
- A taxa de `invalido_dominio` por envio é 2,5× maior na sa-east-1: 0,84% contra 0,33%. Isso é indício, não prova,
  porque as campanhas e os públicos diferem por remetente.

**O que a rotina fará depois da carga (pergunta 1).**

- Cerca de **80% do volume sai pela sa-east-1.** Um domínio americano que só aceita consulta dos EUA, alcançado por
  uma caixa `lubysoftware.*`, é suprimido inteiro no primeiro bounce.
- A exceção "entrega nos 30 dias" só o protege se o `nearsmarter.com` tiver entregado para ele no último mês. Foi o
  que salvaria `countyofsb.org` e `hma.com` em setembro, e é o que não os salva hoje (a última entrega pela us-east-1
  foi em 30/09 e 29/09).
- Depois de suprimido, o domínio não recebe mais nada, então nunca aparece a prova de vida. **A supressão é
  definitiva até alguém desfazer, e o desfazer não segura (M1).**
- No ensaio de 24 h a rotina já suprimiria o `hma.com`.

**Correção proposta** (antes de agendar o cron; decisão K2):

1. Tabela pequena `ob_email_regiao_envio(dominio_envio text primary key, regiao text not null)`, semeada com os 7
   domínios do Resend (6 `sa-east-1`, 1 `us-east-1`).
2. Em `ob_email_higiene_eventos`, devolver a região do envio: `email_outbox.resend_email_id = provider_message_id` →
   `email_senders.from_email` → domínio → região.
3. Em `ob_email_excecao_dominio`, um parâmetro novo para a região. Quando **todos** os bounces `invalido_dominio` do
   domínio vieram da sa-east-1, devolver `so_regiao_sa`: suprime só o endereço, e o domínio inteiro fica para quando
   a us-east-1 também falhar.

```sql
-- ob_email_excecao_dominio(p_grupo, p_ultima_entrega, p_ref, p_falhou_us boolean)
select case
         when p_grupo = 'luby' then 'dominio_luby'
         when p_grupo = 'revisado' then 'revisado_manual'            -- M1 / opção A
         when p_grupo is not null then 'provedor_publico'
         when p_ultima_entrega >= p_ref - interval '30 days' then 'entrega_recente'
         when not coalesce(p_falhou_us, false) then 'so_regiao_sa'    -- A1
       end
```

O custo dessa regra: um domínio morto de verdade, alcançado só pela sa-east-1, passa a custar um bounce por
endereço em vez de um por domínio. Para as matrículas em andamento isso não muda nada, porque o endereço que voltou
fica suprimido do mesmo jeito. Acrescentar mutante (`so_regiao_sa` → `null`) e asserção com fixture de `email_outbox`
em cada região.

**A2 — O relatório da carga (`4_carga_inicial_ensaio.md`) pede um "sim" sobre classes erradas.**

- A coluna "DNS hoje" foi medida do Brasil (resolvedor local, depois 8.8.8.8 e 1.1.1.1, que respondem pelo ponto mais
  próximo, em São Paulo). Ela repete o mesmo viés do SES de São Paulo.
- Na Lista 1, o `hma.com` ("DNS não responde", "recebia até 29/09 e desde então não tem DNS nem num resolvedor
  público") recebeu **36 de 36** e-mails pela us-east-1. `essent.us` (Essent Guaranty) e `breadfinancial.com` (Bread
  Financial) mostram hoje o mesmo SERVFAIL "No Reachable Authority".
- A recomendação da opção A ("suprimir os 62 claros") suprimiria os três.
- Na Lista 3, o caso destacado do `conceptcompany.com` ("hoje não tem DNS") também recebeu 6 de 6 pela us-east-1.

**Correção proposta:** refazer as listas com a coluna "região" (entregue / falhou / nunca enviado pela us-east-1) e
separar "DNS hoje" em resposta **autoritativa** e **sem resposta**:

- **Autoritativa** é NXDOMAIN, sem MX ou com MX nulo. Ela vale de qualquer lugar.
- **Sem resposta** é SERVFAIL ou tempo esgotado. Ela só vale se for medida de fora do Brasil.

Pelas contagens do próprio relatório, isso dá:

- **59 suprimir:**
  - os 57 "claros" com resposta autoritativa: 35 só site, 12 não existe, 6 MX nulo, 3 sem nada, 1 MX inválido;
  - `greatriverfcu.org`, que falhou 6 de 6 pela us-east-1;
  - `fizit.biz`, que o Route 53 recusa (REFUSED);
- **21 "revisado", só o endereço:** os 18 duvidosos, mais `hma.com`, `essent.us` e `breadfinancial.com`.

Se a Karime quiser certeza sobre os 21, a consulta de DNS precisa sair dos EUA: uma edge do Supabase, que roda em
`us-east-2`, faz DoH em 1 chamada por domínio. Essa sonda grava em `net._http_response` e é um passo à parte, que só
roda com o "sim" dela.

### 🟡 Problemas Médios

**M1 — O desfazer não tem memória, e a opção A ainda não existe no código.** `alertas_04_higiene_email.sql:706-735`
e `:256-274`.

- `ob_desfazer_supressao_dominio` só apaga a linha. Na carga, o domínio suprimido não tem os endereços suprimidos (só
  `type='domain'`). Depois do desfazer, os endereços que voltaram recebem de novo, voltam 14 h depois, e a rotina
  suprime o domínio outra vez. **Desfazer equivale a "mais um bounce".**
- A opção A do relatório pede a categoria "revisado manualmente", e ela não cabe hoje:
  - o CHECK `ob_dominios_publicos_grupo_check` só aceita `global/regional/brasil/luby`;
  - `ob_email_excecao_dominio` devolveria `provedor_publico` para qualquer grupo novo, o que é um rótulo falso no
    `detalhe` e na contagem.

**Correção:** numa migração antes da carga, `grupo` passa a aceitar `'revisado'` (`alter table … drop constraint …
, add constraint …`, sem `DROP` de objeto), com o ramo `revisado_manual` (acima). `ob_desfazer_supressao_dominio`
grava o domínio como `revisado`, na mesma transação, para o desfazer valer. A ordem da 4.5 fica:

1. a lista com os `revisado`;
2. a carga;
3. o cron.

Na ordem inversa, a rotina suprime um duvidoso antes de ele entrar na lista.

**M2 — A exceção `entrega_recente` suprime endereços que estão funcionando.** `alertas_04_higiene_email.sql:456-481`
e `:665-673`.

O RF-13 manda suprimir o endereço quando o domínio está vivo. Os dados mostram que, nesses domínios, a falha é do
domínio, por intermitência ou pela região, e não da caixa:

- em `mt.gov` (10 endereços, 76 entregas), 1 dos 4 endereços que voltaram recebeu depois do próprio bounce;
- em `flushingbank.com`, 1 de 1.

A carga suprimiria os 9 endereços para sempre, em todas as campanhas. É decisão de produto (K4):

- (a) manter;
- (b) só suprimir o endereço no 2º bounce `invalido_dominio` dele;
- (c) não suprimir nada e só contar.

Com o A1 no ar, a opção (b) é a mais coerente.

**M3 — A rotina não tem vigia.** `alertas_04_higiene_email.sql:500-554`.

- Um erro em qualquer evento aborta a rodada inteira. O cursor não anda, e a rotina fica parada na mesma cabeça de
  fila para sempre.
- `ob_engine_alerts` não vigia `cron.job_run_details` de jobs em geral; só o ramo que diz "vigiar a consequência".
- `atualizado_em` só anda quando há evento. Assim, "rodou sem bounce" e "não roda há 3 dias" ficam iguais.
- O status do disparo (`secret_ausente`) fica só no retorno e num `raise warning`. O pg_cron não guarda o `jsonb`
  devolvido, só "1 row".

A techspec pede essa observabilidade na seção "Monitoramento": "há quanto tempo cada fonte não tem uma rodada boa".

**Correção:**

- colunas `ultima_rodada_em timestamptz` e `ultimo_resultado jsonb` no cursor, atualizadas em **toda** rodada real
  (sem a `lista`, só as contagens e o `disparo`);
- uma linha no resumo diário e um ramo 🟡 em `ob_email_health_alerts` quando `ultima_rodada_em < now() - 30 min`
  com o cron ativo, ou quando `ultimo_resultado->'disparo'->>'status' = 'secret_ausente'`.

**M4 — A techspec ficou desatualizada.** `techspec.md:48` e `:78`. Elas ainda mostram
`ob_email_higiene_tick(p_dry_run boolean default true)` e não citam os 5 helpers nem `ob_email_higiene_carga`.

Os desvios estão bem justificados no `4_task.md` (ponto 6):

- os helpers separam leitura, regra e texto, e a mesma regra pura serve à rotina e à carga, o que é o que permite os
  mutantes K;
- `p_desde` é recusado no modo real;
- `p_ate` é limitado a `now() - 1 min`.

Falta só atualizar as duas linhas da tabela de componentes e a assinatura. Sem ressalva de desenho.

### 🟢 Problemas Minor

**B1 — As tabelas novas têm mais privilégio do que o declarado.** `relacl` de `ob_dominios_publicos` e de
`ob_email_higiene_cursor`: `service_role=arwdDxtm`. Os privilégios padrão do schema deram tudo, e o `grant select,
insert, update` da migração não restringe. É inofensivo (`service_role` já ignora RLS), mas o `4_task.md` e a P02
dizem outra coisa. Correção: `revoke delete, truncate, references, trigger, maintain on public.ob_dominios_publicos,
public.ob_email_higiene_cursor from service_role;` ou corrigir o texto.

**B2 — `ob_suppression` dá `arwdDxtm` a `anon` e a `authenticated`** (anterior à 4.0; ponto 5).

- RLS está ligado, e a única policy é `team_read` (SELECT, `authenticated`, `is_luby_team()`, que lê o e-mail do JWT:
  `@luby.com.br` / `@nearsmarter.com`). Há 12 usuários do time, todos confirmados.
- Ninguém de fora lê nada. O `detalhe` novo não traz dado pessoal, e o `value` já era visível ao time.
- Mas TRUNCATE, REFERENCES, TRIGGER e MAINTAIN não passam por RLS. Hoje nada do PostgREST os expõe.

Proposta (fora da 4.0): `revoke truncate, references, trigger, maintain on public.ob_suppression from anon,
authenticated;`, e conferir as outras tabelas `ob_*` com `aclexplode(relacl)`.

**B3 — O aviso de reclamação fica fora da régua de volume e não tem registro de "postado".**

- `source='ob_email_higiene'` com `transition='fired'` não entra na régua do runbook (`source in ('engine','email')`,
  `open/escalate/recover`). O executor já anotou isso para a 4.7. Incluir na consulta de volume uma linha à parte
  para `fired` de `spam_complaint:`.
- A claim marca `posted_at` **antes** de postar no Discord (2.0). Se a edge morre por tempo depois da claim e antes
  do `unclaim`, o aviso fica como postado e não sai. Se a edge está fora antes da claim, a varredura de 15 min
  reenvia, como o critério pede.
- O teto de 7 dias da claim para `spam_complaint:` descarta em silêncio um aviso preso mais tempo.

São riscos pequenos (2 reclamações em 90 dias), mas o critério "exatamente uma mensagem" só vale para a edge fora
antes da claim.

**B4 — `exists (… ob_alert_log where alert_key = …)` sem índice** (`:485`). O log tem 1.211 linhas e as
reclamações são raras, então hoje não pesa. Se o log crescer, um índice parcial em `alert_key` para
`starts_with(alert_key, 'spam_complaint:')` resolve.

**B5 — Carga e rotina juntas** (ponto 2).

- A rotina não roda sem o cursor (55000). O cursor nasce no commit da carga, no fim exato da janela dela:
  `(v_ate, 0…0)`, e a rotina lê `created_at >= v_ate`. Não há buraco nem sobreposição.
- O risco é **rodar a carga de novo com o cron ligado**:
  - os dois gravam várias chaves únicas de `ob_suppression`, em ordens diferentes, e podem dar deadlock (um aborta);
  - a carga não toca o cursor (`on conflict do nothing`);
  - a carga **re-suprime** o domínio que a Karime desfez entre as duas, até a M1 entrar.

Correção barata: `perform pg_advisory_xact_lock(hashtext('ob_email_higiene'))` no início das duas, e no runbook
"nunca rodar a carga de novo com o cron ligado".

**B6 — Lacunas da suíte que só fecham ao vivo.**

- O caminho `for update skip locked` → `'outra rodada em andamento'` não é testado. Ele precisa de duas sessões.
- Nenhuma fixture de `email_outbox` por região (vem com o A1).

Anotar na 4.6.

## Respostas aos pontos do orquestrador

1. **Domínio morto.** Não é domínio morto: é falha de DNS do lado do Resend, presa à **região sa-east-1**, e não
   intermitência aleatória. Em `countyofsb.org` e `hma.com`, a entrega "entre bounces" no fim de setembro é sempre
   pelo `nearsmarter.com` (us-east-1) e o bounce é sempre pelo `lubysoftware.*` (sa-east-1). Em `mt.gov` há também
   intermitência dentro da sa-east-1 (64 de 69 entregues).

   A regra dos 30 dias **não protege o suficiente**: só protege quando a us-east-1 entregou para aquele domínio no
   último mês. Para os 65 domínios nunca alcançados pela us-east-1 ela não tem como proteger.

   Depois da carga, a rotina:
   - deixa quieto o que a carga suprimiu (ninguém mais envia);
   - suprime no próximo bounce o duvidoso que não estiver na lista `revisado` (M1);
   - re-suprime o desfeito (M1);
   - suprime os domínios novos inalcançáveis da sa-east-1 no primeiro bounce (A1).

2. **Cursor, empate, carga junto, margem.**
   - Empate de `created_at`: o `id` desempata (Q01 e mutante TH).
   - `created_at` é a hora da inserção (`now()`), não a do evento. Um webhook atrasado em horas entra com
     `created_at` novo e é lido normalmente.
   - A margem de 1 min sobra contra o `statement_timeout`/`lock_timeout` de 8 s do `authenticator`.
   - Carga e rotina juntas: ver B5.

3. **Disparo único.**
   - A claim reivindica `spam_complaint:` sem filtrar `source`, e a edge v18 desenha 🔴.
   - A rotina e a varredura de 15 min disputam pela claim com `skip locked`, sem duplicar.
   - As três falhas têm nome, SQLSTATE e `raise warning` próprios, e nenhuma é engolida (E01–E03, mutantes TE/TF).
     Mas esse status some depois da rodada (M3).
   - Régua de volume e `posted_at` antes do post: B3.

4. **LGPD.**
   - O `detalhe` do domínio traz `event_id`, `ts`, o diagnóstico mascarado, a categoria e a fonte. O do endereço traz
     também o domínio e a exceção. Na carga, entram também as contagens e a data do primeiro bounce.
   - Em `ob_alert_log`: o nome da campanha, a caixa da Luby e a taxa.
   - Nenhum e-mail de lead: 0 em 1.875 diagnósticos reais, L01, L02 e C05. O único endereço gravado é o `value` da
     supressão por endereço, que é necessário.
   - `ob_email_higiene_eventos` devolve o endereço, mas só `service_role` pode executá-la.

5. **Privilégios.**
   - Funções: certas.
   - Tabelas novas: certas para `anon`/`authenticated`, com o excesso em `service_role` (B1).
   - `ob_suppression`: nenhuma policy expõe nada além do time. O que sobra é TRUNCATE e afins, fora de RLS (B2).

6. **Helpers e assinatura:** justificados e testados. Só a techspec ficou para trás (M4).

## Decisões da Karime (separadas do que o executor faz sozinho)

- **K1 — Qual carga aplicar.** A lista revista do A2:
  - **59 domínios inteiros**;
  - **21 "revisado"**, só com o endereço (ou com nada, conforme a K4);
  - os 6 já em exceção.

  Ou mandar antes a sonda de DNS pelos EUA para os 21.
- **K2 — A regra da rotina com a região (A1)** antes de ligar o cron. Sem ela, a rotina continua suprimindo domínio
  vivo no primeiro bounce vindo da sa-east-1.
- **K3 — Fora desta feature, mas é o maior efeito encontrado:** os 6 domínios `lubysoftware.*`/`luby.*` estão na
  **sa-east-1**. Para prospect americano com DNS restrito aos EUA, nenhum e-mail deles chega (0 de 46 para
  `countyofsb.org`, 0 de 94 para `hma.com`, 0 de 21 para `sce.com`), e ainda sobe o bounce da conta.

  Mudar a região no Resend exige recriar o domínio (DKIM novo, reputação do domínio de envio). Alternativa:
  campanhas para os EUA com caixas do `nearsmarter.com`. Vale uma tarefa própria.
- **K4 — Endereço na exceção `entrega_recente` (M2):**
  - (a) suprimir já, como o PRD diz;
  - (b) só no 2º bounce;
  - (c) não suprimir.

## O que o executor corrige sozinho

- M1: o grupo `revisado`, o ramo `revisado_manual` e o desfazer que grava na lista. Na mesma migração da K1/K2.
- M3: `ultima_rodada_em`/`ultimo_resultado` e a linha no resumo diário.
- M4: a techspec.
- B1, B4, B5: o `pg_advisory_xact_lock` e a nota no runbook.
- A2: refazer `4_carga_inicial_ensaio.md` com a coluna de região e o DNS separado em autoritativo / sem resposta
  (sem o "sim", nada é aplicado).
- Suíte e mutantes novos para o A1, o M1 e o M3. P01 com os md5 novos.
- B2 e B3 entram no runbook da 4.7. A revogação da B2 é proposta, não se aplica sem a Karime (tabela viva do envio).

## ✅ Destaques Positivos

- **Inércia por construção:** a rotina recusa rodar sem o cursor (55000), e o cursor só nasce no commit da carga real,
  exatamente em `(v_ate, 0…0)`. Não há como ligar a rotina "pela metade".
- Guarda de pré-condição por md5 (`ob_bounce_categoria`, claim da 2.0) e `set local lock_timeout = '5s'` no `ALTER`
  de uma tabela lida pelo `ob_tick` a cada 2 min.
- A regra do RF-13 é **uma função pura usada pela rotina e pela carga**, e os mutantes K1–K4 a prendem na borda.
- A distinção `secret_lookup_failed` (com SQLSTATE) × `secret_ausente` × `http_post_falhou` foi provada em cópias do
  corpo vivo, e os mutantes TE/TF morrem. É a lição do CLAUDE.md aplicada direito.
- A versão de 16,5 s foi refeita para uma leitura só das entregas (0,2 s) antes de ir para produção.
- LGPD: a máscara de e-mail funciona em 100% dos diagnósticos reais, e a carga tira `ends` do retorno.
- O ensaio de 24 h foi conferido contra uma consulta independente, que não usa nenhuma função da 4.0
  (`"iguais": true`).
- O executor parou na 4.4 como a tarefa manda, e o relatório para a Karime está em linguagem de negócio, sem SQL e
  sem endereço de pessoa.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (CLAUDE.md: dry-run, Vault, espelho byte a byte, sem `catch` vazio) | ✅ |
| TypeScript/Node.js | — (sem edge nova; a v18 já desenha `spam_complaint`) |
| Postgres (search_path fixo, secdef mínimo, RLS, grants) | ⚠️ B1 (tabelas novas), B2 (anterior) |
| Logging / observabilidade | ⚠️ M3 |
| Regra de negócio (RF-11..15, RF-27) | ❌ A1/A2: a categoria não separa domínio morto de região |
| Testes | ✅ 45/45 nos bytes do arquivo, 24/24 mutantes (lacunas em B6) |

## Recomendações

1. **Não aplicar a carga como está.** Refazer o relatório com a região (A2) e levar à Karime a K1, a K2 e a K4.
2. Uma migração antes da carga: o grupo `revisado` e o desfazer com memória (M1), a regra por região (A1) e o vigia
   (M3), com a suíte e os mutantes estendidos.
3. 4.5 nesta ordem: lista `revisado` → carga → cron. Nunca rodar a carga de novo com o cron ligado (B5).
4. Abrir a K3 (região dos domínios `lubysoftware.*`) como tarefa própria: é o que mais afeta a entrega hoje.
5. 4.7: runbook com a régua do `fired`, o "como desfazer" (que agora segura) e a revogação proposta da B2.

## Veredito

**APROVADO COM AJUSTES nas 4.1–4.4.** O código está no ar, inerte, igual ao repo e bem testado. Os 24 mutantes
morrem, e a LGPD e a separação de falhas estão certas.

**A 4.5 fica bloqueada até o A1 e o A2.** A premissa "falha de DNS em 14 h = domínio morto" vale para 11 dos 80
domínios provados dos dois lados, e falha para pelo menos 4 que entregam 100% pela us-east-1, entre eles o `hma.com`,
que o relatório chama de "claramente morto". O "sim" da Karime precisa ser pedido sobre a lista revista.
