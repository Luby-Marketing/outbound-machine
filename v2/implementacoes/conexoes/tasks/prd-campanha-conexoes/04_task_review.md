# Review: Task 4.0 - `ob_cx_screen`: triagem determinística (supressões e marcas)

**Revisor**: AI Code Reviewer
**Data**: 2026-10-15 (UTC; noite de 14/10 em Brasília)
**Arquivo da task**: 04_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 4.0 entrega a triagem determinística em quatro funções novas (`013_ob_cx_screen.sql`) e o dado da Luby no
`block_company`. O desenho está certo e foi provado com cuidado:

- o dono único (`ob_eng_lead_suppression`) é **chamado como está** para quem tem lead;
- a regra de empresa para quem não tem lead lê as mesmas fontes que o dono, nunca `b.name_norm`;
- a pré-condição recusa triar antes de o enriquecimento terminar;
- `ja_respondeu` e `em_campanha` marcam e não cortam;
- o CX-26 é seguido à letra;
- o evento só leva números;
- a paridade foi feita no nível certo (população sem e-mail), com veredito esperado nas fixtures e 3 mutantes
  pegos;
- nenhuma função viva mudou.

Os achados estão no critério que a tarefa põe em primeiro lugar: **"zero pessoa suprimida escapa (RF-16), provado
por caso"**. Há **três caminhos reais de escape**. Nenhum é pego pelas suítes, porque nenhuma fixture os exercita:

1. **Quem pediu para parar num lead sem `linkedin_url` é invisível para a triagem.** São 51 dos 73 leads com
   opt-out (70%). O limite não está escrito em lugar nenhum (M1).
2. **Só a primeira empresa atual do perfil é olhada.** 1 dos 5 perfis reais tem uma segunda empresa atual,
   diferente. Um colega da Luby com consultoria própria listada primeiro **passa** (M2).
3. **`ob_suppression` por `linkedin_url` (e por `domain`) não é lida.** É justamente a trava por valor que o
   `ob_tick` consulta no LinkedIn e que o plano (C3-b) manda a 4.0/7.0 preencher. A "asserção explícita de que as
   fontes são por lead", exigida pela tarefa, **não existe**, e a afirmação é falsa no esquema (M3).

Há ainda um quarto ponto. O corte por empresa **descarta qual empresa, o motivo do `/bloqueio` e o nível**
(nome = provável). Depois de gravar, `ob_cx_screen_verdicts` **não devolve mais os cortados**. Então o contrato
CX-46 ("a lista nominal é o `verdicts`") é falso, e o RF-16 ("com as razões do `/bloqueio`") não tem de onde sair
na 5.0 (M4).

**Nada disso está em risco agora.** A rodada real `e57624d3` recusa a triagem (806 sem perfil), `ob_suppression`
tem zero linhas `linkedin_url` e nenhum dos 51 opt-outs sem URL casa por nome com as 811 conexões. Mas M2–M4 são
correções pequenas, dentro de funções novas, e devem entrar **antes da 5.0**. M1 precisa no mínimo ser registrado
como limite.

### Reconferido no banco (só leitura, 15/10 ~03h UTC)

- **Corpos = arquivo.** O `md5(prosrc)` das 4 funções é igual ao corpo extraído de `013_ob_cx_screen.sql` (LF, sem
  CR): `ob_cx_linkedin_ident` `7d0f989c…`, `ob_cx_block_match` `e299de36…`, `ob_cx_screen_verdicts` `22bbfab8…` e
  `ob_cx_screen` `32f3cf60…`.
- **Migration = arquivo.** `schema_migrations` `ob_cx_screen_v1` (`20261015015238`) tem `statements` com md5
  `1a28c217…`, que é o md5 do arquivo **sem a quebra de linha final**.
- **Atributos.** Só `ob_cx_screen` é `SECURITY DEFINER` com `lock_timeout=5s`. As 4 têm
  `search_path=public, pg_temp` e ACL `{postgres=X, service_role=X}`. Volatilidade: `i`, `s`, `s`, `v`.
- **Placares em `query_logs`, uma tentativa cada, todos com o md5 do arquivo em disco:**

  | Suíte | Hora (UTC) | md5 | Placar |
  |---|---|---|---|
  | `013` | 01:58:45 | `70f15fc3…` | 13/13 |
  | `014` | 02:00:36 | `8fb3ce7d…` | 6/6 — `populacao=2374 positivos_dono=12 positivos_regra=12 divergentes=0` |
  | `015` | 02:03:38 | `b137865b…` | 4/4 — `ob_tick` 18 chaves; Luby `13/11/0/1` |
  | `006` | 02:04:36 | `35bbc9cf…` | 12/12, `funcoes_novas_no_escopo=4` |

- **"Nada vivo mudou", com prova independente da suíte `015`:**
  - nenhuma migration desde 01/10 tem `create … function` de qualquer das 12 funções protegidas (regex sobre
    `schema_migrations.statements`);
  - o md5 do `ob_tick` (`c2445bab…`) é o registrado pela `engajamento/027` em setembro;
  - o do dono (`584b6d67…`) é o que a `revisao-do-plano.md` capturou antes da tarefa.
- **Luby.** As duas linhas estão como o CX-42 descreve: `3cc7dca6…` `Luby`/`luby.com.br`/`br` e `457a78ff…`
  `Luby US`/sem domínio/`us`, ambas `empresa do grupo`, `manual`, `Karime Kumagai`, `last_update` 01:46:36 UTC
  (antes da migration, como dito). Também conferi:
  - dos 11 leads que o dono passou a bloquear, **1 está em `ob_eng_targets`** da rotina v1;
  - **10 têm matrícula** em algum status, 1 delas em andamento.
- **Rodada real.** `ob_cx_screen_verdicts('e57624d3…')` leva **1,22 s** (`explain analyze`, 9,6 mil buffers) e dá:
  - 4 `empresa_bloqueada`, todos por lead;
  - 5 que passam;
  - 802 `sem_empresa`. São os sem perfil: o `verdicts` **não** tem a pré-condição, ver m2.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/conexoes/013_ob_cx_screen.sql` | ⚠️ Problemas | 4 major (M1–M4) + 3 minor (m1, m2, m4) |
| `v2/implementacoes/conexoes/013_ob_cx_screen.test.sql` | ⚠️ Problemas | lacunas que esconderam M1–M3 (m6) |
| `v2/implementacoes/conexoes/014_ob_cx_screen_paridade.test.sql` | ✅ OK | 0 |
| `v2/implementacoes/conexoes/015_ob_cx_screen_vivo.test.sql` | ⚠️ Problemas | 1 minor (m3) |
| `v2/implementacoes/conexoes/README.md` (CX-42…CX-47, dívidas, suítes) | ⚠️ Problemas | M4 (CX-46 falso) + M1 (limite ausente) + m5 |
| `v2/implementacoes/conexoes/CLAUDE.md` · `v2/implementacoes/INDEX.md` | ✅ OK | 0 (herdam o texto do README) |
| `tasks/prd-campanha-conexoes/{tasks.md, techspec.md, prd.md, 04_task.md}` | ⚠️ Problemas | m5 |
| `plugins/.../motor-outbound-base/references/bloqueio-empresas.md` (fonte única da regra) | ⚠️ Problemas | m5 (não atualizado) |
| Dado: `block_company` (Luby) | ✅ OK | 0 (decisão da dona; efeito medido) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. Os três escapes do RF-16 são **latentes hoje**: zero linha `linkedin_url` em
`ob_suppression`, zero opt-out sem URL casando por nome com a rede de 811 pessoas, e nenhuma triagem real possível
antes da 9.0. Além disso, o `ob_tick` ainda consulta `ob_suppression` na hora de enviar (M3).

### 🟡 Problemas Major

**M1. Quem pediu para parar num lead SEM `linkedin_url` é invisível para a triagem — 51 dos 73 opt-outs (70%) — e o
limite não está registrado** — `013:139-148` (o casamento com lead é só pela chave da URL); README CX-10/CX-45/CX-47
e dívidas. **CONFIRMADO por consulta e por experimento.**

A triagem só acha o lead da pessoa por `ob_cx_linkedin_ident(ob_leads.linkedin_url) = chave do item`. Medido em
`ob_leads` (30.213 linhas, 12.819 com URL):

| | |
|---|---|
| leads com opt-out pelo dono (`ob_lead_opt_out`) | **73** |
| … sem `linkedin_url` | **51** |
| … com URL que não dá chave | 0 |
| leads `do_not_contact OR unsubscribed` sem URL | **32** |

Quem se descadastrou ou pediu "não contatar" por **e-mail** tem lead só com e-mail. Se essa pessoa é conexão da
conta, o item **não casa com lead nenhum**, o dono nunca é chamado para ela e ela passa. Depois, a 7.0 cria um lead
**novo** sem herança: não há lead casado de quem herdar (CX-09). Assim a meta "0 mensagens para quem pediu para não
ser contatado" depende de uma chave que 70% dos opt-outs não têm. O RF-16 lista "não-contatar" sem distinguir canal.

A mesma família inclui quem trocou o identificador público do LinkedIn depois de virar lead: a URL antiga não casa
com a nova. A rede expõe `member_id`/`member_urn` em `ob_cx_network`, que são estáveis, mas eles não são usados.

Experimento em bloco desfeito (`EXPERIMENTO REV04`, E1): lead `do_not_contact=true` só com e-mail e com a mesma
empresa do perfil ⇒ veredito do item `zzrv-pessoa-um` = **`passa`**. Hoje, nome + sobrenome exatos dos 51 contra as
811 conexões: **0 casamentos**. Por isso não é crítico.

**Correção sugerida (mínimo):**

- registrar como contrato/limite no README (CX-10 ou novo CX) e no critério de sucesso: *"a triagem só suprime
  opt-out cujo lead tem `linkedin_url`; opt-out só por e-mail não é reconhecido"*;
- pôr a contagem desse universo no evento `triagem_concluida` (só número).

**Melhor:** uma **marca** (não corte, porque é provável) para item cujo nome normalizado + empresa normalizada
casam com um lead em opt-out sem URL. O usuário decide na planilha, como no RF-17:

```sql
-- in ob_cx_screen_verdicts: probable opt-out by name, never a cut
optout_sem_url as (
  select l.id, lower(btrim(l.first_name)) as fn, lower(btrim(l.last_name)) as ln, public.norm_name(l.company) as co
    from public.ob_leads l
   where l.linkedin_url is null
     and l.id in (select o.lead_id from public.ob_lead_opt_out(array(select id from public.ob_leads where linkedin_url is null)) o(lead_id))
)
```

Os nomes vêm de `ob_cx_network.first_name/last_name` e a empresa do perfil. Também vale considerar `member_urn`
contra lead com URL no formato `ACoAA…` (hoje são 2 leads).

---

**M2. Só a PRIMEIRA empresa atual do perfil entra no bloqueio — colega da Luby ou funcionário de cliente com um
segundo emprego atual passa** — `013:128-134` + `:185` (`array[it.company_name, it.page_name]`);
`009_ob_cx_enrich_apply.sql:1075/1091/1126` (`company_name` = `h.x->'atual'->0`). **CONFIRMADO por consulta e por
experimento.**

O perfil guarda em `experience` todas as posições, com `fim = 'Present'` nas atuais. Mas a triagem só olha
`company_name` (o 1º item de `atual`) e a página **dessa** empresa. Nos 5 perfis reais:

| perfil | posições atuais | empresas atuais distintas | atuais além da do perfil |
|---|---|---|---|
| 1 | 2 | 1 | 0 |
| 2–4 | 1 | 1 | 0 |
| 5 | **3** | **2** | **1** (com outro `empresa_slug`) |

Um em cinco tem uma segunda empresa atual que o bloqueio nunca vê. Experimento (`EXPERIMENTO REV04b`): perfil com
`company_name='Zzrv Consultoria Propria'` e uma segunda posição `{"empresa":"Luby Software","fim":"Present"}` ⇒
veredito **`passa`**, embora `ob_cx_block_match(array['Luby Software'])` case (`t`). É exatamente o caso que a
decisão 4.1-a quis fechar ("colega não entra em campanha"), e a rede da conta tem **7 headlines com "Luby"**.

**Correção:** os nomes passam a ser `{company_name, page_name}` ∪ `empresa` de toda posição com `fim='Present'`, e
os sites passam a ser os das páginas dos `empresa_slug` atuais. `ob_cx_block_match` já aceita array de nomes; o site
vira array ou um `exists` por slug. A paridade (`014`) não muda, porque ela compara a regra, não a entrada.

```sql
-- in "it": every current company, not only atual[0]
array(select e->>'empresa' from jsonb_array_elements(coalesce(p.experience, '[]')) e
       where e->>'fim' = 'Present') as atuais
-- verdict: ob_cx_block_match(array[it.company_name, it.page_name] || it.atuais, it.website)
--          or exists (select 1 from ob_cx_companies c2 ... slug in current slugs ... block_match(null, c2.website))
```

Fixture nova na `013`, com o 2º emprego atual numa empresa bloqueada ⇒ `empresa_bloqueada`.

---

**M3. `ob_suppression` por `linkedin_url` (e por `domain`) não é lida; a "asserção explícita de que as fontes são
por lead", exigida pela tarefa, não foi escrita — e a afirmação é falsa** — `013:139-148`; `04_task.md:21` e
`:56-58`; `revisao-do-plano.md` C3-(b). **CONFIRMADO por catálogo e por experimento.**

A tarefa manda: *"'Quem não tem lead não tem o que suprimir por opt-out' tem de ser provado, não suposto: asserção
explícita de que as quatro fontes são por lead."* Nenhuma das suítes `013`/`014`/`015` tem essa asserção (grep por
`ob_suppression` nos três arquivos: zero). E o esquema a desmente:

- `ob_suppression_type_check` aceita `email | domain | linkedin_url`;
- o `ob_tick` consulta `ob_is_suppressed(v_li_url,'linkedin_url')` duas vezes, uma trava **por valor**,
  independente de lead;
- a `revisao-do-plano.md` C3-(b) manda **a 4.0/7.0 gravar** `ob_suppression(type='linkedin_url')` quando alguém
  pedir para parar pelo LinkedIn;
- o próprio CX-09 diz que a 7.0 grava essa linha.

Quando essas linhas existirem, a triagem as ignora. O dono (`ob_lead_opt_out`) só lê `type='email'`. A pessoa passa
pela triagem e pela IA, chega à planilha e só é barrada no `ob_tick`, quando o RF-16 diz "**antes** da planilha". O
tipo `domain` (supressão de domínio inteiro) também não entra no casamento de site.

Experimento (`EXPERIMENTO REV04`, E2): `ob_suppression('linkedin_url','https://www.linkedin.com/in/zzrv-supp','manual')`
⇒ `ob_is_suppressed(url,'linkedin_url') = true` e veredito do item `zzrv-supp` = **`passa`**.

**Correção:**

- uma quinta fonte no `verdicts`, pela **mesma chave**. O `ob_tick` compara `value = lower(url)` cru, então a 7.0
  e quem mais gravar precisam de um formato combinado:

  ```sql
  sup as materialized (
    select public.ob_cx_linkedin_ident(s.value) as k from public.ob_suppression s
     where s.type = 'linkedin_url' and s.reason in ('unsubscribe','complaint','manual')
  )
  -- motivo: ... when coalesce(pi.opt, false) or exists (select 1 from sup where sup.k = it.k) then 'opt_out'
  ```

- `type='domain'` contra o site da página, como bloqueio por domínio;
- a asserção pedida na `013`, listando **por catálogo** as fontes de supressão que não são por lead (os tipos do
  CHECK de `ob_suppression`). Assim, um tipo novo ali quebra a suíte.

Registrar no CX-09/CX-46 que a triagem lê essa linha.

---

**M4. O corte por empresa perde QUAL empresa, o motivo do `/bloqueio` e o nível (provável × certeza); e depois de
gravar o `verdicts` não devolve mais os cortados — o CX-46 está errado** — `013:121-134` (`verdicts` só olha
`status='listado'`), `:183-186` (`exists` descarta `block_company_id`/`nivel`), `:13` e `:121` (comentários),
README `:147` (CX-46). **CONFIRMADO por experimento.**

1. **A lista nominal "a pedido" (RF-15) não sai do `verdicts`.** Ele filtra `i.status = 'listado'`. Depois da
   gravação, os cortados viraram `suprimido`/`sem_dado` e somem da saída. No experimento (E3), depois de
   `ob_cx_screen(…, false)` o `verdicts` devolveu **2 linhas** (os dois que passaram). Os 2 cortados (`zzrv-abord`,
   `zzrv-homo`) só existem em `ob_cx_round_items`. O README (CX-46) e o cabeçalho do arquivo dizem o contrário, e a
   5.0 vai construir em cima disso.
2. **O "por quê" do bloqueio se perde.** O item gravado tem só `motivo='empresa_bloqueada'`. Não há coluna nem
   evento com `block_company_id`, `block_company.motivo` (cliente, concorrente…) nem o nível. O RF-16 pede "com as
   razões do `/bloqueio`". A §5 de `bloqueio-empresas.md` (fonte única) manda mostrar o nível `nome` como **"nome
   parecido (pode ser homônimo)"**, nunca como certeza. Recalcular depois, na 5.0, não é determinístico: o
   `block_company` muda e a triagem não reabre. Também não há como achar, depois de um `ob_block_undo`, quem foi
   cortado por aquela empresa.
3. **O nível `nome` corta sem volta.** O fluxo do `/bloqueio` oferece "ignorar" para homônimo. Aqui o item vira
   `suprimido` e nunca reabre (E3: `zzrv-homo`, casado só por nome, foi cortado). Cortar por padrão é coerente com a
   sugestão "tirar só desta campanha", mas sem o nível gravado o usuário nem sabe que foi palpite.

**Correção:**

- `verdicts` devolve também `block_company_id` e `nivel` (o `ob_cx_block_match` já os calcula; do lado do dono, o
  nível é `dominio` se o lead tem e-mail e `nome` se não tem);
- a triagem grava isso no item: uma coluna `motivo_detalhe jsonb`, em tabela da feature (não é objeto vivo), com
  `{block_company_id, nivel}` e nunca nome de pessoa;
- corrigir o CX-46 e o cabeçalho: a lista nominal é `ob_cx_round_items` (`status`, `motivo`, `motivo_detalhe`);
- registrar na 5.0 que o nível `nome` aparece como "nome parecido (pode ser homônimo)".

### 🟢 Problemas Minor

**m1. `ja_abordado_nesta_oferta` nunca reabre, mesmo quando a outra rodada é abortada depois** — `013:174-181` +
`:300-303`. Experimento (E5): o item cortado em B porque A o tinha `aprovado`; A vai para `abortada`; nova triagem
de B ⇒ continua `suprimido/ja_abordado_nesta_oferta`. A pessoa fica perdida para a oferta sem nunca ter sido
abordada. É coerente com "o que já saiu nunca reabre", mas é a única supressão que **depende de outra rodada**.
Sugestão: reavaliar na re-triagem só os itens `suprimido` com esse motivo, ou registrar o limite no CX-26.

**m2. `ob_cx_screen_verdicts` não tem a pré-condição de enriquecimento** — `013:122-196`. Na rodada real ele
devolve **802 `sem_empresa`**: os sem perfil, julgados como "sem empresa". A `ob_cx_screen` se protege, mas o
`verdicts` é documentado como a consulta da 5.0. Quem chamá-lo antes da triagem lê um retrato falso.
Sugestão: devolver `motivo = null` com marca `aguardando_enriquecimento` quando não há perfil, ou documentar que ele
só vale depois de `triada`.

**m3. O caso 03 da `015` é tautológico e roda `ob_tick` em produção duas vezes à toa** — `015:107-125`. As 4
funções não existiam antes da migration, então nenhum corpo vivo pode chamá-las, e "com × sem" dá igual por
construção. A prova real é o caso 01 (md5) somado ao 02 (`schema_migrations`), que eu corroborei por fora. O custo:
dois `ob_tick(true,…)` mais 4 `ALTER FUNCTION … RENAME` numa transação em produção, e o dry-run do `ob_tick`
também trava `FOR UPDATE SKIP LOCKED` (lição da `engajamento/` 5.0). Sugestão: trocar por uma busca em `pg_proc` de
qualquer corpo vivo que cite `ob_cx_screen|ob_cx_block_match|…`. É o que garante "ninguém chama", e não toca o tick.

**m4. O nível `dominio` do site e o nível `nome` falham em grafias comuns** — `013:103`; `norm_domain`/`norm_name`
vivos.

- `norm_domain('https://www.luby.com.br?utm=1')` = `luby.com.br?utm=1`, e `…:443/` = `luby.com.br:443`: query e
  porta sem barra não saem, e o nível "certeza" não casa.
- `norm_name('Luby Software do Brasil Ltda')` = `luby do brasil` (não casa com `luby`).
- `norm_name('Lubý')` = `lub`.

Não dá para mudar os normalizadores (são vivos), mas a **entrada** do `ob_cx_block_match` pode limpar
`[?#:].*$` do site antes de `norm_domain`, sem mudar a paridade (e-mail nunca tem query). Para as variantes de nome
da própria Luby, a saída barata é o nível "página da empresa" que já está nas dívidas, ou uma linha
`Luby Software do Brasil` com a dona.

**m5. Docs desalinhados.**

- **Datas.** O cabeçalho do `013` diz "Karime Kumagai, 14/10/2026". README, INDEX e `tasks.md` dizem 15/10, e o
  CX-11 diz "superado em 15/10". Uniformizar, com fuso.
- **A fonte única não foi atualizada.** `bloqueio-empresas.md` diz *"Fonte única desta regra… se algo aqui mudar,
  muda para as três"*. A 4.0 criou um **quarto consumidor** com um **nível novo** (domínio do site da página,
  4.1-d), e a Luby entrou na lista. Nada disso está lá: nem a tabela "Onde isto é usado", nem o §4, nem um aviso
  de que a `014` tem de ser rodada quando o §4 mudar.
- **PRD.** O RF-16 ainda lista "bounce" e "a própria Luby" como itens próprios. Falta anotar as decisões 4.1-e
  (bounce não corta) e 4.1-a (Luby via `block_company`), como já foi feito no techspec.
- **`04_task.md`, "Arquivos relevantes".** Ainda propõe `012_ob_cx_screen.sql` e `013_…paridade`. Os reais são
  `013`/`014`/`015`.
- **CX-42.** Mede o efeito só em matrícula. Falta dizer que **1 dos 11** está em `ob_eng_targets`, e que a rotina v1
  passa a pulá-lo (é o efeito desejado, mas é "a rotina v1" que a decisão cita). Também falta avisar que endereço
  `@luby.com.br` usado como destinatário interno de teste agora é `empresa_bloqueada` nos caminhos `ob_eng_*`.
- **`em_campanha` inclui a Talent Pool** (CX-43, de propósito). A 5.0/8.0 precisa decidir como isso aparece na
  planilha. O `bloqueio-empresas.md` §7.4 manda as skills não mencionarem essa campanha ao usuário.

**m6. Lacunas de teste.** A `013` tem 26 casos com o veredito escrito item a item, o que é muito bom. Mas nenhum
exercita M1 (opt-out só com e-mail), M2 (segunda empresa atual), M3 (`ob_suppression` `linkedin_url`/`domain`) ou
o `verdicts` depois da gravação (M4). O "determinístico" da #11 compara duas chamadas sobre uma rodada de **1**
item. Vale repetir sobre a R1 (26 itens), onde há empate de ordem possível (`em_campanha` com duas matrículas).

**m7. O `dry_run` trava a rodada com `FOR UPDATE`** — `013:231`. Simular segura a linha da rodada até o fim da
transação e faz o `ob_cx_enrich_reserve`/a colheita esperarem até o `lock_timeout`. É inofensivo hoje (a simulação
é rápida). Sugestão: `for update` só quando `not p_dry_run`.

## ✅ Destaques Positivos

- **Dono único chamado, não copiado.** `ob_eng_lead_suppression` e `ob_lead_opt_out` estão intactos. Provei por
  fora da suíte: nenhuma migration desde 01/10 os redefine, e os md5 batem com registros anteriores à tarefa.
- **Paridade honesta.** Mesma população e mesmo nível (2.374 sem e-mail); fixtures com o esperado **dos dois lados**;
  troca de nome em `block_company` movendo os dois juntos; e 3 mutantes **gerados do corpo vivo**, cada um pego no
  lead que deveria pegar (`b.name_norm`, sem `norm_name`, sem `blocked`). É o padrão a copiar.
- **Pré-condição que fecha a armadilha "sem empresa porque ninguém leu".** Conta run aberto (inclusive
  `inicio_incerto` sem custo), item sem perfil e empresa a buscar. Recusa com código e números.
- **Chave de pessoa sem normalizador novo.** Usa `ob_norm_linkedin` (o do motor) + `ob_cx_ident_canon` (o da 3.0),
  testada em 7 variantes de escrita, `%XX` e não-`/in/`. A duplicidade de normalização no motor ficou registrada
  como dívida.
- **Idempotência real.** Julga só `listado`; marca só liga; a contagem é da rodada inteira, então dry-run, gravar e
  repetir dão o mesmo número, e a soma fecha. `removido` não reabre.
- **LGPD.** O evento só leva números (a `013` #10 testa por regex que não há nome nem empresa). O retorno da RPC é
  agregado, e `EXECUTE` é só `service_role`.
- **Decisões da dona registradas como contrato**, com o efeito do dado medido (13 candidatos, 11 bloqueados, 1 em
  andamento) e a pendência da matrícula pausada **não** executada sem o "sim".
- **Desempenho medido** na rodada real: 1,2 s para 811 itens contra 12,8 mil leads.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (nomes em pt-BR por decisão do techspec; plpgsql como camada de regra) | ✅ |
| SQL / Postgres (`supabase-postgres-best-practices`: `security definer` só na escritora, `search_path`, volatilidade) | ✅ (m7) |
| Regra de bloqueio (`bloqueio-empresas.md` §4: dois níveis, nunca `name_norm`, um match, sem `market`) | ⚠️ (regra ✅; nível descartado, M4; fonte única não atualizada, m5) |
| RF-16 "zero suprimido escapa" | ❌ (M1, M2, M3) |
| Nada vivo muda (decisão 10) | ✅ (corroborado por fora) |
| `dry_run` padrão `true` | ✅ |
| Logging / trilha (`ob_cx_events` só números) | ✅ |
| LGPD | ✅ |
| REST/HTTP · React | — (não se aplica) |
| Testes | ⚠️ (paridade exemplar; lacunas da m6; m3) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério da `04_task.md` | Situação |
|---|---|
| **Zero pessoa suprimida escapa (RF-16), provado por caso** | ❌ Três caminhos de escape provados em experimento: opt-out sem URL (M1), segunda empresa atual (M2) e `ob_suppression` `linkedin_url` (M3). Todos latentes hoje. |
| Asserção explícita de que as fontes são por lead (requisito) | ❌ Não escrita, e falsa no esquema (M3). |
| Paridade idêntica na população sem e-mail, e falha com mutante | ✅ 2.374 / 12 / 12 / 0; 3 mutantes + troca de nome. |
| Dono e rotinas v1 byte a byte iguais | ✅ |
| Luby cortada por nome sem e-mail; bloqueada por nome sem e-mail e por domínio com e-mail | ✅ na fixture; ⚠️ M2 (2º emprego) e m4 (grafias). |
| Já respondeu / em campanha marcados, não cortados | ✅ |
| Mesma oferta cortada com motivo próprio; outra oferta entra | ✅ (m1: não reabre se a outra rodada abortar). |
| Triagem 2× com contagem idêntica; soma fecha | ✅ |
| Lista completa dos que saíram consultável (RF-15) | ⚠️ Está em `ob_cx_round_items`, não no `verdicts` como o contrato diz, e sem o porquê do bloqueio (M4). |

## Recomendações

1. **Antes da 5.0 (código, funções novas, sem tocar nada vivo):**
   - M2: todas as empresas atuais e seus sites entram no casamento;
   - M3: ler `ob_suppression` `linkedin_url` pela chave e `domain` pelo site, com a asserção por catálogo;
   - M4: `block_company_id` e `nivel` no `verdicts` e gravados no item; corrigir o CX-46.

   Cada um com fixture nova na `013`, re-rodar `013`/`014`/`006` no envelope de md5.
2. **M1:** registrar o limite como contrato e no critério de sucesso agora. Decidir com a dona se entra a marca
   provável por nome. Pôr a contagem do universo no evento.
3. Corrigir docs da m5, em especial a fonte única `bloqueio-empresas.md` (4º consumidor, nível do site, Luby na
   lista) e as anotações no PRD.
4. m2 (pré-condição ou marca no `verdicts`), m4 (limpar query/porta do site na entrada), m7 (`for update` só
   gravando).
5. Trocar o caso 03 da `015` por uma busca de chamadores em `pg_proc` (m3).
6. Fechar as lacunas de teste da m6.
7. Só então marcar a `04_task.md`. A pendência da matrícula do colega na campanha pausada continua com a dona, bem
   tratada como está: pausada, nada enviado, a varredura mostra, e parar só com o "sim".

## Veredito

**MUDANÇAS SOLICITADAS.** A peça está bem construída e excepcionalmente bem provada no que se propôs a provar:

- corpos, migration e placares batem com os arquivos;
- a paridade com o dono é feita no nível certo e sabe falhar;
- a pré-condição fecha a armadilha do "sem empresa";
- nada vivo mudou, o que confirmei independentemente;
- a decisão da Luby foi medida e registrada.

Mas o critério nº 1 da tarefa, **zero pessoa suprimida escapa, provado por caso**, não vale. Há três caminhos reais,
cada um mostrado em experimento desfeito:

- opt-out só por e-mail (70% dos opt-outs do pool);
- segunda empresa atual (1 em 5 perfis reais);
- a trava por `linkedin_url` que o próprio plano manda preencher.

Além disso, a tarefa pedia uma asserção explícita para isso, e ela não foi escrita. E o contrato que a 5.0 vai usar
para a lista nominal (CX-46) está errado, e perde o "porquê" do bloqueio que o RF-16 exige.

Nada disso está em risco **agora**: a rodada real recusa a triagem, `ob_suppression` não tem linha `linkedin_url` e
nenhum opt-out sem URL casa com a rede. As correções de M2–M4 são locais, em funções novas. Devem entrar antes de a
5.0 começar a consumir a triagem. O M1 precisa, no mínimo, virar limite escrito antes de a tarefa ser marcada.

---

## Tratamento (15/10/2026, mesma sessão)

Delta em [`../../016_ob_cx_screen_review.sql`](../../016_ob_cx_screen_review.sql), aplicado em **duas** migrations
(`ob_cx_screen_v2_review` + `ob_cx_screen_v2_verdicts`; o conector do MCP devolveu `declined` para a versão única, que
removia a `ob_cx_screen_verdicts` antiga) e já refletido no `013_ob_cx_screen.sql`, que é o estado atual. Os 5 corpos
conferem por md5 de `prosrc` com o arquivo (`linkedin_ident 7d0f989c`, `site_domain f1f786d3`, `block_match 9de4f036`,
`verdicts bf725cdd`, `screen 53c04f71`). Placares re-rodados e conferidos em `query_logs` (02:31–02:34 UTC):
`013` **15/15** (`d40e85e2…`), `014` **6/6** (`8fb3ce7d…`, regra nova), `015` **5/5** (`6e75f728…`), `006` **12/12**.

| Achado | Tratamento |
|---|---|
| **M1** opt-out em lead sem URL | **Limite escrito** (CX-48) + `limites.leads_opt_out_sem_linkedin` no retorno e no evento (hoje 32). A marca "provável" por nome é decisão da dona — levada a ela. |
| **M2** só a 1ª empresa atual | Todas as empresas atuais (`experience` sem fim ou `Present`): nome, página e site. Fixtures `zzt13-luby-2a` (bloqueia), `zzt13-luby-passado` (passa), `zzt13-exp-site` (site da 2ª página). |
| **M3** `ob_suppression` por valor | `linkedin_url` (chave `ob_cx_linkedin_ident`, qualquer reason) e `domain` (site + domínio do e-mail dos leads; unsubscribe/complaint/manual) ⇒ `opt_out`. Asserção 15: os tipos pelo CHECK (`domain,email,linkedin_url` — tipo novo quebra a suíte), o dono só lê `email`, a triagem lê os outros dois. |
| **M4** qual empresa / nível / fonte | Coluna `ob_cx_round_items.motivo_detalhe` (≤ 512, sem nome de pessoa): `{fonte perfil\|lead, block_company_id, nivel}` · `{fonte lead\|supressao_*}` · `{round_id}`. CX-46 corrigido: a lista nominal sai de `ob_cx_round_items`. Asserção 14. |
| m1 abordado não reabre | Registrado como limite no CX-43. |
| m2 verdicts sem pré-condição | Documentado no corpo e no CX-46. |
| m3 caso 03 da `015` | Mantido (a 4.6 pede o `ob_tick` em dry-run, fora de minuto par) **e** acrescentado o caso 05: ninguém fora de `ob_cx_*` chama as funções (pg_proc, gatilhos, cron). |
| m4 site sujo / "Luby do Brasil" | `ob_cx_site_domain` (sem `?`, `#`, `:porta`), fixture `zzt13-sup-dom` com `:8080?x=1`. A variante "Luby Software do Brasil" foi levada à dona (é linha em `block_company`, vale para todo o motor). |
| m5 docs | Datas alinhadas (14/10 Brasília × 15/10 UTC); `bloqueio-empresas.md` com o 4º consumidor, o nível pelo site e a Luby; RF-16 anotado no PRD; nomes de arquivo na `04_task.md`; CX-42 com `ob_eng_targets` e o destinatário de teste `@luby.com.br`; nota da Talent Pool em `em_campanha` para a 5.0/8.0 (CX-43). |
| m6 suítes | Fixtures de M2–M4 na `013`; determinismo na rodada de 32 itens (asserção 06). |
| m7 `dry_run` trava | Só trava gravando. |

Resto do review: `ob_cx_screen_verdicts_v1_obsoleta` fica no banco (fechada, sem chamador) — **apagar pelo SQL Editor**
(dívida no README).
