# 📗 Manual — Como criar uma campanha de LinkedIn (v4)

> ## ⚠️ ATENÇÃO — ESTE MANUAL É DO MOTOR **LEGADO** (`li_*`)
> Desde **13/07/2026** as campanhas reais rodam na **Outbound Machine V3 (`ob_*`)**, não aqui.
> A 1ª campanha real (**Talent Pool US**) está **AO VIVO no `ob_*`** — e o motor `li_*` está
> **desligado de propósito** (não carregar a mesma audiência nos 2 motores = contato duplicado).
>
> - **Para OPERAR a campanha ao vivo** → **`campanhas/talent-pool/RUNBOOK-talent-pool-live.md`**
> - **Para entender o motor `ob_*`** → `implementacoes/INDEX.md` + `PLANO-FASE2-merge-linkedin.md`
> - **Este manual** continua válido só como referência do executor LinkedIn (`li_senders`,
>   `unipile-push`, `gen-li-copy`, a TRAVA de resposta) — que o `ob_*` **reusa** por baixo.
>
> **Não crie campanha nova seguindo os passos abaixo** sem falar com a Karime.

Guia **passo a passo, bem mão-na-massa**. Você configura tudo no **Supabase → SQL Editor**: cola o comando, troca só o que está em **MAIÚSCULAS**, e clica em **Run**. Não precisa saber programar.

> ℹ️ **Atualização v4:** a **sequência de toques agora é configurável por campanha** (tabela `li_sequence_steps`) — campanha A pode ter 2 toques, B pode ter 4, cada passo com sua própria copy. Toda campanha nova já nasce com a sequência padrão (convite seco + 1 mensagem), então **nada muda se você não quiser mexer**. Veja o novo *Passo 2 e meio*. (v3: a copy vive em `prompts` + `prompt_configs`; convite **seco**; mensagem **no dia seguinte** ao aceite.)

---

## Em 1 minuto: como o sistema funciona
1. Você **cria uma campanha** (diz o público, a copy e as regras). Ela já vem com a **sequência padrão** (convite + 1 mensagem) — dá pra mudar o número de toques se quiser.
2. Você **carrega os leads** (1 comando).
3. O **robô** assume sozinho: segue a **sequência de toques** da campanha (convite → espera o **aceite** → mensagem no **dia seguinte** → follow-ups, se você configurar) → **avisa no Discord** quando alguém responde.

**Você só mexe nos passos 1 e 2. O resto é automático.**

## O que você precisa pra criar uma campanha
São **3 coisas** + **1 comando**:
- ✅ **Um sender ativo** (conta de LinkedIn que dispara) — *Passo 1*
- ✅ **Escolher a copy** (normalmente você só usa uma pronta) — *Passo 2*
- ✅ **Criar a campanha** (junta público + copy + regras) — *Passo 2*
- ▶️ **Carregar os leads** — *Passo 3*

---

## Passo 1 — Ter um sender ativo (pré-requisito)
Um "sender" é a conta de LinkedIn que envia. Sem pelo menos um **ativo**, a campanha carrega os leads mas ninguém dispara.

Ver os senders:
```sql
select display_name, market, active from li_senders;
```
Hoje o **Wagner (us)** está ativo. Se o que você quer usar estiver `active = false`, veja *"Ativar um sender"* no fim.

---

## Passo 2 — Criar a campanha ⭐ (o principal)

**Pra criar uma campanha, você ajusta estes 6 campos:**

| Campo | O que é | O que colocar |
|---|---|---|
| `name` | Nome da campanha (livre) | Ex.: `Talent Pool US - Julho` |
| `market` | Mercado / idioma | `us` (inglês) ou `br` (português) |
| `audience_kind` | Quem entra | `offer` (as vagas-alvo que o sistema já monta) |
| `prompt_version` | Qual copy usar | `li-offer-ai-v1` (IA escreve) ou `li-offer-tpl-v1` (texto fixo) |
| `invite_note_mode` | O convite leva texto? | `none` = convite **seco** (recomendado) · `copy` = convite com a nota · `generic` = nota fixa |
| `daily_intake` | Quantos leads novos por carga | Ex.: `30` |

**Comando pra criar** (copie, troque as MAIÚSCULAS, e rode):
```sql
insert into li_campaigns (name, market, audience_kind, prompt_version, invite_note_mode, daily_intake, active)
values (
  'NOME DA CAMPANHA',   -- ex.: Talent Pool US - Julho
  'us',                 -- us ou br
  'offer',              -- deixe 'offer'
  'li-offer-ai-v1',     -- a copy (veja a lista com: select id from prompts;)
  'none',               -- none = convite seco (recomendado)
  30,                   -- leads novos por carga
  true                  -- ativa
);
```

**Como mudar cada coisa depois** (é só um `update`, trocando o valor):
```sql
-- volume por carga:
update li_campaigns set daily_intake = 50        where name = 'NOME DA CAMPANHA';
-- trocar a copy:
update li_campaigns set prompt_version = 'li-offer-tpl-v1' where name = 'NOME DA CAMPANHA';
-- convite com texto em vez de seco:
update li_campaigns set invite_note_mode = 'copy' where name = 'NOME DA CAMPANHA';
-- pausar a campanha:
update li_campaigns set active = false           where name = 'NOME DA CAMPANHA';
```

---

## Passo 2 e meio — A sequência de toques (steps) 🆕

Aqui você decide **quantos toques** a campanha tem e **o que é cada um**. Toda campanha nasce com a sequência **padrão** — não precisa fazer nada:

| passo | ação | copy | espera |
|---|---|---|---|
| 1 | convite (seco) | — | — |
| 2 | mensagem | a copy da campanha | 1 dia após o aceite |

**Ver a sequência** de uma campanha:
```sql
select step_no, action, prompt_version, wait_days, stop_on_reply
from li_sequence_steps
where campaign_id = (select id from li_campaigns where name = 'NOME DA CAMPANHA')
order by step_no;
```

Cada linha é **um toque**. As colunas:
- `action` — `invite` (convite) · `message` (mensagem) · `inmail` (InMail, contas Recruiter)
- `prompt_version` — a copy **daquele passo** (deixe vazio/`null` no convite seco)
- `wait_days` — dias de espera antes de disparar (na 1ª mensagem, conta a partir do **aceite**; nas seguintes, a partir do toque anterior)
- `stop_on_reply` — se a pessoa respondeu, para a sequência

**Quer 4 toques (convite + 3 mensagens)?** Só adicionar as linhas 3 e 4:
```sql
insert into li_sequence_steps (campaign_id, step_no, action, prompt_version, wait_days, stop_on_reply)
values
  ((select id from li_campaigns where name = 'NOME DA CAMPANHA'), 3, 'message', 'li-followup-1', 3, true),
  ((select id from li_campaigns where name = 'NOME DA CAMPANHA'), 4, 'message', 'li-followup-2', 5, true);
```
(Os prompts `li-followup-1`/`li-followup-2` você cria como na seção *"Mexer na copy"* mais abaixo.)

**Mudar um passo** (ex.: esperar 2 dias em vez de 1 na mensagem):
```sql
update li_sequence_steps set wait_days = 2
where campaign_id = (select id from li_campaigns where name = 'NOME DA CAMPANHA') and step_no = 2;
```

**Tirar um passo:**
```sql
delete from li_sequence_steps
where campaign_id = (select id from li_campaigns where name = 'NOME DA CAMPANHA') and step_no = 4;
```

> 🔒 O robô garante sozinho, em qualquer sequência: **convite → espera o aceite → mensagem**; quem já é conexão (1º grau) **pula o convite**; e os caps por conta, anti-rajada e janela comercial continuam valendo.

---

## Passo 3 — Carregar os leads

**Primeiro confira quantos viriam** (não insere nada):
```sql
select li_load_campaign(
  (select id from li_campaigns where name = 'NOME DA CAMPANHA'),
  30,     -- quantos
  true    -- true = só CONFERIR
);
```
→ Volta tipo `{"would_enqueue": 30, "active_senders": 1}`. Confere o número.

**Agora carrega de verdade** (troca o último `true` por `false`):
```sql
select li_load_campaign(
  (select id from li_campaigns where name = 'NOME DA CAMPANHA'),
  30,
  false   -- false = CARREGA
);
```
Pronto — os leads entraram na fila. O robô assume daqui. 🎉

> 🔒 Cada pessoa entra em **uma** campanha só (o sistema não duplica).

---

## Passo 4 — Acompanhar
**Visão geral** (cada lead tem um status de ciclo-de-vida):
```sql
select status, count(*) from li_outbox
where campaign_id = (select id from li_campaigns where name = 'NOME DA CAMPANHA')
group by status;
```
Status: `li_queued` (na fila) → `li_running` (na sequência: convidando / esperando aceite / mandando mensagens) → `li_replied` (respondeu 🎉) ou `li_completed` (fez todos os toques sem resposta). `li_error` = deu erro.

**Detalhe toque a toque** (o que foi disparado em cada passo — a copy real, quando saiu):
```sql
select o.person_id, s.step_no, s.action, s.status, s.sent_at, left(s.body_text, 60) as copy
from li_outbox_steps s join li_outbox o on o.id = s.outbox_id
where o.campaign_id = (select id from li_campaigns where name = 'NOME DA CAMPANHA')
order by o.created_at, s.step_no;
```

**Respostas** caem no **Discord** na hora, e também aqui:
```sql
select reply_at, send_user_name as sender, reply_message_text as resposta
from messages_received where channel = 'linkedin' order by reply_at desc;
```

---

## Entendendo o convite (vale a pena ler)
Com `invite_note_mode = 'none'` (o padrão), o robô manda um **convite seco** (sem mensagem) — isso **aumenta a taxa de aceite** e não "queima" a abordagem. Só **depois que a pessoa aceita**, e **no dia seguinte**, ele manda a **mensagem personalizada**. Isso protege as contas (essencial pras contas Recruiter, que precisam de boa taxa de resposta).

Quer o convite **com** um textinho? Use `invite_note_mode = 'copy'` (usa a copy) ou `'generic'` (uma nota fixa que você define na coluna `generic_connection_note` da campanha).

---

## (Avançado) Mexer na copy / criar um prompt novo
Você quase nunca precisa — use `li-offer-ai-v1` ou `li-offer-tpl-v1`. Mas se precisar:

A copy vive em **2 tabelas**:
- **`prompts`** = o **texto** (`id` + `prompt`).
- **`prompt_configs`** = as **configurações** (`mode` ai/template, `llm_model`, limites de caracteres).

> ⚠️ **Regra de ouro:** nunca reescreva um prompt existente — **crie uma versão nova** (ex.: `li-offer-ai-v2`). Assim o histórico de "qual copy foi usada em cada pessoa" não se perde.

**Criar uma copy de TEXTO FIXO (template):**
```sql
insert into prompts (id, prompt) values ('li-minha-tpl-v1', null);
insert into prompt_configs (prompt_id, channel, mode, template_message, active)
values ('li-minha-tpl-v1', 'linkedin', 'template',
  'Oi {first_name}, sobre a vaga de {offer_job_title}: tenho um perfil que encaixa. Topa conversar?', true);
```

**Criar uma copy de IA** (a IA escreve por pessoa):
```sql
insert into prompts (id, prompt) values ('li-minha-ai-v1',
  'Você é especialista de aquisição de talentos... [suas instruções]. Responda SOMENTE em JSON com os campos connection_note, first_message e elementos_usados. Idioma: {language}.');
insert into prompt_configs (prompt_id, channel, mode, llm_model, active)
values ('li-minha-ai-v1', 'linkedin', 'ai', 'google/gemini-2.0-flash-001', true);
```

Variáveis `{entre chaves}` que você pode usar: `{first_name}`, `{offer_job_title}`, `{offer_candidate_label}`, `{offer_cv_url}`, `{company}` (e qualquer coluna de `people`). No modo **IA**, o prompt **precisa pedir** a saída em **JSON** com `connection_note`, `first_message` e `elementos_usados`.

Depois aponte a campanha pra ela: `update li_campaigns set prompt_version = 'li-minha-tpl-v1' where name = 'NOME DA CAMPANHA';`

---

## Ativar um sender (uma vez, por pessoa)
1. **Gere o link de conexão** da pessoa (1 comando) — o 2º argumento é o **país onde a pessoa REALMENTE mora/loga** (código de 2 letras), pra o proxy bater e o LinkedIn não bloquear:
```sql
select li_gerar_link('NOME DA PESSOA', 'BR');   -- 'BR' Brasil, 'CL' Chile, 'US' EUA, etc.
```
→ devolve um link. Mande pra pessoa. ⚠️ **A pessoa precisa conectar no MESMO DIA** — o link do Unipile expira no reset diário dele. Gere um por vez, quando a pessoa estiver pronta.
> Importante: se a pessoa mora fora do Brasil, use o país dela (ex.: Maise no Chile → `'CL'`). País errado = o LinkedIn vê "login de outro país" e barra a conexão.
2. A pessoa abre o link e conecta o LinkedIn dela (**sem passar senha**).
3. Ela aparece em `li_senders` como **inativa**. Ative:
```sql
update li_senders set active = true, market = 'us', feature = 'classic',
  daily_invite_cap = 30, daily_message_cap = 40
where unipile_account_id = 'COLE_O_ACCOUNT_ID';
```

---

## Reconectar um sender que caiu (a sessão do LinkedIn expira de tempos em tempos)
Sintoma: a pessoa **para de enviar** e os erros viram `401` (`invite 401`, `message 401`, `withdraw 401`).
No Unipile a conta aparece com `status: "CREDENTIALS"`.

⚠️ **NÃO use `li_gerar_link` pra isso.** Ele cria uma conta **NOVA**, com **id novo** — e a fila que já
estava na pessoa (convites e mensagens agendados) fica órfã apontando pro id antigo.

**1) Veja quem caiu e copie o `account_id`:**
```sql
select * from li_contas_status();
```
| coluna | o que é |
|---|---|
| `status_unipile` | `OK` = conectada · `CREDENTIALS` = **caiu, precisa reconectar** · `(nao existe mais no Unipile)` = conta apagada lá (reconexão não resolve) |
| `ativo` | se o motor está usando ela |
| `na_fila` / `aguardando` | quanto envio está parado nessa conta |

**2) Gere o link com o `account_id` (não com o nome — se houver duas "Letícia", o nome não diz qual caiu):**
```sql
select li_reconectar_link('COLE_O_ACCOUNT_ID');
```
→ devolve um link de **reconexão**: mesmo id, mesmo proxy/país. Mande pra pessoa (vale o mesmo aviso:
conectar no mesmo dia). Nada a migrar — a fila volta a andar sozinha no próximo tick.

Depois que ela reconectar, **reative** (o callback do Unipile grava `active=false`):
```sql
update li_senders set active = true where unipile_account_id = 'COLE_O_ACCOUNT_ID';
```
Neste fluxo **não** é preciso rodar `li_sync_senders()` — o id não mudou.

| Quando | Comando |
|---|---|
| Ver quem caiu / achar o `account_id` | `select * from li_contas_status();` |
| Pessoa NOVA | `select li_gerar_link('NOME', 'BR');` |
| Pessoa que CAIU | `select li_reconectar_link('ACCOUNT_ID');` |
| Sincronizar ids do Unipile → `li_senders` | `select li_sync_senders();` |

---

## Perguntas frequentes
**Preciso saber programar?** Não — copiar, colar e trocar as MAIÚSCULAS, no SQL Editor.
**Quando a mensagem é enviada?** No **dia seguinte** ao aceite (proteção das contas).
**E quem já é minha conexão (1º grau)?** Pula o convite e vai direto pra mensagem.
**Onde vejo as respostas?** No **Discord** e na tabela `messages_received`.
**Como pauso?** `update li_campaigns set active = false where name = 'NOME DA CAMPANHA';` (para de carregar) e/ou desative o sender.

*Manual operacional — Time Growth Luby · v4 (Unipile, Supabase-native, sequência configurável). Detalhes técnicos: `ARQUITETURA-v2-unipile-canal-linkedin.md`.*
