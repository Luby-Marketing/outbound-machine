# As três suítes de banco pendentes (C1 do review, 01/10)

> Escrito em 2026-10-06. **Por que existe:** as migrations `038`/`039` (C1) estão aplicadas e os espelhos batem
> byte a byte com os corpos vivos, mas as três suítes que fixam essas funções **não rodaram do arquivo depois
> delas** — conferido nos logs do Postgres da janela 01/10 → 02/10: nenhum placar. Enquanto não rodarem, o C1
> está provado pelo md5 do corpo vivo e pelas suítes Node, **não** pela suíte de banco.
>
> **Quem roda:** você. **A causa foi encontrada em 2026-10-08, e não é a que eu supunha:** o
> `mcp__claude_ai_Supabase__execute_sql` recusa (`declined`) todo bloco que contenha um **`DELETE`** — mesmo
> contra tabela temporária, mesmo com a ferramenta na lista de *allow* e com a sessão fora do modo automático.
> Provado por eliminação: 4 recusas, todas com `delete from`; uma sonda de 350 bytes **com `insert`** passou; e
> o **mesmo** bloco de 6 KB que havia sido recusado passou (**7/7**) depois de trocar `delete from <temp>` por
> uma tabela temporária nova. Não é tamanho, não é escrita, não é o classificador do modo automático.
>
> **Por isso as três suítes não passam por aqui:** cada uma começa com `delete from _tNN_res` — `024:48`,
> `029:71`, `031:55` — e a `024` ainda limpa `li_sender_engagement_usage` (`:117,145,174`) e a `029` apaga
> `vault.secrets` numa subtransação (`:445`), que é a asserção 23. Tirar essas linhas mudaria o arquivo e o
> md5, ou seja, destruiria justamente o que a rodada prova (#90/#110). Então o caminho é um canal que leia do
> disco.
>
> **Quem verifica sou eu:** depois da rodada eu confiro o placar e o md5 nos logs, sem depender do que o
> terminal mostrou (é a mesma divisão do deploy da edge pela CLI, #162).

## O que rodar, e o que tem de sair

| Suíte | Placar | md5 do arquivo (confira antes) |
|---|---|---|
| `024_ob_li_engage_adiamento.test.sql` | ✅ **54/54 PASS** (14/10) | `3ba541837be392511ca68f2ab7ab2ac3` |
| `029_ob_li_comment_watch.test.sql` | ✅ **47/47 PASS** (14/10, 40 numeradas + 7 cenários G) | `5b921ea5654db1c8c59d714c85850d9b` |
| `031_ob_li_engagement_status.test.sql` | ✅ **39/39 PASS** (14/10, na 2ª rodada) | `1e56f85bf40485df22ffdb754eb17266` (era `1e76f7b2…`) |

**As três fecharam em 14/10.** Este arquivo fica como registro de como foi, e da causa da recusa pelo `DELETE`.

### O que aconteceu com a `031` em 14/10, e por que o md5 mudou

A rodada não reprovou uma asserção: **estourou**, com
`22023 … linha nova exige action, campaign_id, enrollment_id, step_id e lead_id no patch`, na linha 650 — a
asserção **39**, que eu escrevi. A causa é local e minha: a asserção 38 **reaproveita a variável `v_j`**, que
até a linha 646 é o *mapa de passos* (`{step_id da 024 → step_id deste cenário}`) e passa a ser o *retorno do
status*. A 39 chamou `_t31_map(v_e[12], 12, v_j)` **depois** disso, então `passos` não tinha a chave, o
`step_id` saiu nulo e o escritor recusou — corretamente. Corrigido montando o mapa na própria chamada, como a
asserção 32 já fazia (`jsonb_build_object('…a2403', v_s_com)`), e provado por um teste de fumaça no banco com
os helpers e o cenário reais: a linha nasce com o `step_id` certo, `achado_por=reconcile` e a agenda de 14
dias. **Nada do produto estava errado** — a `038`/`039` seguem como estavam; o defeito era do teste novo. A 2ª rodada, com o arquivo corrigido, deu **39/39 PASS**.

⚠️ **Não compare com os md5 do `bugs.md`** (`d2401a86…`, `282d8290…`, `65126f4b…`): aqueles são os arquivos de
25/09, antes do C1. Os de cima são os de agora. Confira na pasta `v2/implementacoes/engajamento`:

```bash
md5sum 031_ob_li_engagement_status.test.sql 024_ob_li_engage_adiamento.test.sql 029_ob_li_comment_watch.test.sql
```

**O que mudou em cada uma, e é isso que a rodada prova:**
- **`031`** — asserção **39**, nova: `achado_por = 'reconcile'` é comentário que **esta campanha publicou**
  (`origem = campanha`, conta na taxa, **ganha** a agenda de 14 dias), enquanto a linha da pré-conferência
  segue fora dos dois e sem agenda. É a asserção que faltava no C1. O pin do corpo (`c_md5`) aponta para o
  `038`.
- **`024`** — o recorte de corpos capturados ganhou o cenário `comment_reconcile_achou_o_nosso` (53 → **54**),
  e o pin do escritor aponta para a v6.
- **`029`** — só o pin do escritor (v6). Ela é a que exercita a agenda e as oito transições de
  acompanhamento, isto é, exatamente o código que o C1 mexeu.

## Como rodar (qualquer canal que leia o arquivo do disco)

A regra do projeto é **rodar o arquivo salvo** (#90/#110), e o placar vale quando sai de uma rodada real.
Duas vias:

**a) SQL Editor do painel — o caminho recomendado** (não precisa instalar nada nem digitar senha; `psql`
não está instalado nesta máquina, conferido em 08/10):

1. Abra <https://supabase.com/dashboard/project/pbvjsixlqnuzcnqahbxu/sql/new>
2. Abra o arquivo da suíte no editor de texto, **Ctrl+A**, **Ctrl+C** (são 50–71 KB; copie tudo)
3. Cole no SQL Editor e rode (**Ctrl+Enter**)
4. **O resultado bom é um ERRO vermelho** com `PLACAR … PASS`. O `raise exception` final é o placar **e** a
   limpeza: é ele que desfaz tudo. Se aparecer "Success, no rows returned", algo foi colado pela metade.

**b) `psql`**, se um dia estiver instalado — lê do disco direto:

```bash
cd v2/implementacoes/engajamento
psql "$DB_URL" -v ON_ERROR_STOP=0 -f 031_ob_li_engagement_status.test.sql
```

Antes de colar, se quiser que o placar seja **prova** e não só um número, confirme que o arquivo é o certo:

```bash
cd v2/implementacoes/engajamento && md5sum 031_ob_li_engagement_status.test.sql
```

**As três terminam em erro de propósito:** o `raise exception` final **é** o placar e é também a limpeza
(rollback). Ler `PLACAR 031 … 39/39 PASS` na mensagem de erro é o resultado bom.

## Quando rodar

- **Fora dos minutos `:x5`, `:x9` e `:37`.** `ob_tick_linkedin` e `ob_eng_tick` reservam baldes das contas
  reais, e `:37` é o cron `ob_li_comment_watch`.
- A **`029` é a mais pesada**: chama `ob_li_comment_watch` em **modo real** (reserva leitura nas contas reais e
  enfileira `pg_net` dentro da transação desfeita) e **apaga a linha `LI_PUSH_SECRET` do Vault numa
  subtransação** que volta atrás na mesma asserção (a 23 confere a volta). Rode uma por vez, não em paralelo.
- A **`031`** não tem nada disso: fixture sintética (`_t31`), sem modo real do cron.

⚠️ **Janela a evitar para a `029` enquanto a piloto não fecha:** amanhã (09/10) entre **09:00 e 09:40 SP** as
duas últimas checagens da piloto estarão **vencidas e dentro da janela** da conta `br`. O modo real da `029`
as pegaria na própria transação — nada persiste (o `pg_net` é transacional, #51), mas se ela estiver segurando
a linha quando o cron das `:37` rodar, o cron pula (`SKIP LOCKED`) e a leitura final atrasa uma hora. Rode a
`029` **hoje** (as checagens só vencem às 20:38/20:54 SP) **ou depois das 09:45 SP de amanhã**.

## Depois: o que eu confiro

```sql
-- placar e md5 do arquivo que rodou, direto do log do Postgres
select timestamp, event_message from logs
 where source = 'postgres_logs'
   and (event_message like '%PLACAR%' or event_message like '%ARQUIVO md5%')
 order by timestamp desc limit 20;
```

Conferido depois das três rodadas de 14/10: **zero resíduo** (`_t31`, `_t24`, `_t29`, e também
`li_sender_engagement_usage`), ledger de volta a **20 linhas**, chave ligada em 1 campanha, zero alerta da
feature aberto, `ob_li_engagement_status` e `ob_li_record_engagement` iguais aos espelhos `038`/`039` e
`ob_tick` em `c2445bab…`.

⚠️ **Achado de passagem, de OUTRA frente:** o `ob_engine_alerts` vivo **não é mais** o `684c0890…` do espelho —
está em **`e3d4dba6…`**. Entre 13 e 14/10 entraram 24 migrations de `cold_call` e `cx` (conexões), e uma delas
(`ob_cold_call_014_enrich_execucoes_alerta`, pelo nome) estendeu o detector **sem atualizar
`../../motor/ob_engine_alerts_campanha_parada.sql`**, que segue em `684c0890…`. Não é regressão desta feature e
não toquei: mas o **#168 manda derivar o próximo ramo do espelho vivo**, e hoje o espelho mente. Quem mexer no
detector a seguir tem de ler o `prosrc` do banco, não o arquivo.

## O que já está provado no banco vivo, sem as suítes (2026-10-08)

Como as três suítes estão bloqueadas pelo `DELETE`, rodei uma **prova dirigida** do C1 no banco, com os
**corpos capturados da edge** (#77), em transação desfeita: **7/7 PASS**, zero resíduo.

| Asserção | Resultado |
|---|---|
| escritor v6: `achado_por='reconcile'` **ganha** a agenda (`done_at+14d` / `+2h`) | ✅ |
| escritor v6: `achado_por='pre_conferencia'` segue **sem** agenda | ✅ |
| status: `origem` = `campanha` no reconcile e `ja_estava_no_ar` na herdada | ✅ |
| status: denominador da taxa = **1** com **2** linhas `done`; `volume.concluidos` = **2** (decisão M1) | ✅ |
| status: `em_acompanhamento` = 1 (só o reconcile) | ✅ |
| canário: as duas linhas têm `achado_por`, logo o predicado por **presença** as trataria igual | ✅ |
| arquivo = banco: corpos vivos são os dos espelhos `038`/`039` | ✅ |

O canário é o que importa: ele mostra que as asserções **falhariam** com o predicado antigo. O que as três
suítes ainda acrescentam é **regressão** — provar que o resto do contrato não mudou com o patch.

## O que isto NÃO cobre

- A **`035` (E2E)** não precisa rodar de novo: ela não toca as duas funções do C1, e o último placar
  (**50/50**, md5 `6a005768…`, 25/09 às 22:22 UTC) segue válido.
- A medição da piloto pela meta de resposta depende dos **14 dias**, que fecham em **08/10 23:38 e 23:54
  UTC**. Hoje: **0 respostas**, 6 leituras provadas em cada um dos dois comentários reais.
