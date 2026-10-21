# Lista de bloqueio de empresas (`block_company`)

**Fonte única desta regra.** As três skills que falam de bloqueio — `criar-campanha-outbound` (Fase 5a),
`adicionar-leads-campanha` (passo 4a) e `bloqueio-empresas` (`/bloqueio`) — leem **este** arquivo. Nenhuma
delas reescreve a regra por conta própria; se algo aqui mudar, muda para as três.

**Projeto-alvo:** Supabase `pbvjsixlqnuzcnqahbxu` (nearsmart), sempre via `execute_sql`.

---

## 1. O que é a lista

`public.block_company` é a lista de **empresas que a Luby não prospecta**: clientes, empresas do grupo,
parceiros, concorrentes, ex-clientes e quem pediu para sair. Uma pessoa que trabalha numa dessas empresas
não pode entrar numa campanha de cold outreach.

Retrato em **28/08/2026** (os números mudam — reconfira, não cite de cabeça):

| | |
|---|---|
| Linhas | 54, **todas** com `blocked = true` |
| Vieram de `clients` (automático) | 44 (`origem='clients'`) |
| Cadastradas na mão | 10 (`origem='manual'`) |
| Com domínio preenchido | 52 |
| Sem motivo (`null`) | 3 |
| Mercado | 30 `us` · 24 `br` |

```sql
-- o retrato atual, sempre que precisar
select count(*) filter (where blocked)          as bloqueadas,
       count(*) filter (where origem='clients') as de_clientes,
       count(*) filter (where origem='manual')  as manuais,
       count(*) filter (where motivo is null)   as sem_motivo
  from block_company;
```

Colunas que importam: `company_name`, `domain`, `domain_norm` (**gerada**), `name_norm` (**gerada** — leia a
§4), `motivo`, `market` (`br`|`us`), `blocked`, `origem` (`manual`|`clients`), `client_id`, `atualizado_por`,
`nota`, `last_update`.

`atualizado_por` e `nota` existem desde a migração M1 (27/08/2026) e são **o rastro**: quem mexeu e por quê.
A skill preenche `atualizado_por` **sempre**, e **nunca** o inventa — é o nome que o usuário der, igual à
regra do responsável da campanha.

---

## 2. Os 6 motivos (lista fechada)

```
cliente · empresa do grupo · parceiro · concorrente · ex-cliente · opt-out
```

É uma `check` no banco (`block_company_motivo_check`) — qualquer outro valor é rejeitado na hora. Ao
cadastrar, ofereça **estes seis** e só estes; não aceite texto livre (era assim antes, e o mesmo motivo
aparecia em grafias diferentes).

**`null` também é válido** e hoje existe em 3 linhas. Ao mostrar, escreva **"não informado"** — e diga o que
isso significa:

> *"Essa empresa está bloqueada, mas ninguém registrou o porquê. Dá para tirar da campanha do mesmo jeito;
> só não dá para saber se é cliente atual ou uma decisão antiga que já não vale."*

Motivo em branco **enfraquece a decisão** do usuário. Não esconda isso, e não invente um motivo para
preencher a lacuna.

---

## 3. A relação `clients` ⇄ `block_company` (não escreva nas duas)

Quem é **cliente** entra em `public.clients`. O trigger `trg_clients_sync_block` (função
`tg_sync_client_to_block()`, `AFTER INSERT OR UPDATE`) cria ou adota a linha de bloqueio sozinho:

- **`INSERT` em `clients`** → o trigger procura em `block_company` uma linha com o mesmo domínio normalizado
  e sem `client_id`. Achou: **adota** (grava `client_id`, `origem='clients'` e `motivo='cliente'` se estava
  vazio). Não achou: **insere** a linha nova com `motivo='cliente'`, `blocked=true`, `origem='clients'`.
- **`UPDATE` em `clients`** → sincroniza nome, domínio, mercado, setor, LinkedIn e localização na linha
  ligada por `client_id`.

Três consequências práticas:

1. **Motivo = cliente ⇒ escreva em `clients`, não em `block_company`.** Inserir nas duas na mão duplica o
   registro — e o índice único parcial em `domain_norm` (`block_company_domain_norm_uidx`) faz o insert cego
   **falhar** quando o domínio já está lá. Consulte antes de cadastrar, sempre.
2. **Preencha `country` E `company_country` ao inserir o cliente.** O trigger usa
   `coalesce(new.company_country, new.country)`. Só um dos dois ainda funciona; nenhum deixa a empresa sem
   país na lista de bloqueio.
3. **`clients.is_active = false` NÃO desbloqueia.** O ramo de `UPDATE` do trigger não mexe em `blocked`.
   Deixar de ser cliente e liberar a prospecção são **duas** ações — por isso o fluxo de remover pergunta
   qual das duas o usuário quer (§6.6).
4. **O trigger NÃO preenche `atualizado_por`.** Ele copia nome, domínio, mercado, setor, LinkedIn e
   localização — e para aí. A linha nasce **sem dono**, que é justamente o que o rastro veio resolver. Quem
   cadastra pelo caminho `clients` tem que carimbar `atualizado_por` (e a `nota`) num `update` logo depois.
   Verificado em produção no teste de 28/08/2026.

`client_id` e `origem='clients'` marcam quem veio por esse caminho. `origem='manual'` é tudo que foi
cadastrado direto na lista.

---

## 4. Os dois níveis de casamento — e o gotcha do `name_norm`

Uma pessoa casa com uma empresa bloqueada de duas maneiras:

| Nível | valor de `block_match` | Regra | Quando |
|---|---|---|---|
| **certeza** | `dominio` | `norm_domain(split_part(email,'@',2)) = b.domain_norm` | o lead tem e-mail |
| **provável** | `nome` | `norm_name(<empresa do lead>) = norm_name(b.company_name)` | o lead **não** tem e-mail |

**Por que o nível "provável" existe:** lead que veio só com LinkedIn não tem e-mail, logo não tem domínio —
o único jeito de reconhecer a empresa é o nome normalizado. E nome normalizado **casa homônimo**: duas
empresas diferentes com o mesmo nome viram o mesmo `norm_name`. Por isso o nível se chama *provável* e a
skill mostra "nome parecido (pode ser homônimo)" — nunca "certeza".

> ### ⚠️ Nunca use a coluna `b.name_norm`. Calcule `norm_name(b.company_name)` na hora.
>
> `name_norm` é uma coluna **gerada** assim:
> `CASE WHEN norm_domain(domain) IS NULL THEN norm_name(company_name) ELSE NULL END`.
> Ou seja: fica **`NULL` sempre que a empresa tem domínio** — hoje 52 das 54 linhas.
>
> **Consequência de usar `name_norm`:** o nível "provável" **nunca casaria**, e a consulta devolveria zero
> **parecendo** que ninguém está bloqueado. Zero silencioso é pior que erro. Todas as RPCs da §6 usam
> `norm_name(b.company_name)` calculado na hora, de propósito.

**Corolário sobre `public.is_blocked(p_domain, p_company_name)`:** essa função já existia antes deste ciclo,
**nenhuma parte do motor a chama**, e ela **tem exatamente esse defeito** — o ramo por nome compara
`b.name_norm`, nulo para 52 das 54 empresas. Não a use como atalho de conferência: ela acerta o nível
"certeza" e erra o "provável" em silêncio. Use as RPCs da §6.

Mais duas regras do casamento:

- **Sem filtro de `market`.** Bloqueio vale nas duas verticais; `market` é cadastro, não escopo.
- **Uma pessoa casa com no máximo UMA empresa**, com `dominio` ganhando de `nome`. Ninguém aparece duas vezes.

---

## 5. ⭐ BLOCO CANÔNICO — mostre ISTO ao usuário

> **Reproduza este bloco.** Ele é igual em `criar-campanha-outbound` e em `adicionar-leads-campanha` —
> reescrever a redação em cada skill é exatamente como as duas divergem.

**Zero achados → não fale nada.** Nada de "conferi e está tudo limpo": é ruído. Siga para o próximo passo.

**Com achados** (exemplo com empresas fictícias):

---

Antes de seguir: **3 empresas da sua lista estão na lista de bloqueio.**

| Empresa | Motivo | Pessoas | Como identifiquei |
|---|---|---|---|
| Acme Bank | cliente | 8 | domínio (certeza) |
| Northwind | concorrente | 2 | domínio (certeza) |
| Contoso | *não informado* | 1 | nome parecido (pode ser homônimo) |

Para cada uma, o que faço?

- **tirar só desta campanha** — *(sugerido)* as pessoas continuam guardadas no banco, só ficam fora desta campanha
- **não contatar nunca** — marca essas pessoas para nenhuma campanha, agora ou depois
- **ignorar e mandar mesmo assim**

Quer aplicar **"tirar só desta campanha"** em todas, ou decidir uma a uma?

---

Regras deste bloco, sem exceção:

- A sugerida é **sempre** "tirar só desta campanha", nos **dois** níveis de casamento.
- **"ignorar" nunca vem sugerida.** Aparece como opção, sem recomendação.
- Motivo vazio aparece como *não informado*, e você **diz** que isso enfraquece a decisão (§2).
- Casamento por nome aparece como **"nome parecido (pode ser homônimo)"**, nunca como certeza.
- A tabela é **agregada por empresa**. Nunca liste nome ou e-mail das pessoas.
- No relato final, depois de aplicar: *"as pessoas dessas empresas ficaram guardadas no banco, mas fora
  desta campanha"*.

Depois da resposta, uma chamada de `ob_block_apply_decision` **por empresa** (§6.2).

---

## 6. As 6 RPCs

Assinaturas conferidas contra o banco em 28/08/2026. Todas são `security definer` com
`set search_path to 'public'`, todas devolvem `jsonb`, e nenhuma tem `execute` para `anon`
(só `service_role` e `authenticated`).

**A campanha Talent Pool é excluída dentro das próprias funções** que varrem matrículas — não é preciso
filtrar na skill, e **a skill não menciona essa campanha ao usuário**.

### 6.1 `ob_block_check_job(p_job_id uuid)` — o cruzamento

Roda **depois do `process`** da ingestão e **antes do `confirm`**. Lê o lote em `ob_import_staging`, carimba
`block_company_id` e `block_match` nas linhas que casaram, e devolve o resumo **agregado por empresa**.

```sql
select ob_block_check_job('<JOB_ID>');
```

```jsonc
{ "job_id": "…", "total_empresas": 3, "total_pessoas": 11,
  "empresas": [ { "block_company_id": "…", "company_name": "Acme Bank", "motivo": "cliente",
                  "market": "us", "match": "dominio", "pessoas": 8 } ] }
```

- Idempotente: rodar 2× dá o mesmo JSON.
- Só olha linhas válidas e ainda **sem decisão** — decisão já tomada não reaparece.
- `motivo` volta `null` quando não há motivo; **a skill** escreve "não informado".
- Sem achados: `total_empresas: 0` e `empresas: []` — **nunca `null`**. Zero é zero de verdade.
- **Job inexistente levanta exceção**, não devolve vazio. Se der erro, o lote está errado — não siga.
- **Não faz:** não decide, não tira ninguém, não marca lead, não toca em campanha.

### 6.2 `ob_block_apply_decision(p_job_id uuid, p_block_id uuid, p_decisao text)` — grava a decisão

Uma chamada **por empresa**, com a decisão que o usuário escolheu no bloco da §5.

`p_decisao` ∈ `excluir_campanha` | `nunca_contatar` | `ignorar` (qualquer outro valor → exceção).

```sql
select ob_block_apply_decision('<JOB_ID>', '<BLOCK_ID>', 'excluir_campanha');
```

Retorno: `{"decisao":"…","linhas":12,"leads_marcados":8}` (`leads_marcados` é 0 fora do `nunca_contatar`).

- `excluir_campanha` → as pessoas ficam fora **deste** lote; continuam em `ob_leads`, sem `do_not_contact`.
- `nunca_contatar` → além disso, marca os leads com `do_not_contact=true` e o marcador
  `_dnc_origem='block_company'` + `_dnc_block_id`. É o marcador que permite desfazer depois.
- `ignorar` → só registra a escolha. Não tira ninguém, não marca ninguém.
- **Nunca adota `do_not_contact` de terceiro.** Quem já estava marcado por outra razão (opt-out, inclusive
  sem marcador) não é tocado — senão o `ob_block_undo` o liberaria depois, e liberar um opt-out é violação
  de consentimento.
- Escopo restrito ao `p_job_id`: nenhuma linha de outro lote é alcançada.
- 🚦 **Só depois do "sim" do usuário** — é a decisão dele, não sua.

### 6.3 `ob_import_enroll(p_job_id uuid, p_campaign_id uuid, p_dry_run boolean)` — quem entra de fato

Não é uma RPC nova, mas mudou: no `confirm`, quem tem `block_decision` em `excluir_campanha` ou
`nunca_contatar` **não é matriculado**. `null` (o caso normal) e `ignorar` entram.

**A assinatura está congelada** — a edge `ob-ingest-leads` chama essa função em produção por parâmetro
nomeado e lê a chave `load_result` do retorno. Nada aqui republica edge function.

### 6.4 `ob_block_scan_enrollments(p_block_id uuid)` — a varredura (só leitura)

Quem dessa empresa **já está** dentro de alguma campanha em andamento. Roda ao **bloquear** uma empresa nova.

```sql
select ob_block_scan_enrollments('<BLOCK_ID>');
```

```jsonc
{ "block_company_id": "…", "company_name": "Acme Bank", "total_pessoas": 14, "total_campanhas": 2,
  "campanhas": [ { "campaign_id": "…", "campaign_name": "IA Agêntica BR", "status": "active",
                   "pessoas": 9, "ja_receberam": 5 } ] }
```

- **`total_pessoas` é `distinct`, não a soma das campanhas.** Quem está em duas campanhas conta 1 no total
  e 1 em cada linha. **Somar a coluna "pessoas" relata gente demais** — não some.
- `ja_receberam` = quantas dessas pessoas já receberam algum toque (e-mail ou LinkedIn).
- Considera matrícula parável (`enrolled`, `active`, `waiting`, `paused_sender`, `error`) em campanha que não
  está arquivada nem concluída.
- **Não faz:** não para ninguém, não escreve nada. Empresa inexistente → exceção (não vazio).

Apresente assim, e **pergunte**:

> Achei **14 pessoas da Acme** em campanhas em andamento:
> · IA Agêntica BR — 9 pessoas (**5 já receberam o 1º e-mail**)
> · Partner Network US — 5 pessoas (ainda não receberam nada)
>
> Paro em todas, ou escolho por campanha?

### 6.5 `ob_block_stop_enrollments(p_block_id uuid, p_campaign_ids uuid[], p_por text)` — para

Só nas campanhas que o usuário escolheu.

```sql
select ob_block_stop_enrollments('<BLOCK_ID>', array['<CAMPAIGN_ID>']::uuid[], '<quem pediu>');
```

Retorno: `{"block_company_id":"…","total_paradas":9,"campanhas":[{"campaign_id":"…","campaign_name":"…","paradas":9}]}`

- **Array vazio ou nulo levanta exceção.** "Nenhuma campanha" **não** significa "todas" — nunca chame sem lista.
- `p_por` é **obrigatório** e vem do usuário. Nunca preencha sozinha.
- Marca `status='do_not_contact'` e `error_reason='bloqueio:<block_id>'` — essa string exata é a chave de
  reversão. `next_run_at` é preservado de propósito.
- **Não toca em `ob_leads`**: marcar o lead pararia a pessoa também nas campanhas que o usuário mandou seguir.
- 🚦 **Só depois do "sim" com os números da §6.4 na frente do usuário.** Isto para envio para gente real.

### 6.6 `ob_block_undo(p_block_id uuid)` — desbloquear

Libera **só** os leads que este bloqueio marcou, e **lista** as matrículas que este bloqueio parou.

```sql
select ob_block_undo('<BLOCK_ID>');
```

Retorno:
`{"block_company_id":"…","leads_liberados":8,"matriculas_paradas":[{"campaign_id":"…","campaign_name":"…","status_campanha":"paused","pessoas":9}]}`

- Filtro **duplo**: `_dnc_origem='block_company'` **e** `_dnc_block_id=<este bloqueio>`. Quem está
  `do_not_contact` por vontade própria **continua fora** — sempre.
- **Não reativa nada.** Só lista. Quem decide é o usuário, campanha por campanha.
- Diga quantas pessoas foram liberadas, e pergunte se as matrículas listadas devem voltar.
- Se a empresa veio de `clients` (`origem='clients'` / `client_id` preenchido), **pergunte antes**, nunca
  decida: *"essa empresa está registrada como cliente ativo. Ela deixou de ser cliente, ou é só para liberar
  a prospecção mantendo o registro?"* Primeiro caso → também `clients.is_active=false`; segundo → não toque
  em `clients` (§3, consequência 3).

### 6.7 `ob_block_reactivate_enrollments(p_block_id uuid, p_campaign_ids uuid[], p_por text)` — reativa

```sql
select ob_block_reactivate_enrollments('<BLOCK_ID>', array['<CAMPAIGN_ID>']::uuid[], '<quem pediu>');
```

Retorno: `{"block_company_id":"…","total_reativadas":9,"campanhas":[…],"aviso":"…"}`

- Mesmas travas da §6.5: lista vazia → exceção; `p_por` obrigatório; só o que **este** bloqueio parou.
- **Duas perdas de informação, e você precisa dizê-las em português antes de rodar:**
  1. as matrículas voltam como **ativas** — quem estava "esperando" ou travado por remetente pausado **não**
     volta ao estado anterior;
  2. o agendamento é descartado (volta como "agora") — **campanha no ar volta a enviar no próximo ciclo**,
     em minutos.
- 🚦 **Só depois do "sim".** Isto faz gente real voltar a receber mensagem.

---

## 7. Limites — diga, não esconda

1. **O motor não confere bloqueio na hora de enviar.** A checagem acontece em **dois** momentos: na
   **entrada de leads** (criar campanha / adicionar leads) e ao **bloquear** uma empresa (a varredura).
   Fechar isso exigiria mexer no `ob_tick` — fora deste ciclo.
2. **Quem já estava dentro antes de a empresa ser bloqueada só sai se alguém rodar a varredura** (§6.4 →
   §6.5). Não é automático. Ao bloquear uma empresa, **sempre** ofereça a varredura.
3. **`scripts/csv_to_ob_leads.py` NÃO confere bloqueio.** É o gerador offline de emergência: valida CSV e
   imprime SQL, sem tocar no banco e **sem cruzar com a lista**. Se o caminho sancionado
   (`ob-ingest-leads`) estiver fora do ar e você cair nele, **avise o usuário na hora**: *"essa lista não
   passou pela conferência de empresas bloqueadas — dá para conferir depois de subir."*
4. **A campanha Talent Pool está fora deste mecanismo**, por decisão explícita: as funções a excluem e as
   skills **não a mencionam** ao usuário.
5. **Empresa sem motivo aparece como "não informado"** até alguém preencher (§2).
6. **Casamento por nome é probabilístico.** Homônimo acontece; por isso o nível se chama "provável", a
   sugestão continua sendo "tirar só desta campanha" — reversível — e nunca "não contatar nunca".

---

## Onde isto é usado

| Skill | Momento |
|---|---|
| `criar-campanha-outbound` | **Fase 5a**, entre o `process` e o `confirm` da ingestão |
| `adicionar-leads-campanha` | **passo 4a**, mesma posição, com confirmação separada da confirmação do lote |
| `bloqueio-empresas` (`/bloqueio`) | adicionar · remover · consultar, e a varredura ao bloquear |
| triagem das conexões (`ob_cx_screen`, feature `conexoes/`, tarefa 4.0) | antes da nota de aderência: quem tem lead passa pelo `ob_eng_lead_suppression`; quem não tem cai em `ob_cx_block_match`, que usa **os dois níveis desta §4** sobre o nome da empresa (perfil e página) **e mais um nível "certeza" próprio**: o **domínio do site** da página da empresa (`domain_norm`), porque conexão de LinkedIn não traz e-mail. A paridade do nível "nome" com o dono é provada pela suíte `conexoes/014`. Ver `conexoes/README.md` (CX-42…CX-48) |

> **A própria Luby está na lista desde 14/10/2026** (decisão da Karime na tarefa 4.0 de `conexoes/`): `Luby`
> (`luby.com.br`) e `Luby US`, motivo `empresa do grupo`. Vale para **todas** as campanhas e para a rotina v1.
> Efeito colateral: o destinatário interno de teste (`@luby.com.br`) passa a ser `empresa_bloqueada` nos caminhos
> `ob_eng_*`. "Luby Software do Brasil" normaliza para `luby do brasil` e **não** casa com nenhuma das duas.

A camada de linguagem continua sendo `references/como-falar-com-usuario.md` desta mesma skill-base: esconda
a máquina (SQL, `staging`, `job_id`), **mostre a decisão de negócio**.
